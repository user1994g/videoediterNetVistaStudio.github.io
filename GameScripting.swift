import Foundation
#if os(macOS)
import Darwin
#endif

/// Source is inert project data. Opening/saving a project never compiles or runs it.
struct GameScript: Codable, Equatable, Identifiable {
    var id = UUID()
    var name = "Object behaviour"
    var source = GameScriptTemplate.movement.source
    func validate() throws {
        guard !name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty, name.count <= 80,
              source.utf8.count <= 128*1024, !source.contains("\0") else {
            throw GameProjectError.invalid("C++ scripts need a name of 1–80 characters and at most 128 KB of source without null bytes.")
        }
    }
}

enum GameScriptTemplate: String, CaseIterable {
    case movement = "WASD movement", spin = "Continuous spin", bob = "Floating / bobbing", blank = "Empty callbacks"
    var source: String {
        let update: String
        switch self {
        case .movement:
            update = """
                out.move_with_keys(in, 4.0); // WASD / arrows, speed in world units per second
            """
        case .spin: update = "    out.rotate(90.0); // degrees per second"
        case .bob: update = "    out.position(in.x, startY + std::sin(in.time * 2.0) * 0.5, in.z);"
        case .blank: update = "    // Write normal C++ here. For example: out.rotate(45.0);"
        }
        return """
        #include "netvista.hpp"
        \(self == .bob ? "double startY = 0;" : "")
        void on_start(const nv::Input& in, nv::Commands& out) {
        \(self == .bob ? "    startY = in.y;" : "    // Called once at the start of each Play session.")
        }
        void on_update(const nv::Input& in, nv::Commands& out) {
        \(update)
        }
        """
    }
}

struct GameScriptCommand: Equatable {
    var kind: GameActionKind
    var x: Double = 0
    var y: Double = 0
    var z: Double = 0
    var value: Double = 0
    var action: GameAction { GameAction(kind:kind,x:x,y:y,z:z,value:value) }
}
struct GameScriptOutput {
    var objectID: UUID
    var seconds: Double
    var commands: [GameScriptCommand]
}

#if os(macOS)
/// A separate executable keeps C++ faults/hangs out of the editor. This is NOT a
/// security sandbox: explicitly enabled C++ has the user's ordinary file/network
/// permissions. Only run code you wrote or trust. No dynamic libraries are loaded.
final class GameScriptSession {
    private let lock = NSLock()
    private let buildQueue = DispatchQueue(label:"com.netvista.game.cpp.build",qos:.userInitiated)
    private var generation = UUID()
    private var built: [UUID:GameScript] = [:]
    private var executables: [UUID:URL] = [:]
    private var workers: [UUID:GameScriptWorker] = [:]
    private var pending: [GameScriptOutput] = []
    private var errors: [String] = []
    private var runGeneration = UUID()
    private var root: URL?
    private var compiler: Process?
    private let compilerURL: URL
    private let useXcrun: Bool
    private let buildTimeout: Double
    private let frameTimeout: Double

    init(compilerURL: URL = URL(fileURLWithPath:"/usr/bin/xcrun"), buildTimeout: Double = 20, frameTimeout: Double = 0.5) {
        self.compilerURL = compilerURL; useXcrun = compilerURL.lastPathComponent == "xcrun"
        self.buildTimeout = max(0.1,min(60,buildTimeout)); self.frameTimeout = max(0.05,min(5,frameTimeout))
    }
    deinit { stop(); if let root { try? FileManager.default.removeItem(at:root) } }

    /// Exact source comparison means editing a script invalidates its build.
    /// An authorization is intentionally never serialized to the game project.
    func isBuilt(scripts: [GameScript]) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return !scripts.isEmpty && scripts.allSatisfy { built[$0.id] == $0 && executables[$0.id] != nil }
    }
    func build(scripts: [GameScript], completion: @escaping (Result<Void,Error>) -> Void) {
        invalidate()
        lock.lock(); let token = generation; lock.unlock()
        buildQueue.async { [weak self] in
            guard let self else { return }
            var staging: URL?
            var activeProcess: Process?
            do {
                guard !scripts.isEmpty, scripts.count <= 32, Set(scripts.map(\.id)).count == scripts.count,
                      scripts.reduce(0, { $0+$1.source.utf8.count }) <= 512*1024 else { throw GameProjectError.invalid("Build 1–32 unique C++ scripts, up to 512 KB combined source.") }
                for script in scripts { try script.validate() }
                guard FileManager.default.isExecutableFile(atPath:self.compilerURL.path) else { throw GameProjectError.invalid("C++ compiler not found. Install Apple's Command Line Tools (clang++) to build scripts.") }
                let directory = FileManager.default.temporaryDirectory.appendingPathComponent("netvista-cpp-"+UUID().uuidString,isDirectory:true)
                try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true); staging = directory
                var output: [UUID:URL] = [:]
                for script in scripts {
                    try self.checkGeneration(token)
                    let folder = directory.appendingPathComponent(script.id.uuidString,isDirectory:true)
                    try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:false)
                    try Data(GameScriptSDK.header.utf8).write(to:folder.appendingPathComponent("netvista.hpp"))
                    try Data(script.source.utf8).write(to:folder.appendingPathComponent("script.cpp"))
                    try Data(GameScriptSDK.worker.utf8).write(to:folder.appendingPathComponent("worker.cpp"))
                    let binary = folder.appendingPathComponent("behaviour"), diagnostics = folder.appendingPathComponent("build.txt")
                    FileManager.default.createFile(atPath:diagnostics.path,contents:nil)
                    let log = try FileHandle(forWritingTo:diagnostics); defer { try? log.close() }
                    let process = Process(); process.executableURL = self.compilerURL; process.currentDirectoryURL = folder
                    activeProcess = process
                    process.arguments = (self.useXcrun ? ["clang++"] : []) + ["-std=c++17","-O1","-ferror-limit=20","-fmacro-backtrace-limit=4","worker.cpp","-o",binary.path]
                    process.standardOutput = log; process.standardError = log; process.standardInput = FileHandle.nullDevice
                    self.lock.lock(); self.compiler = process; self.lock.unlock()
                    try process.run()
                    let deadline = ProcessInfo.processInfo.systemUptime+self.buildTimeout
                    while process.isRunning {
                        try self.checkGeneration(token)
                        if ProcessInfo.processInfo.systemUptime >= deadline { self.end(process); throw GameProjectError.invalid("C++ build timed out. Simplify the script and try again.") }
                        Thread.sleep(forTimeInterval:0.02)
                    }
                    self.lock.lock(); self.compiler = nil; self.lock.unlock()
                    activeProcess = nil
                    if process.terminationStatus != 0 {
                        let reader = try FileHandle(forReadingFrom:diagnostics); defer { try? reader.close() }
                        let bytes = try reader.read(upToCount:64*1024) ?? Data()
                        let message = String(data:bytes,encoding:.utf8) ?? "Unknown compiler error."
                        throw GameProjectError.invalid("\(script.name) — build failed:\n\(message)")
                    }
                    output[script.id] = binary
                }
                try self.checkGeneration(token)
                self.lock.lock()
                guard self.generation == token else { self.lock.unlock(); throw GameProjectError.invalid("C++ build cancelled because the script session changed.") }
                let oldRoot = self.root; self.root = directory
                self.built = Dictionary(uniqueKeysWithValues:scripts.map { ($0.id,$0) }); self.executables = output; self.lock.unlock()
                if let oldRoot { try? FileManager.default.removeItem(at:oldRoot) }
                staging = nil
                DispatchQueue.main.async { completion(.success(())) }
            } catch {
                if let activeProcess { self.end(activeProcess) }
                if let staging { try? FileManager.default.removeItem(at:staging) }
                DispatchQueue.main.async { completion(.failure(error)) }
            }
        }
    }
    private func checkGeneration(_ token: UUID) throws {
        lock.lock(); let current = generation; lock.unlock()
        if token != current { throw GameProjectError.invalid("C++ build cancelled because the script session changed.") }
    }
    func invalidate() {
        stop()
        lock.lock(); generation = UUID(); let process = compiler; compiler = nil; built.removeAll(); executables.removeAll(); lock.unlock()
        if let process { end(process) }
    }
    func start(objects: [GameObject]) throws {
        stop()
        lock.lock(); let token = runGeneration; lock.unlock()
        let attached = objects.filter { $0.scriptID != nil }
        guard attached.count <= 8 else { throw GameProjectError.invalid("Native C++ preview supports up to eight scripted objects at once.") }
        do {
            for object in attached {
                guard let scriptID = object.scriptID else { continue }
                lock.lock(); let executable = executables[scriptID]; lock.unlock()
                guard let executable else { throw GameProjectError.invalid("Build & Enable the attached C++ scripts before Play.") }
                let worker = try GameScriptWorker(executable:executable,objectID:object.id,timeout:frameTimeout) { [weak self] result in
                    guard let self else { return }; self.lock.lock(); defer { self.lock.unlock() }
                    guard self.runGeneration == token else { return }
                    switch result {
                    case .success(let output): if self.pending.count < 32 { self.pending.append(output) }
                    case .failure(let error): if self.errors.count < 8 { self.errors.append(error.localizedDescription) }
                    }
                }
                lock.lock(); workers[object.id] = worker; lock.unlock()
            }
        } catch { stop(); throw error }
    }
    /// One in-flight sample per object. The rendering thread never waits for C++.
    /// Delta time accumulates while a worker is busy so slow frames do not alter
    /// movement rates (bounded at 100 ms to avoid large catch-up jumps).
    func advance(objects: [GameObject], dimension: GameDimension, keys: Set<String>, seconds: Double, elapsed: Double) {
        lock.lock(); let active = workers; lock.unlock()
        for object in objects { active[object.id]?.advance(object:object,dimension:dimension,keys:keys,seconds:seconds,elapsed:elapsed) }
    }
    func drain() -> [GameScriptOutput] { lock.lock(); defer { lock.unlock() }; let result = pending; pending.removeAll(); return result }
    func drainErrors() -> [String] { lock.lock(); defer { lock.unlock() }; let result = errors; errors.removeAll(); return result }
    func stop() {
        lock.lock(); runGeneration = UUID(); let active = Array(workers.values); workers.removeAll(); pending.removeAll(); errors.removeAll(); lock.unlock()
        active.forEach { $0.stop() }
    }
    private func end(_ process: Process) {
        guard process.isRunning else { return }; process.terminate()
        DispatchQueue.global().asyncAfter(deadline:.now()+0.2) { if process.isRunning { kill(process.processIdentifier,SIGKILL) } }
    }
}

private final class GameScriptWorker {
    private let queue = DispatchQueue(label:"com.netvista.game.cpp.worker")
    private let queueKey = DispatchSpecificKey<UInt8>()
    private let process = Process(), input = Pipe(), output = Pipe(), diagnostics = Pipe()
    private let objectID: UUID, timeout: Double
    private let receive: (Result<GameScriptOutput,Error>) -> Void
    private var buffer = Data(), diagnosticBytes = 0, waiting = false, stopped = false
    private var sequence = 0, waitingSequence = 0, delta: Double = 0, requestedDelta: Double = 0
    init(executable:URL,objectID:UUID,timeout:Double,receive:@escaping (Result<GameScriptOutput,Error>)->Void) throws {
        self.objectID = objectID; self.timeout = timeout; self.receive = receive
        queue.setSpecific(key:queueKey,value:1)
        process.executableURL = executable; process.currentDirectoryURL = executable.deletingLastPathComponent()
        process.standardInput = input; process.standardOutput = output; process.standardError = diagnostics
        _ = fcntl(input.fileHandleForWriting.fileDescriptor,F_SETNOSIGPIPE,1)
        output.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = Self.availableBytes(handle)
            if data.isEmpty { handle.readabilityHandler = nil }
            self?.queue.async { [weak self] in self?.read(data) }
        }
        diagnostics.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = Self.availableBytes(handle)
            if data.isEmpty { handle.readabilityHandler = nil; return }
            self?.queue.async { [weak self] in
                guard let self, !self.stopped else { return }; self.diagnosticBytes += data.count
                if self.diagnosticBytes > 64*1024 { self.fail("C++ script produced too much diagnostic output and was stopped.") }
            }
        }
        do { try process.run() } catch { output.fileHandleForReading.readabilityHandler = nil; diagnostics.fileHandleForReading.readabilityHandler = nil; throw error }
    }
    deinit { close() }
    private static func availableBytes(_ handle:FileHandle) -> Data {
        // FileHandle.read(upToCount:) can wait to fill its requested count on a
        // pipe. One POSIX read returns the bytes currently available instead.
        var bytes = [UInt8](repeating:0,count:8192)
        let count = Darwin.read(handle.fileDescriptor,&bytes,bytes.count)
        return count > 0 ? Data(bytes.prefix(count)) : Data()
    }
    func advance(object:GameObject,dimension:GameDimension,keys:Set<String>,seconds:Double,elapsed:Double) {
        queue.async { [weak self] in
            guard let self, !self.stopped else { return }
            self.delta = min(0.1,self.delta+(seconds.isFinite ? max(0,min(0.05,seconds)) : 0))
            guard !self.waiting else { return }
            guard self.process.isRunning else { self.fail("C++ script exited before its next update."); return }
            self.sequence += 1; self.waitingSequence = self.sequence; self.waiting = true; self.requestedDelta = self.delta; self.delta = 0
            let keyNames = ["w","a","s","d","up","down","left","right","space","e"]
            let bits = keyNames.enumerated().reduce(0) { $0 | (keys.contains($1.element) ? (1 << $1.offset) : 0) }
            let values = [self.requestedDelta,elapsed,object.x,object.y,object.z,object.rotation,object.size,object.opacity]
            let line = "F \(self.sequence) " + values.map { String($0.isFinite ? $0 : 0) }.joined(separator:" ") + " \(bits) \(dimension == .threeD ? 1 : 0)\n"
            do { try self.input.fileHandleForWriting.write(contentsOf:Data(line.utf8)) }
            catch { self.fail("C++ worker input closed unexpectedly."); return }
            let token = self.sequence
            self.queue.asyncAfter(deadline:.now()+self.timeout) { [weak self] in
                guard let self, !self.stopped, self.waiting, self.waitingSequence == token else { return }
                self.fail("C++ script did not answer within \(self.timeout) seconds and was stopped. Check for an infinite loop.")
            }
        }
    }
    private func read(_ data:Data) {
        guard !stopped else { return }
        guard !data.isEmpty else { fail("C++ script exited or crashed."); return }
        buffer.append(data)
        guard buffer.count <= 64*1024 else { fail("C++ script output exceeded its 64 KB limit."); return }
        while let end = buffer.firstIndex(of:10) {
            let line = buffer.prefix(upTo:end); buffer.removeSubrange(...end)
            guard waiting, let text = String(data:line,encoding:.utf8) else { fail("Unexpected C++ worker output."); return }
            let fields = text.split(whereSeparator:\.isWhitespace)
            guard fields.count >= 3, fields[0] == "R", Int(fields[1]) == waitingSequence,
                  let count = Int(fields[2]), (0...64).contains(count), fields.count == 3+count*5 else { fail("C++ worker sent an invalid command packet. Use nv::Commands instead of writing to stdout."); return }
            var commands: [GameScriptCommand] = []
            let allowed: Set<GameActionKind> = [.move,.position,.rotate,.scale,.opacity,.show,.hide,.destroy,.score,.walk,.spriteAnimation,.stopAnimation]
            for index in 0..<count {
                let offset = 3+index*5
                guard let kind = GameActionKind(rawValue:String(fields[offset])), allowed.contains(kind) else { fail("C++ worker sent an unsupported command."); return }
                let numbers = fields[(offset+1)...(offset+4)].compactMap { Double($0) }
                guard numbers.count == 4, numbers.allSatisfy({ $0.isFinite && abs($0) <= 10000 }) else { fail("C++ worker sent invalid or out-of-range numbers."); return }
                commands.append(GameScriptCommand(kind:kind,x:numbers[0],y:numbers[1],z:numbers[2],value:numbers[3]))
            }
            waiting = false; receive(.success(GameScriptOutput(objectID:objectID,seconds:requestedDelta,commands:commands)))
        }
    }
    private func fail(_ text:String) { guard !stopped else { return }; receive(.failure(GameProjectError.invalid(text))); close() }
    func stop() { if DispatchQueue.getSpecific(key:queueKey) != nil { close() } else { queue.sync { close() } } }
    private func close() {
        guard !stopped else { return }; stopped = true; waiting = false
        output.fileHandleForReading.readabilityHandler = nil; diagnostics.fileHandleForReading.readabilityHandler = nil
        try? input.fileHandleForWriting.close(); try? output.fileHandleForReading.close(); try? diagnostics.fileHandleForReading.close()
        if process.isRunning {
            process.terminate(); let child = process
            DispatchQueue.global().asyncAfter(deadline:.now()+0.2) { if child.isRunning { kill(child.processIdentifier,SIGKILL) } }
        }
    }
}
#endif

/// Self-contained SDK templates are also saved with source exports. They are
/// original NetVista code; only the platform's C++ standard library is required.
enum GameScriptSDK {
    /// Source-only SDK export, not a standalone game export. A new directory is
    /// required so exporting never overwrites somebody else's header or source.
    static func exportSource(_ script:GameScript,to destination:URL) throws {
        try script.validate()
        let fm = FileManager.default
        guard !fm.fileExists(atPath:destination.path) else { throw GameProjectError.invalid("Choose a new folder. C++ source export never replaces existing files.") }
        let stage = destination.deletingLastPathComponent().appendingPathComponent(".netvista-cpp-source-"+UUID().uuidString)
        try fm.createDirectory(at:stage,withIntermediateDirectories:false)
        defer { try? fm.removeItem(at:stage) }
        for (name,text) in [("script.cpp",script.source),("netvista.hpp",header),("worker.cpp",worker),("README.md",sourceReadme)] {
            try Data(text.utf8).write(to:stage.appendingPathComponent(name),options:.atomic)
        }
        try fm.moveItem(at:stage,to:destination)
    }
    static let sourceReadme = """
    # NetVista C++ behaviour source

    This folder contains your script plus NetVista's small C++17 SDK and worker.
    It is a behaviour-source export, NOT a complete playable game export.
    Save the .netvistagame project to keep scenes, sprites, models and attachments.

    On macOS with Apple's Command Line Tools installed, compile with:

        clang++ -std=c++17 -O1 worker.cpp -o behaviour

    The executable reads the editor's line protocol on standard input. To test one
    update from a terminal (this RUNS your trusted C++ code):

        printf 'F 1 0.016 0 0 0 0 0 1 1 8 0\\n' | ./behaviour

    Input fields: F sequence dt time x y z rotation size opacity keyBitmask is3D.
    Key bits 0–9: W A S D Up Down Left Right Space E. The sample holds D in 2D.
    Reply: R sequence commandCount followed by kind x y z value for each command.
    move and rotate are rates per second; position is an immediate teleport.

    C++ has your ordinary file/network privileges. A worker is NOT a security
    sandbox. Only compile or run source you wrote or trust. Opening/importing this
    source in NetVista does not build or execute it; Build & Enable is explicit.
    """
    static let header = #"""
    #pragma once
    #include <algorithm>
    #include <cmath>
    #include <vector>
    #include <string>
    namespace nv {
    enum class Key { W, A, S, D, Up, Down, Left, Right, Space, E };
    struct Input {
        double dt=0, time=0, x=0, y=0, z=0, rotation=0, size=1, opacity=1;
        unsigned keys=0; bool is3D=false;
        bool key(Key k) const { return (keys & (1u << static_cast<unsigned>(k))) != 0; }
    };
    struct Command { std::string kind; double x,y,z,value; };
    struct Commands {
        std::vector<Command> values;
        void add(const char* kind,double x=0,double y=0,double z=0,double value=0) {
            if(values.size()<64) values.push_back({kind,x,y,z,value});
        }
        void move(double vx,double vy,double vz=0) { add("move",vx,vy,vz); }
        void position(double x,double y,double z=0) { add("position",x,y,z); }
        void rotate(double degrees_per_second) { add("rotate",0,0,0,degrees_per_second); }
        void scale(double size) { add("scale",0,0,0,size); }
        void opacity(double value) { add("opacity",0,0,0,value); }
        void show() { add("show"); } void hide() { add("hide"); }
        void destroy() { add("destroy"); } void score(double value) { add("score",0,0,0,value); }
        void walk(double speed=1) { add("walk",0,0,0,speed); }
        void sprite_animation(double speed=1) { add("spriteAnimation",0,0,0,speed); }
        void stop_animation() { add("stopAnimation"); }
        // Beginner-friendly controller. Normalised diagonals, the correct 2D/
        // 3D axes and animation switching live here instead of in every script.
        bool move_with_keys(const Input& in,double speed=4,bool animate=true) {
            if(!std::isfinite(speed) || speed<0 || speed>10000) return false;
            const double dx = (in.key(Key::D)||in.key(Key::Right))-(in.key(Key::A)||in.key(Key::Left));
            const double dy = (in.key(Key::W)||in.key(Key::Up))-(in.key(Key::S)||in.key(Key::Down));
            const double length = std::max(1.0,std::hypot(dx,dy));
            move(dx*speed/length,in.is3D?0:dy*speed/length,in.is3D?-dy*speed/length:0);
            const bool moving = dx!=0 || dy!=0;
            if(animate) { if(moving) { if(in.is3D) walk(); else sprite_animation(); } else stop_animation(); }
            return moving;
        }
    };
    }
    """#
    static let worker = #"""
    #include "netvista.hpp"
    #include <iostream>
    #include <iomanip>
    #include <locale>
    #include <sys/resource.h>
    #include "script.cpp"
    int main() {
        // Availability limits, not a security sandbox. User code can access its
        // user's files/network, so the editor requires explicit trust each session.
        struct rlimit core = {0,0}; setrlimit(RLIMIT_CORE,&core);
        std::locale::global(std::locale::classic());
        std::ios::sync_with_stdio(false); std::cin.tie(nullptr);
        char marker; unsigned long sequence; unsigned dimension; nv::Input in; bool started=false;
        while(std::cin >> marker >> sequence >> in.dt >> in.time >> in.x >> in.y >> in.z >> in.rotation >> in.size >> in.opacity >> in.keys >> dimension) {
            if(marker!='F') return 3; in.is3D=dimension!=0; nv::Commands out;
            try { if(!started) { on_start(in,out); started=true; } on_update(in,out); }
            catch(...) { std::cerr << "Script threw an exception\n"; return 4; }
            std::cout << "R " << sequence << " " << out.values.size() << std::setprecision(17);
            for(const auto& c:out.values) std::cout << " " << c.kind << " " << c.x << " " << c.y << " " << c.z << " " << c.value;
            std::cout << "\n" << std::flush;
        }
        return 0;
    }
    """#
}
