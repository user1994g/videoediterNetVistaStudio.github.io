import Cocoa

// Injected services only: no OS settings, prompts, global shortcuts or input.
private final class SetupRegistration:AutoClickerHotkeyRegistering {
    var installs = 0
    var removals = 0
    func install(binding:AutoClickerHotkeyBinding,event:@escaping (Bool,Bool)->Void) throws { installs += 1 }
    func remove() { removals += 1 }
}

@main struct AutoClickerMacSetupChecks {
    static func main() {
        _ = NSApplication.shared
        var trusted = false
        var requests = 0, settings = 0, reveals = 0
        var settingsOpen = true
        let registration = SetupRegistration()
        let hotkey = AutoClickerHotkeyController(registration:registration)
        let access = AutoClickerMacAccess(applicationURL:URL(fileURLWithPath:"/Applications/Test Studio.app"),localBuild:true,
            isTrusted:{ trusted }, requestTrust:{ requests += 1 },
            openSettings:{ settings += 1; return settingsOpen }, revealApplication:{ reveals += 1 })
        let controller = AutoClickerViewController(macAccess:access,globalHotkey:hotkey)
        let window = NSWindow(contentRect:NSRect(x:0,y:0,width:920,height:830),styleMask:[.titled,.resizable],backing:.buffered,defer:false)
        window.contentViewController = controller
        controller.checkMacAccessState(trusted:false)
        precondition(requests == 0 && settings == 0 && reveals == 0 && registration.installs == 0)
        controller.checkMacSetupIsInert()
        precondition(requests == 0 && settings == 0,"Opening the guide must not request permission")
        controller.checkMacSetupOpenSettings()
        precondition(requests == 1 && settings == 1 && !trusted,"Opening settings is not consent")
        controller.checkMacAccessState(trusted:false)
        controller.checkMacSetupReveal(); precondition(reveals == 1)
        settingsOpen = false
        controller.checkMacSetupOpenSettings(); controller.checkMacSetupFallback()
        precondition(requests == 2 && settings == 2)
        trusted = true
        controller.checkMacAccessState(trusted:true)
        controller.checkMacSetupClose()
        controller.checkMacArmForRevocation(); precondition(registration.installs == 1)
        trusted = false
        controller.checkMacAccessState(trusted:false)
        precondition(!hotkey.isArmed && registration.removals > 0)
        trusted = true
        controller.checkMacAccessState(trusted:true)
        precondition(!hotkey.isArmed,"Permission returning must not restore arming")
        controller.cancelRun()
        print("PASS: permission gating, inert setup, exact app path, explicit Settings/Finder actions, failed-link fallback, grant without autostart, revocation/disarming; no actual permissions or input")
    }
}
