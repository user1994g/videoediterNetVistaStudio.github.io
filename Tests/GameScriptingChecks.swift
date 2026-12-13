import Foundation
import Cocoa

@main struct GameScriptingChecks {
    static func main() throws {
        _ = NSApplication.shared
        func wait(_ seconds:Double = 30,until predicate:()->Bool) {
            let end = Date().addingTimeInterval(seconds)
            while !predicate() && Date() < end { RunLoop.current.run(until:Date().addingTimeInterval(0.01)) }
            precondition(predicate(),"Timed out waiting for C++ test")
        }
        func build(_ session:GameScriptSession,_ scripts:[GameScript]) throws {
            try? FileHandle.standardError.write(contentsOf:Data("Building \(scripts.map(\.name).joined(separator:", "))…\n".utf8))
            var result: Result<Void,Error>?
            session.build(scripts:scripts) { result = $0 }
            wait { result != nil }; try result!.get()
            try? FileHandle.standardError.write(contentsOf:Data("Build finished.\n".utf8))
        }
        func rejects(_ block:()throws->Void) { do { try block(); preconditionFailure("Invalid source/session accepted") } catch {} }
        var script = GameScript(name:"Movement",source:GameScriptTemplate.movement.source)
        try script.validate()
        var bad = script; bad.name = " "; rejects { try bad.validate() }
        bad = script; bad.source = String(repeating:"x",count:128*1024+1); rejects { try bad.validate() }
        bad = script; bad.source += "\0"; rejects { try bad.validate() }
        let session = GameScriptSession()
        precondition(!session.isBuilt(scripts:[script]),"Loading source must not authorize or compile it")
        var actor = GameObject(name:"Scripted actor",kind:.block); actor.scriptID = script.id
        rejects { try session.start(objects:[actor]) }
        try build(session,[script]); precondition(session.isBuilt(scripts:[script]))
        var changed = script; changed.source += "\n// changed"
        precondition(!session.isBuilt(scripts:[changed]),"Source changes must invalidate the previous exact build")
        try session.start(objects:[actor])
        try? FileHandle.standardError.write(contentsOf:Data("Worker started.\n".utf8))
        session.advance(objects:[actor],dimension:.twoD,keys:["d"],seconds:0.02,elapsed:0.02)
        var outputs: [GameScriptOutput] = []
        wait { outputs += session.drain(); return !outputs.isEmpty }
        precondition(outputs[0].commands.contains { $0.kind == .move && $0.x == 4 && $0.y == 0 })
        precondition(outputs[0].commands.contains { $0.kind == .spriteAnimation },"2D movement must trigger sprite animation")
        var state = GamePlayState(objects:[actor]); state.applyScriptOutput(outputs[0])
        precondition(abs(state.objects[0].x-0.08) < 0.000001)
        session.advance(objects:[actor],dimension:.threeD,keys:["w"],seconds:0.02,elapsed:0.04)
        outputs = []; wait { outputs += session.drain(); return !outputs.isEmpty }
        precondition(outputs[0].commands.contains { $0.kind == .move && $0.z == -4 && $0.y == 0 })
        precondition(outputs[0].commands.contains { $0.kind == .walk })
        session.stop(); precondition(session.drain().isEmpty)
        print("PASS: source validation, inert loading, exact-build authorization, real clang++ movement, 2D/3D animation commands and runtime application")

        script = GameScript(name:"Persistent state",source:"""
        #include "netvista.hpp"
        int updates = 0;
        void on_start(const nv::Input&,nv::Commands& out) { out.score(5); }
        void on_update(const nv::Input&,nv::Commands& out) { out.score(++updates); }
        """)
        actor.scriptID = script.id; try build(session,[script]); try session.start(objects:[actor])
        for frame in 1...2 {
            session.advance(objects:[actor],dimension:.twoD,keys:[],seconds:0.02,elapsed:Double(frame)*0.02)
            outputs = []; wait { outputs += session.drain(); return !outputs.isEmpty }
            precondition(outputs[0].commands.filter { $0.kind == .score }.map(\.value) == (frame == 1 ? [5,1] : [2]))
        }
        session.stop(); try session.start(objects:[actor]); session.advance(objects:[actor],dimension:.twoD,keys:[],seconds:0.02,elapsed:0.02)
        outputs = []; wait { outputs += session.drain(); return !outputs.isEmpty }
        precondition(outputs[0].commands.map(\.value) == [5,1],"Stop/Play must reset C++ state")
        session.invalidate(); precondition(!session.isBuilt(scripts:[script])); rejects { try session.start(objects:[actor]) }
        print("PASS: persistent C++ state, one-time start callback, clean Stop/Play and authorization revocation")

        bad = GameScript(name:"Syntax error",source:"This is not valid C++;")
        rejects { try build(session,[bad]) }
        let missing = GameScriptSession(compilerURL:URL(fileURLWithPath:"/private/tmp/netvista-missing-compiler"))
        rejects { try build(missing,[script]) }
        var cancelled: Result<Void,Error>?
        session.build(scripts:[script]) { cancelled = $0 }; session.invalidate()
        wait { cancelled != nil }; rejects { try cancelled!.get() }
        print("PASS: actionable compiler errors, missing compiler and cancelled builds")

        let slow = GameScriptSession(frameTimeout:0.1)
        let hang = GameScript(name:"Timeout fixture",source:"""
        #include "netvista.hpp"
        void on_start(const nv::Input&,nv::Commands&) {}
        void on_update(const nv::Input&,nv::Commands&) { for(;;) { volatile int x=0; (void)x; } }
        """)
        actor.scriptID = hang.id; try build(slow,[hang]); try slow.start(objects:[actor])
        slow.advance(objects:[actor],dimension:.twoD,keys:[],seconds:0.02,elapsed:0.02)
        var errors: [String] = []
        wait(3) { errors += slow.drainErrors(); return !errors.isEmpty }
        precondition(errors[0].contains("stopped")); slow.stop()
        let noisy = GameScript(name:"Invalid numbers",source:"""
        #include "netvista.hpp"
        void on_start(const nv::Input&,nv::Commands&) {}
        void on_update(const nv::Input&,nv::Commands& out) { out.position(NAN,0,0); }
        """)
        let invalidSession = GameScriptSession()
        actor.scriptID = noisy.id; try build(invalidSession,[noisy]); try invalidSession.start(objects:[actor])
        invalidSession.advance(objects:[actor],dimension:.twoD,keys:[],seconds:0.02,elapsed:0.02)
        errors = []; wait(3) { errors += invalidSession.drainErrors(); return !errors.isEmpty }
        precondition(errors[0].contains("invalid"),errors[0])
        invalidSession.stop()
        print("PASS: real infinite-loop worker termination and invalid numeric packet rejection without blocking the editor")

        let earlyExit = GameScript(name:"Idle exit",source:"""
        #include "netvista.hpp"
        #include <cstdlib>
        struct ExitOnLaunch { ExitOnLaunch() { std::exit(0); } } exit_on_launch;
        void on_start(const nv::Input&,nv::Commands&) {}
        void on_update(const nv::Input&,nv::Commands&) {}
        """)
        actor.scriptID = earlyExit.id; try build(session,[earlyExit]); try session.start(objects:[actor])
        errors = []; wait(3) { errors += session.drainErrors(); return !errors.isEmpty }
        precondition(errors[0].contains("exited")); session.stop()
        print("PASS: idle worker exit is reported before a frame without an EOF busy loop")

        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("netvista-cpp-source-check-"+UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:directory) }
        try GameScriptSDK.exportSource(script,to:directory)
        let exported = try String(contentsOf:directory.appendingPathComponent("script.cpp"),encoding:.utf8)
        precondition(exported == script.source)
        precondition(FileManager.default.fileExists(atPath:directory.appendingPathComponent("netvista.hpp").path))
        rejects { try GameScriptSDK.exportSource(bad,to:directory) }
        print("PASS: C++ source/SDK export and existing-folder preservation")
    }
}
