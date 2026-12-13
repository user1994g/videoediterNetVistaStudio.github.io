import Foundation

// No permission requests or synthetic input in these checks.
@main struct AutoClickerChecks {
    static func main() throws {
        func rejects(_ document: AutoClickerMacro) {
            do { try document.validate(); preconditionFailure("Expected rejection") } catch { }
        }
        let document = AutoClickerMacro(name:"Portable test",steps:[.click(button:"left",clicks:2),.wait(250),AutoClickerStep(type:"key",key:"space"),.click(button:"right",clicks:1,point:CGPoint(x:-100,y:200))])
        try document.validate()
        if CommandLine.arguments.contains("--emit-portable-json") { print(String(data:try JSONEncoder().encode(document),encoding:.utf8)!); return }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("netvista-macro-test-"+UUID().uuidString)
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:directory) }
        let url = directory.appendingPathComponent("roundtrip.netvistamacro.json")
        try document.write(url)
        let loaded = try AutoClickerMacro.read(url)
        precondition(loaded.steps == document.steps && loaded.name == document.name)
        let portableFixture = #"{"format":"netvista-macro","version":1,"name":"Python fixture","steps":[{"type":"click","button":"left","clicks":1,"x":null,"y":null},{"type":"click","button":"right","clicks":2,"x":400,"y":500},{"type":"wait","duration_ms":100},{"type":"key","key":"arrowup"}]}"#
        try Data(portableFixture.utf8).write(to:url)
        let portable = try AutoClickerMacro.read(url); precondition(portable.steps.count == 4)
        let unexpected = portableFixture.replacingOccurrences(of:"\"version\":1",with:"\"version\":1,\"script\":\"not allowed\"")
        try Data(unexpected.utf8).write(to:url)
        do { _ = try AutoClickerMacro.read(url); preconditionFailure("Unexpected fields accepted") } catch { }
        rejects(AutoClickerMacro(format:"arbitrary",name:"No",steps:document.steps))
        rejects(AutoClickerMacro(version:2,name:"No",steps:document.steps))
        rejects(AutoClickerMacro(name:"",steps:document.steps))
        rejects(AutoClickerMacro(name:String(repeating:"a",count:81),steps:document.steps))
        rejects(AutoClickerMacro(name:"Line\nbreak",steps:document.steps))
        rejects(AutoClickerMacro(name:"No",steps:[]))
        rejects(AutoClickerMacro(name:"No",steps:Array(repeating:.wait(1),count:1001)))
        rejects(AutoClickerMacro(name:"No",steps:[.wait(0)]))
        rejects(AutoClickerMacro(name:"No",steps:[.wait(3_600_001)]))
        rejects(AutoClickerMacro(name:"No",steps:[AutoClickerStep(type:"shell",key:"rm")]))
        rejects(AutoClickerMacro(name:"No",steps:[AutoClickerStep(type:"key",key:"open -a Terminal")]))
        rejects(AutoClickerMacro(name:"No",steps:[AutoClickerStep(type:"click",button:"left",clicks:1,x:1)]))
        rejects(AutoClickerMacro(name:"No",steps:[.click(button:"left",clicks:3)]))
        rejects(AutoClickerMacro(name:"No",steps:[.click(button:"unknown",clicks:1)]))
        rejects(AutoClickerMacro(name:"No",steps:[.click(button:"left",clicks:1,point:CGPoint(x:Double.infinity,y:0))]))
        rejects(AutoClickerMacro(name:"No",steps:[.click(button:"left",clicks:1,point:CGPoint(x:2,y:3))]))
        rejects(AutoClickerMacro(name:"No",steps:[.click(button:"left",clicks:1,point:CGPoint(x:20.5,y:30))]))
        try Data(repeating:32,count:AutoClickerMacro.maximumBytes+1).write(to:url)
        do { _ = try AutoClickerMacro.read(url); preconditionFailure("Oversized file accepted") } catch { }
        let runner = AutoClickerRunner(); precondition(!runner.isRunning); runner.stop(); precondition(!runner.isRunning)
        let fastest = try AutoClickerTiming.milliseconds(0.1,unit:0)
        let seconds = try AutoClickerTiming.milliseconds(0.5,unit:1)
        let minutes = try AutoClickerTiming.milliseconds(1.5,unit:2)
        let slowest = try AutoClickerTiming.milliseconds(24,unit:3)
        precondition(fastest == 0.1 && seconds == 500 && minutes == 90_000 && slowest == 86_400_000)
        for (value,unit) in [(0.0,0),(-1.0,0),(Double.nan,0),(Double.infinity,0),(25.0,3),(1.0,4)] {
            do { _ = try AutoClickerTiming.milliseconds(value,unit:unit); preconditionFailure("Invalid timing accepted") } catch { }
        }
        print("PASS: macro roundtrip, shared schema, invalid steps/keys/coordinates/limits, oversized files, inert runner; no live automation triggered")
    }
}
