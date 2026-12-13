import Foundation
import Carbon

private final class FakeHotkeyRegistration: AutoClickerHotkeyRegistering {
    var installs = 0, removals = 0
    var failInstall = false
    var lastBinding: AutoClickerHotkeyBinding?
    var event: ((Bool, Bool) -> Void)?
    func install(binding:AutoClickerHotkeyBinding,event:@escaping (Bool,Bool)->Void) throws {
        installs += 1; lastBinding = binding; self.event = event
        if failInstall { throw NSError(domain:"FakeHotkey",code:1) }
    }
    func remove() { removals += 1; event = nil }
}

@main struct AutoClickerHotkeyChecks {
    static func main() throws {
        let defaultBinding = AutoClickerHotkeyBinding()
        try defaultBinding.validate()
        precondition(defaultBinding.key == "f6" && defaultBinding.keyCode == 97 && defaultBinding.title == "F6")
        let modified = AutoClickerHotkeyBinding(key:"a",control:true,alt:true,shift:true,command:true)
        try modified.validate()
        precondition(modified.modifiers == UInt32(controlKey | optionKey | shiftKey | cmdKey))
        precondition(modified.title == "⌃⌥⇧⌘A")
        for key in ["escape","f8","enter","tab","","shell","F6"] {
            do { try AutoClickerHotkeyBinding(key:key).validate(); preconditionFailure("Invalid/reserved key accepted: \(key)") } catch { }
        }
        for key in AutoClickerHotkeyBinding.allowedKeys { try AutoClickerHotkeyBinding(key:key).validate() }

        var latch = AutoClickerHotkeyLatch()
        precondition(!latch.receive(pressed:true,physicalDown:false),"Synthetic-only down must not trigger")
        precondition(latch.receive(pressed:true,physicalDown:true))
        precondition(!latch.receive(pressed:true,physicalDown:true),"Hardware autorepeat must not toggle again")
        precondition(!latch.receive(pressed:false,physicalDown:true),"Synthetic up cannot release a held physical key")
        precondition(!latch.receive(pressed:true,physicalDown:true))
        precondition(!latch.receive(pressed:false,physicalDown:false))
        precondition(latch.receive(pressed:true,physicalDown:true),"Next physical press must trigger")
        latch.reset(); precondition(!latch.isDown)

        let registration = FakeHotkeyRegistration()
        var controller: AutoClickerHotkeyController? = AutoClickerHotkeyController(registration:registration)
        precondition(!controller!.isArmed && registration.installs == 0,"Opening must be inert")
        var toggles = 0
        try controller!.arm(binding:defaultBinding) { toggles += 1 }
        precondition(controller!.isArmed && registration.installs == 1)
        registration.event?(true,false); precondition(toggles == 0)
        registration.event?(true,true); registration.event?(true,true); precondition(toggles == 1)
        registration.event?(false,false); registration.event?(true,true); precondition(toggles == 2)
        let stale = registration.event
        controller!.disarm(); precondition(!controller!.isArmed && registration.event == nil)
        stale?(false,false); stale?(true,true); precondition(toggles == 2,"Queued input after disarm must be ignored")
        try controller!.arm(binding:modified) { toggles += 1 }
        precondition(registration.lastBinding == modified)
        stale?(false,false); stale?(true,true); precondition(toggles == 2,"Old registration cannot fire after re-arm")
        let queued = registration.event
        let submitted = DispatchSemaphore(value:0)
        DispatchQueue.global().async { queued?(true,true); submitted.signal() }
        submitted.wait()
        controller!.disarm()
        RunLoop.main.run(until:Date().addingTimeInterval(0.02))
        precondition(toggles == 2,"Cross-thread queued callbacks must respect disarm")
        let installedBeforeInvalid = registration.installs
        do { try controller!.arm(binding:AutoClickerHotkeyBinding(key:"escape")) { toggles += 1 }; preconditionFailure("Reserved key accepted") } catch { }
        precondition(!controller!.isArmed && registration.installs == installedBeforeInvalid,"Invalid binding must never reach OS registration")
        registration.failInstall = true
        do { try controller!.arm(binding:defaultBinding) { toggles += 1 }; preconditionFailure("Expected collision") } catch { }
        precondition(!controller!.isArmed && registration.event == nil,"Failed registration must clean up and stay disarmed")
        registration.failInstall = false
        try controller!.arm(binding:defaultBinding) { toggles += 1 }
        let beforeRelease = registration.removals
        controller = nil
        precondition(registration.removals == beforeRelease+1 && registration.event == nil,"Deinit must unregister")
        print("PASS: allowed/reserved keys, exact modifiers, physical-edge debounce, synthetic rejection, explicit arming, re-arm generations, collision rollback and cleanup; no real OS registration or input")
    }
}
