import Cocoa
import Carbon

/// A single explicit shortcut, not a keyboard recorder. Merely constructing a
/// binding or controller never registers a key or asks for input permissions.
struct AutoClickerHotkeyBinding: Equatable {
    var key: String = "f6"
    var control = false
    var alt = false
    var shift = false
    var command = false

    static let allowedKeys = Array("abcdefghijklmnopqrstuvwxyz0123456789").map(String.init)
        + ["space", "arrowup", "arrowdown", "arrowleft", "arrowright"]
        + (1...12).filter { $0 != 8 }.map { "f\($0)" }

    func validate() throws {
        guard Self.allowedKeys.contains(key), AutoClickerMacro.keyCodes[key] != nil else {
            throw NSError(domain:"NetVistaAutoClickerHotkey",code:1,userInfo:[NSLocalizedDescriptionKey:"Choose a letter, number, Space, arrow or function key. Escape and F8 are reserved for emergency stop."])
        }
    }
    var keyCode: UInt32 { UInt32(AutoClickerMacro.keyCodes[key] ?? 0) }
    var modifiers: UInt32 {
        (control ? UInt32(controlKey) : 0) | (alt ? UInt32(optionKey) : 0)
            | (shift ? UInt32(shiftKey) : 0) | (command ? UInt32(cmdKey) : 0)
    }
    var title: String {
        let names = ["space":"Space", "arrowup":"↑", "arrowdown":"↓", "arrowleft":"←", "arrowright":"→"]
        return (control ? "⌃" : "") + (alt ? "⌥" : "") + (shift ? "⇧" : "")
            + (command ? "⌘" : "") + (names[key] ?? key.uppercased())
    }
}

/// Only one toggle for a physical down/up cycle. Private-source macro events
/// do not set the hardware state table and therefore cannot arm automation.
struct AutoClickerHotkeyLatch {
    private(set) var isDown = false
    mutating func receive(pressed: Bool, physicalDown: Bool) -> Bool {
        if !pressed {
            if !physicalDown { isDown = false }
            return false
        }
        guard physicalDown, !isDown else { return false }
        isDown = true
        return true
    }
    mutating func reset() { isDown = false }
}

/// Injectable registration boundary: tests use a fake and never reserve an OS
/// key. Production uses the public Carbon API for one exact global shortcut.
protocol AutoClickerHotkeyRegistering: AnyObject {
    func install(binding: AutoClickerHotkeyBinding, event: @escaping (Bool, Bool) -> Void) throws
    func remove()
}

final class AutoClickerHotkeyController {
    private let registration: AutoClickerHotkeyRegistering
    private var latch = AutoClickerHotkeyLatch()
    private var action: (() -> Void)?
    private var generation = UUID()
    private(set) var isArmed = false

    init(registration: AutoClickerHotkeyRegistering = CarbonAutoClickerHotkeyRegistration()) {
        self.registration = registration
    }
    deinit {
        let registration = registration
        if Thread.isMainThread { registration.remove() }
        else { DispatchQueue.main.async { registration.remove() } }
    }
    /// Call from AppKit's main thread only, after the user's Enable action.
    func arm(binding: AutoClickerHotkeyBinding, action: @escaping () -> Void) throws {
        precondition(Thread.isMainThread)
        disarm()
        try binding.validate()
        let ticket = generation
        do {
            try registration.install(binding:binding) { [weak self] pressed, physicalDown in
                let deliver = { [weak self] in
                    guard let self, self.isArmed, self.generation == ticket else { return }
                    if self.latch.receive(pressed:pressed,physicalDown:physicalDown) { self.action?() }
                }
                if Thread.isMainThread { deliver() }
                else { DispatchQueue.main.async(execute:deliver) }
            }
            self.action = action
            isArmed = true
        } catch {
            registration.remove()
            self.action = nil; latch.reset(); isArmed = false
            throw error
        }
    }
    func disarm() {
        precondition(Thread.isMainThread)
        isArmed = false; generation = UUID(); latch.reset(); action = nil
        registration.remove()
    }
}

private let autoClickerCarbonHandler: EventHandlerUPP = { _, event, context in
    guard let event, let context else { return OSStatus(eventNotHandledErr) }
    return Unmanaged<CarbonAutoClickerHotkeyRegistration>.fromOpaque(context).takeUnretainedValue().receive(event)
}

final class CarbonAutoClickerHotkeyRegistration: AutoClickerHotkeyRegistering {
    private static let signature: OSType = 0x4E564143 // NVAC
    private static var nextIdentifier: UInt32 = 1 // main-thread access only
    private var hotkey: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private var identifier: UInt32 = 0
    private var binding: AutoClickerHotkeyBinding?
    private var callback: ((Bool, Bool) -> Void)?

    deinit {
        // Registration is deliberately created/removed by AppKit on main.
        // If ARC releases this object elsewhere, finish opaque cleanup on main
        // before freeing the unretained callback context. The controller's
        // background deinit retains its registration until main removes it.
        let oldKey = hotkey, oldHandler = handler
        if Thread.isMainThread {
            if let oldKey { UnregisterEventHotKey(oldKey) }
            if let oldHandler { RemoveEventHandler(oldHandler) }
        } else {
            DispatchQueue.main.sync {
                if let oldKey { UnregisterEventHotKey(oldKey) }
                if let oldHandler { RemoveEventHandler(oldHandler) }
            }
        }
    }
    func install(binding: AutoClickerHotkeyBinding, event: @escaping (Bool, Bool) -> Void) throws {
        precondition(Thread.isMainThread)
        remove()
        try binding.validate()
        identifier = Self.nextIdentifier
        Self.nextIdentifier = Self.nextIdentifier == UInt32.max ? 1 : Self.nextIdentifier + 1
        self.binding = binding; callback = event
        var events = [EventTypeSpec(eventClass:OSType(kEventClassKeyboard),eventKind:UInt32(kEventHotKeyPressed)),
                      EventTypeSpec(eventClass:OSType(kEventClassKeyboard),eventKind:UInt32(kEventHotKeyReleased))]
        let target = GetApplicationEventTarget()
        let installed = events.withUnsafeMutableBufferPointer { buffer in
            InstallEventHandler(target,autoClickerCarbonHandler,buffer.count,buffer.baseAddress,
                                Unmanaged.passUnretained(self).toOpaque(),&handler)
        }
        guard installed == noErr else {
            remove()
            throw failure("Could not enable the shortcut handler. Try a different key.",status:installed)
        }
        let status = RegisterEventHotKey(binding.keyCode,binding.modifiers,
            EventHotKeyID(signature:Self.signature,id:identifier),target,OptionBits(kEventHotKeyExclusive),&hotkey)
        guard status == noErr else {
            remove()
            throw failure("This shortcut is unavailable or already in use. Choose another key or add modifiers.",status:status)
        }
    }
    func remove() {
        precondition(Thread.isMainThread)
        callback = nil; binding = nil; identifier = 0
        if let hotkey { UnregisterEventHotKey(hotkey) }; hotkey = nil
        if let handler { RemoveEventHandler(handler) }; handler = nil
    }
    fileprivate func receive(_ event: EventRef) -> OSStatus {
        guard GetEventClass(event) == OSType(kEventClassKeyboard), let binding else { return OSStatus(eventNotHandledErr) }
        var received = EventHotKeyID()
        let result = GetEventParameter(event,EventParamName(kEventParamDirectObject),EventParamType(typeEventHotKeyID),
            nil,MemoryLayout<EventHotKeyID>.size,nil,&received)
        guard result == noErr, received.signature == Self.signature, received.id == identifier else { return OSStatus(eventNotHandledErr) }
        let kind = GetEventKind(event)
        guard kind == UInt32(kEventHotKeyPressed) || kind == UInt32(kEventHotKeyReleased) else { return OSStatus(eventNotHandledErr) }
        // Apple defines hidSystemState as the hardware event-source table.
        // This reads only the selected key, never records keyboard input.
        let physicalDown = CGEventSource.keyState(.hidSystemState,key:CGKeyCode(binding.keyCode))
        callback?(kind == UInt32(kEventHotKeyPressed),physicalDown)
        return noErr
    }
    private func failure(_ message:String,status:OSStatus) -> NSError {
        NSError(domain:"NetVistaAutoClickerHotkey",code:Int(status),userInfo:[NSLocalizedDescriptionKey:message])
    }
}
