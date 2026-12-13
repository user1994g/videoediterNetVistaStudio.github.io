import Cocoa
import ApplicationServices
import UniformTypeIdentifiers

// Shared with the portable desktop edition. Macro files are data, never scripts.
struct AutoClickerStep: Codable, Equatable {
    var type: String
    var button: String?
    var clicks: Int?
    var x: Double?
    var y: Double?
    var key: String?
    var duration_ms: Int?

    static func click(button: String, clicks: Int, point: CGPoint? = nil) -> Self {
        Self(type: "click", button: button, clicks: clicks, x: point.map { Double($0.x) }, y: point.map { Double($0.y) })
    }
    static func wait(_ milliseconds: Int) -> Self { Self(type: "wait", duration_ms: milliseconds) }
    var summary: String {
        switch type {
        case "click": return "\(clicks == 2 ? "Double" : "Single") \(button ?? "left") click · " + (x.flatMap { x in y.map { "\(Int(x)), \(Int($0))" } } ?? "current pointer")
        case "key": return "Press \(key ?? "")"
        default: return "Wait \(duration_ms ?? 0) ms"
        }
    }
}

struct AutoClickerMacro: Codable {
    var format = "netvista-macro"
    var version = 1
    var name: String
    var steps: [AutoClickerStep]
    static let maximumBytes = 1_048_576
    static let keyCodes: [String: CGKeyCode] = [
        "a":0,"s":1,"d":2,"f":3,"h":4,"g":5,"z":6,"x":7,"c":8,"v":9,"b":11,"q":12,"w":13,"e":14,"r":15,"y":16,"t":17,
        "1":18,"2":19,"3":20,"4":21,"6":22,"5":23,"9":25,"7":26,"8":28,"0":29,"o":31,"u":32,"i":34,"p":35,
        "enter":36,"l":37,"j":38,"k":40,"n":45,"m":46,"tab":48,"space":49,"escape":53,
        "f1":122,"f2":120,"f3":99,"f4":118,"f5":96,"f6":97,"f7":98,"f8":100,"f9":101,"f10":109,"f11":103,"f12":111,
        "arrowleft":123,"arrowright":124,"arrowdown":125,"arrowup":126
    ]
    static func problem(_ message: String) -> NSError { NSError(domain:"NetVistaAutoClicker",code:1,userInfo:[NSLocalizedDescriptionKey:message]) }
    func validate() throws {
        guard format == "netvista-macro", version == 1 else { throw Self.problem("This is not a supported NetVista macro (version 1).") }
        guard !name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty, name.unicodeScalars.count <= 80, !name.unicodeScalars.contains(where:{ $0.value < 32 }) else { throw Self.problem("Use a macro name between 1 and 80 characters, without control characters.") }
        guard !steps.isEmpty, steps.count <= 1000 else { throw Self.problem("A macro must contain 1–1,000 steps.") }
        for step in steps {
            switch step.type {
            case "click":
                guard step.key == nil, step.duration_ms == nil else { throw Self.problem("Unexpected fields in click step.") }
                guard ["left","right","middle"].contains(step.button ?? ""), [1,2].contains(step.clicks ?? 0), (step.x == nil) == (step.y == nil) else { throw Self.problem("A click needs a button, one or two clicks, and either both coordinates or neither.") }
                if let x = step.x, let y = step.y {
                    guard x.isFinite, y.isFinite, x.rounded(.towardZero) == x, y.rounded(.towardZero) == y, abs(x) <= 100000, abs(y) <= 100000 else { throw Self.problem("Click coordinates must be whole pixels within ±100,000.") }
                    guard !((0...3).contains(x) && (0...3).contains(y)) else { throw Self.problem("The top-left safety corner cannot be a click target.") }
                }
            case "key": guard step.button == nil, step.clicks == nil, step.x == nil, step.y == nil, step.duration_ms == nil, Self.keyCodes[step.key ?? ""] != nil else { throw Self.problem("A key step contains unsupported settings or key name.") }
            case "wait": guard step.button == nil, step.clicks == nil, step.x == nil, step.y == nil, step.key == nil, (1...3_600_000).contains(step.duration_ms ?? 0) else { throw Self.problem("A wait must contain only a duration between 1 ms and one hour.") }
            default: throw Self.problem("Unsupported macro step. Commands and scripts cannot run in a macro.")
            }
        }
    }
    static func read(_ url: URL) throws -> Self {
        let attributes = try FileManager.default.attributesOfItem(atPath:url.path)
        guard ((attributes[.size] as? NSNumber)?.intValue ?? maximumBytes+1) <= maximumBytes else { throw problem("Macro files must be smaller than 1 MB.") }
        let handle = try FileHandle(forReadingFrom:url); defer { try? handle.close() }
        let data = try handle.read(upToCount:maximumBytes+1) ?? Data()
        guard data.count <= maximumBytes else { throw problem("Macro file is too large.") }
        guard let object = try JSONSerialization.jsonObject(with:data) as? [String:Any], Set(object.keys) == Set(["format","version","name","steps"]), let items = object["steps"] as? [[String:Any]] else { throw problem("Unexpected macro fields. Only NetVista macro data is supported.") }
        let fields: [String:Set<String>] = ["click":["type","button","clicks","x","y"],"key":["type","key"],"wait":["type","duration_ms"]]
        for item in items {
            guard let type = item["type"] as? String, let allowed = fields[type], Set(item.keys).isSubset(of:allowed) else { throw problem("Unexpected macro step fields. Scripts and commands cannot run.") }
        }
        let result = try JSONDecoder().decode(Self.self,from:data); try result.validate(); return result
    }
    func write(_ url: URL) throws {
        try validate(); let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted,.sortedKeys]
        let data = try encoder.encode(self)
        guard data.count <= Self.maximumBytes else { throw Self.problem("Macro file is too large.") }
        try data.write(to:url,options:.atomic)
    }
}

enum AutoClickerTiming {
    static let unitTitles = ["ms", "seconds", "minutes", "hours"]
    static let multipliers: [Double] = [1, 1000, 60_000, 3_600_000]
    static func milliseconds(_ value: Double, unit: Int) throws -> Double {
        guard multipliers.indices.contains(unit), value.isFinite else { throw AutoClickerMacro.problem("Enter a valid interval and unit.") }
        let result = value * multipliers[unit]
        guard result.isFinite, (0.1-1e-12...86_400_000+1e-6).contains(result) else { throw AutoClickerMacro.problem("The interval must be from 0.1 milliseconds to 24 hours.") }
        return min(86_400_000,max(0.1,result)) // tolerate unit-conversion rounding only
    }
}

// Short, cancellable waits keep Stop responsive even during a long macro wait.
// No event monitor or recording is installed. Emergency keys are polled only
// while a run is explicitly armed, and no keystrokes are stored.
final class AutoClickerRunner {
    static var applicationName: String { Bundle.main.object(forInfoDictionaryKey:"CFBundleDisplayName") as? String ?? "NetVista Studio" }
    private let condition = NSCondition()
    private var cancelled = true
    private var running = false
    private var generation = UUID()
    var onStatus: ((String) -> Void)?
    var onFinished: (() -> Void)?
    var isRunning: Bool { condition.lock(); defer { condition.unlock() }; return running }
    deinit { stop() }
    func stop() { condition.lock(); cancelled = true; condition.broadcast(); condition.unlock() }
    func stopAndDrain() {
        let deadline = Date(timeIntervalSinceNow:0.5)
        condition.lock(); cancelled = true; condition.broadcast()
        while running && Date() < deadline { _ = condition.wait(until:deadline) }
        condition.unlock()
    }
    private func shouldStop() -> Bool {
        condition.lock(); let result = cancelled; condition.unlock()
        if result { return true }
        if CGEventSource.keyState(.hidSystemState,key:53) || CGEventSource.keyState(.hidSystemState,key:100) { return true }
        if let point = CGEvent(source:nil)?.location, point.x >= 0, point.y >= 0, point.x <= 4, point.y <= 4 { return true }
        return false
    }
    private func wait(_ seconds: Double) -> Bool {
        let deadline = ProcessInfo.processInfo.systemUptime + seconds
        while ProcessInfo.processInfo.systemUptime < deadline {
            if shouldStop() { return false }
            condition.lock()
            if !cancelled { _ = condition.wait(until:Date(timeIntervalSinceNow:min(0.02,max(0,deadline-ProcessInfo.processInfo.systemUptime)))) }
            condition.unlock()
        }
        return !shouldStop()
    }
    private func report(_ text: String, token: UUID) {
        DispatchQueue.main.async { [weak self] in guard let self, self.generation == token else { return }; self.onStatus?(text) }
    }
    func start(steps: [AutoClickerStep], repeats: Int?, intervalMS: Double, delaySeconds: Double) throws {
        try AutoClickerMacro(name:"Run",steps:steps).validate()
        guard repeats == nil || (1...1_000_000).contains(repeats!), intervalMS.isFinite, (0.1...86_400_000).contains(intervalMS), delaySeconds.isFinite, (1...30).contains(delaySeconds) else { throw AutoClickerMacro.problem("Check repeat count, interval (0.1 ms–24 hours), and start delay (1–30 seconds).") }
        guard CGPreflightPostEventAccess() else { throw AutoClickerMacro.problem("Allow \(Self.applicationName) in System Settings → Privacy & Security → Accessibility (or Device Control and Data Access), then press Start again. No clicks have been sent.") }
        condition.lock(); guard !running else { condition.unlock(); return }; cancelled = false; running = true; generation = UUID(); let token = generation; condition.unlock()
        DispatchQueue.global(qos:.userInitiated).async { [weak self] in
            guard let self else { return }
            self.report("Starting in \(Int(delaySeconds)) seconds. Switch to your target. Escape or F8 stops.",token:token)
            var completed = 0
            var lastProgress = ProcessInfo.processInfo.systemUptime
            var failureReason: String?
            if self.wait(delaySeconds) {
                loop: while repeats == nil || completed < repeats! {
                    for step in steps {
                        guard !self.shouldStop() else { break loop }
                        if step.type == "wait" { guard self.wait(Double(step.duration_ms!)/1000) else { break loop } }
                        else {
                            guard CGPreflightPostEventAccess() else { failureReason = "Stopped: permission to send input was removed."; break loop }
                            if !self.send(step) { if !self.shouldStop() { failureReason = "Stopped: the target coordinate is not on a connected screen." }; break loop }
                        }
                    }
                    completed += 1
                    let uptime = ProcessInfo.processInfo.systemUptime
                    if completed == repeats || uptime-lastProgress >= 0.1 {
                        self.report("Running · \(completed)" + (repeats.map { " / \($0)" } ?? "") + " cycles",token:token)
                        lastProgress = uptime
                    }
                    if completed != repeats && !self.wait(intervalMS/1000) { break }
                }
            }
            let stopped = repeats == nil || completed < repeats!
            self.condition.lock(); self.running = false; self.cancelled = true; self.condition.broadcast(); self.condition.unlock()
            self.report(failureReason ?? (stopped ? "Stopped safely · \(completed) cycles completed" : "Finished · \(completed) cycles"),token:token)
            DispatchQueue.main.async { [weak self] in guard let self, self.generation == token else { return }; self.onFinished?() }
        }
    }
    private func send(_ step: AutoClickerStep) -> Bool {
        let source = CGEventSource(stateID:.privateState)
        if step.type == "key", let code = AutoClickerMacro.keyCodes[step.key ?? ""] {
            CGEvent(keyboardEventSource:source,virtualKey:code,keyDown:true)?.post(tap:.cghidEventTap)
            CGEvent(keyboardEventSource:source,virtualKey:code,keyDown:false)?.post(tap:.cghidEventTap)
            return true
        }
        guard let point = step.x.flatMap({ x in step.y.map { CGPoint(x:x,y:$0) } }) ?? CGEvent(source:nil)?.location else { return false }
        var displays = [CGDirectDisplayID](repeating:0,count:32); var count: UInt32 = 0
        guard CGGetActiveDisplayList(32,&displays,&count) == .success, displays.prefix(Int(count)).contains(where:{ CGDisplayBounds($0).contains(point) }) else { return false }
        let button: CGMouseButton = step.button == "right" ? .right : step.button == "middle" ? .center : .left
        let down: CGEventType = button == .left ? .leftMouseDown : button == .right ? .rightMouseDown : .otherMouseDown
        let up: CGEventType = button == .left ? .leftMouseUp : button == .right ? .rightMouseUp : .otherMouseUp
        for index in 1...(step.clicks ?? 1) {
            if shouldStop() { return false }
            // Always release an emitted down-event, including when Stop arrives.
            let press = CGEvent(mouseEventSource:source,mouseType:down,mouseCursorPosition:point,mouseButton:button)
            let release = CGEvent(mouseEventSource:source,mouseType:up,mouseCursorPosition:point,mouseButton:button)
            press?.setIntegerValueField(.mouseEventClickState,value:Int64(index)); release?.setIntegerValueField(.mouseEventClickState,value:Int64(index))
            press?.post(tap:.cghidEventTap); release?.post(tap:.cghidEventTap)
            if index < (step.clicks ?? 1) && !wait(0.04) { return false }
        }
        return true
    }
}

private final class AutoClickerScrollDocument: NSView {
    override var isFlipped: Bool { true }
}

// All permission-changing actions are explicit. Injectable actions let UI checks
// exercise the setup flow without prompting, changing TCC, or sending input.
struct AutoClickerMacAccess {
    var applicationURL: URL
    var localBuild: Bool
    var isTrusted: () -> Bool
    var requestTrust: () -> Void
    var openSettings: () -> Bool
    var revealApplication: () -> Void

    static var system: Self {
        let applicationURL = Bundle.main.bundleURL
        return Self(applicationURL:applicationURL,
            localBuild:Bundle.main.object(forInfoDictionaryKey:"NetVistaSigningMode") as? String == "local-development",
            // Match the permission to the CoreGraphics API actually sending
            // input, rather than confusing AX UI-inspection trust with posting.
            isTrusted:{ CGPreflightPostEventAccess() },
            requestTrust:{ _ = CGRequestPostEventAccess() },
            openSettings:{ NSWorkspace.shared.open(URL(string:"x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!) },
            revealApplication:{ NSWorkspace.shared.activateFileViewerSelecting([applicationURL]) })
    }
}

final class AutoClickerViewController: NSViewController, NSTableViewDataSource, NSTableViewDelegate, NSWindowDelegate, NSTextFieldDelegate {
    var onShowStudioHome: (() -> Void)?
    var showsStudioHome = true
    private let runner = AutoClickerRunner()
    private let mode = NSSegmentedControl(labels:["Auto click","Macro"],trackingMode:.selectOne,target:nil,action:nil)
    private let mouseButton = NSPopUpButton()
    private let clickCount = NSPopUpButton()
    private let target = NSPopUpButton()
    private let interval = NSTextField(string:"100")
    private let intervalUnit = NSPopUpButton()
    private var previousIntervalUnit = 0
    private let intervalDescription = NSTextField(wrappingLabelWithString:"")
    private let repeats = NSTextField(string:"100")
    private let untilStopped = NSButton(checkboxWithTitle:"Until stopped",target:nil,action:nil)
    private let hotkeyKey = NSPopUpButton()
    private let hotkeyControl = NSButton(checkboxWithTitle:"Ctrl",target:nil,action:nil)
    private let hotkeyAlt = NSButton(checkboxWithTitle:"Option",target:nil,action:nil)
    private let hotkeyShift = NSButton(checkboxWithTitle:"Shift",target:nil,action:nil)
    private let hotkeyCommand = NSButton(checkboxWithTitle:"⌘",target:nil,action:nil)
    private let hotkeyEnable = NSButton(checkboxWithTitle:"Enable hotkey",target:nil,action:nil)
    private let hotkeyDescription = NSTextField(wrappingLabelWithString:"Hotkey disabled. Nothing starts until you enable it or press Start.")
    private let globalHotkey: AutoClickerHotkeyController
    private let delay = NSTextField(string:"3")
    private let xField = NSTextField(string:"400")
    private let yField = NSTextField(string:"400")
    private let macroName = NSTextField(string:"My macro")
    private let waitField = NSTextField(string:"500")
    private let key = NSPopUpButton()
    private let table = NSTableView()
    private let status = NSTextField(wrappingLabelWithString:"Ready. Choose a target, set your timing, then press Start.")
    private let permission = NSTextField(wrappingLabelWithString:"")
    private let macAccess: AutoClickerMacAccess
    private let setupButton = NSButton(title:"Set up Mac access…",target:nil,action:nil)
    private var setupWindow: NSWindow?
    private var setupStatus: NSTextField?
    private var setupSettingsButton: NSButton?
    private var permissionWasTrusted: Bool?
    private var settingsOpenFailed = false
    private var activationObserver: NSObjectProtocol?
    private let start = NSButton(title:"Start",target:nil,action:nil)
    private let stop = NSButton(title:"Stop · Esc / F8",target:nil,action:nil)
    private let macroPanel = NSStackView()
    private var editControls: [NSControl] = []
    private var macroSteps: [AutoClickerStep] = []
    private var statusTimer: Timer?
    private var localMonitor: Any?

    init(macAccess: AutoClickerMacAccess = .system, globalHotkey:AutoClickerHotkeyController = AutoClickerHotkeyController()) {
        self.macAccess = macAccess
        self.globalHotkey = globalHotkey
        super.init(nibName:nil,bundle:nil)
    }
    required init?(coder:NSCoder) { fatalError("Use init(macAccess:)") }

    deinit {
        globalHotkey.disarm(); runner.stop(); statusTimer?.invalidate()
        if let activationObserver { NotificationCenter.default.removeObserver(activationObserver) }
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }
    }
    override func loadView() {
        let root = NSView(); root.wantsLayer = true; root.layer?.backgroundColor = NSColor(calibratedWhite:0.105,alpha:1).cgColor
        root.appearance = NSAppearance(named:.darkAqua); view = root
        let shell = NSStackView(); shell.orientation = .vertical; shell.alignment = .leading; shell.spacing = 16; shell.translatesAutoresizingMaskIntoConstraints = false; root.addSubview(shell)
        NSLayoutConstraint.activate([shell.leadingAnchor.constraint(equalTo:root.leadingAnchor,constant:24),shell.trailingAnchor.constraint(equalTo:root.trailingAnchor,constant:-24),shell.topAnchor.constraint(equalTo:root.topAnchor,constant:24),shell.bottomAnchor.constraint(equalTo:root.bottomAnchor,constant:-20)])
        let headingPanel = NSStackView(); headingPanel.orientation = .vertical; headingPanel.alignment = .leading; headingPanel.spacing = 12
        add(headingPanel,to:shell)
        let content = NSStackView(); content.orientation = .vertical; content.alignment = .leading; content.spacing = 18; content.detachesHiddenViews = true; content.translatesAutoresizingMaskIntoConstraints = false
        let scroll = NSScrollView(); scroll.drawsBackground = true; scroll.backgroundColor = NSColor(calibratedWhite:0.135,alpha:1); scroll.hasVerticalScroller = true; scroll.autohidesScrollers = true; scroll.borderType = .noBorder; scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.setContentHuggingPriority(.defaultLow,for:.vertical); scroll.setContentCompressionResistancePriority(.defaultLow,for:.vertical)
        let document = AutoClickerScrollDocument(); document.translatesAutoresizingMaskIntoConstraints = false; scroll.documentView = document; document.addSubview(content)
        NSLayoutConstraint.activate([document.leadingAnchor.constraint(equalTo:scroll.contentView.leadingAnchor),document.trailingAnchor.constraint(equalTo:scroll.contentView.trailingAnchor),document.topAnchor.constraint(equalTo:scroll.contentView.topAnchor),content.leadingAnchor.constraint(equalTo:document.leadingAnchor,constant:24),content.trailingAnchor.constraint(equalTo:document.trailingAnchor,constant:-24),content.topAnchor.constraint(equalTo:document.topAnchor,constant:24),content.bottomAnchor.constraint(equalTo:document.bottomAnchor,constant:-24),scroll.heightAnchor.constraint(greaterThanOrEqualToConstant:140)])
        let home = button("Studio Home",#selector(homeAction)); home.isHidden = !showsStudioHome
        editControls.removeAll { $0 === home } // Home remains a safe exit while armed.
        let heading = label("Auto Clicker",size:26,weight:.semibold)
        add(row([heading,NSView(),home]),to:headingPanel)
        add(label("DESKTOP AUTOMATION  /  NETVISTA STUDIO",size:10,weight:.semibold),to:headingPanel)
        add(wrap("Timed clicks and editable macro steps. Only run automation where it is allowed; some games and protected apps reject synthetic input."),to:headingPanel)
        mode.selectedSegment = 0; mode.target = self; mode.action = #selector(modeChanged); editControls.append(mode); add(mode,to:headingPanel)
        add(scroll,to:shell)
        mouseButton.addItems(withTitles:["Left","Right","Middle"]); clickCount.addItems(withTitles:["Single click","Double click"]); target.addItems(withTitles:["Current pointer","Fixed coordinates"])
        intervalUnit.addItems(withTitles:AutoClickerTiming.unitTitles)
        intervalUnit.target = self; intervalUnit.action = #selector(intervalUnitChanged); interval.delegate = self
        untilStopped.target = self; untilStopped.action = #selector(repeatChanged)
        for control in [mouseButton,clickCount,target,key] { editControls.append(control) }
        let settings = NSGridView(views:[
            [label("Mouse button"),mouseButton,label("Click type"),clickCount],
            [label("Target"),target,label("X / Y (screen pixels)"),row([xField,yField])],
            [label("Interval / cycle wait"),row([interval,intervalUnit]),label("Repeat count"),row([repeats,untilStopped])],
            [label("Start delay (seconds)"),delay,button("Capture pointer in 3 sec",#selector(capturePoint)),NSView()]
        ]); settings.rowSpacing = 12; settings.columnSpacing = 16; add(settings,to:content)
        editControls.append(contentsOf:[intervalUnit,untilStopped])
        intervalDescription.font = .systemFont(ofSize:11); intervalDescription.textColor = .secondaryLabelColor
        add(intervalDescription,to:content); timingChanged()
        hotkeyKey.addItems(withTitles:(1...12).filter { $0 != 8 }.map { "F\($0)" } + Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789").map(String.init) + ["Space","ArrowUp","ArrowDown","ArrowLeft","ArrowRight"])
        hotkeyKey.selectItem(withTitle:"F6")
        let preferences = UserDefaults.standard.dictionary(forKey:"netvista.autoclicker.hotkey") ?? [:]
        if let savedKey = preferences["key"] as? String, hotkeyKey.itemTitles.contains(savedKey) { hotkeyKey.selectItem(withTitle:savedKey) }
        for (key,control) in [("control",hotkeyControl),("alt",hotkeyAlt),("shift",hotkeyShift),("command",hotkeyCommand)] { control.state = preferences[key] as? Bool == true ? .on : .off }
        hotkeyEnable.target = self; hotkeyEnable.action = #selector(toggleHotkey)
        add(row([label("Start/stop key"),hotkeyKey,hotkeyControl,hotkeyAlt,hotkeyShift,hotkeyCommand,hotkeyEnable]),to:headingPanel)
        hotkeyDescription.font = .systemFont(ofSize:11); hotkeyDescription.textColor = .secondaryLabelColor; add(hotkeyDescription,to:content)
        add(wrap("The same key starts and stops. Escape and F8 stay reserved for emergency stop. Enabled shortcuts are reserved system-wide; use a function key or modifiers to avoid game controls. Some keyboards need Fn with F-keys."),to:content)
        for field in [interval,repeats,delay,xField,yField,waitField,macroName] { field.widthAnchor.constraint(greaterThanOrEqualToConstant:80).isActive = true; editControls.append(field) }
        target.target = self; target.action = #selector(targetChanged); targetChanged()
        macroPanel.orientation = .vertical; macroPanel.alignment = .leading; macroPanel.spacing = 12; add(macroPanel,to:content)
        add(NSBox.separator(),to:macroPanel)
        let macroHeader = row([label("MACRO STEPS",size:11,weight:.semibold),macroName,button("Open…",#selector(openMacro)),button("Save…",#selector(saveMacro))]); add(macroHeader,to:macroPanel)
        key.addItems(withTitles:Array(AutoClickerMacro.keyCodes.keys).sorted()); key.selectItem(withTitle:"space")
        add(row([button("+ Click",#selector(addClick)),key,button("+ Key",#selector(addKey)),waitField,button("+ Wait (ms)",#selector(addWait))]),to:macroPanel)
        let column = NSTableColumn(identifier:NSUserInterfaceItemIdentifier("step")); column.title = "Step · target / value"; table.addTableColumn(column); table.headerView = nil
        table.delegate = self; table.dataSource = self; table.rowHeight = 32; table.allowsEmptySelection = true; table.usesAlternatingRowBackgroundColors = true
        let list = NSScrollView(); list.documentView = table; list.hasVerticalScroller = true; list.borderType = .bezelBorder; list.heightAnchor.constraint(equalToConstant:165).isActive = true; add(list,to:macroPanel)
        add(row([button("Move up",#selector(moveStepUp)),button("Move down",#selector(moveStepDown)),button("Edit selected…",#selector(editStep)),button("Delete step",#selector(deleteStep))]),to:macroPanel)
        add(wrap("Build a sequence with Click, Key and Wait. Click steps use the current pointer unless Fixed coordinates is selected. Macro files work across the desktop editions; screen coordinates may need adjusting on another computer."),to:macroPanel)
        let footer = NSStackView(); footer.orientation = .vertical; footer.alignment = .leading; footer.spacing = 10; footer.setContentHuggingPriority(.required,for:.vertical); footer.setContentCompressionResistancePriority(.required,for:.vertical); add(footer,to:shell)
        add(NSBox.separator(),to:footer)
        start.target = self; start.action = #selector(startAction); start.bezelStyle = .rounded; start.keyEquivalent = ""; start.contentTintColor = .systemGreen
        stop.target = self; stop.action = #selector(stopAction); stop.bezelStyle = .rounded; stop.contentTintColor = .systemRed; stop.isEnabled = false
        setupButton.target = self; setupButton.action = #selector(requestPermission); setupButton.bezelStyle = .rounded
        add(row([start,stop,setupButton,permission]),to:footer)
        status.font = .monospacedSystemFont(ofSize:12,weight:.medium); status.textColor = .labelColor; add(status,to:footer)
        add(wrap("Esc / F8 or the primary screen’s top-left corner stops. Closing this window or quitting cancels the run. No keystrokes are recorded. Macro files cannot execute scripts."),to:footer)
        runner.onStatus = { [weak self] text in self?.status.stringValue = text }
        runner.onFinished = { [weak self] in self?.setRunning(false) }
        refreshPermission()
        modeChanged()
        // Passive status checks do not ask for access. Prompt only by explicit button.
        statusTimer = Timer.scheduledTimer(withTimeInterval:2,repeats:true) { [weak self] _ in self?.refreshPermission() }
        activationObserver = NotificationCenter.default.addObserver(forName:NSApplication.didBecomeActiveNotification,object:NSApp,queue:.main) { [weak self] _ in self?.refreshPermission() }
    }
    override func viewDidAppear() {
        super.viewDidAppear(); view.window?.title = "NetVista Studio — Auto Clicker"; view.window?.delegate = self
        if statusTimer == nil { statusTimer = Timer.scheduledTimer(withTimeInterval:2,repeats:true) { [weak self] _ in self?.refreshPermission() } }
        refreshPermission()
        if localMonitor == nil {
            localMonitor = NSEvent.addLocalMonitorForEvents(matching:.keyDown) { [weak self] event in
                if event.keyCode == 53 || event.keyCode == 100 { self?.runner.stop() }
                return event
            }
        }
    }
    func cancelRun() { globalHotkey.disarm(); hotkeyEnable.state = .off; runner.stopAndDrain(); updateHotkeyControls() }
    func windowDidBecomeKey(_ notification:Notification) { refreshPermission() }
    func windowWillClose(_ notification: Notification) {
        cancelRun(); closeMacSetup(); statusTimer?.invalidate(); statusTimer = nil
    }
    func numberOfRows(in tableView: NSTableView) -> Int { macroSteps.count }
    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? { label("\(row+1).  \(macroSteps[row].summary)") }
    private func add(_ child: NSView,to stack: NSStackView) { stack.addArrangedSubview(child); child.widthAnchor.constraint(equalTo:stack.widthAnchor).isActive = true }
    private func label(_ text:String,size:CGFloat = 12,weight:NSFont.Weight = .regular) -> NSTextField { let field = NSTextField(labelWithString:text); field.font = .systemFont(ofSize:size,weight:weight); return field }
    private func wrap(_ text:String) -> NSTextField { let field = NSTextField(wrappingLabelWithString:text); field.font = .systemFont(ofSize:12); field.textColor = .secondaryLabelColor; return field }
    private func row(_ children:[NSView]) -> NSStackView { let stack = NSStackView(views:children); stack.orientation = .horizontal; stack.spacing = 10; stack.alignment = .centerY; return stack }
    private func button(_ title:String,_ action:Selector) -> NSButton { let result = NSButton(title:title,target:self,action:action); result.bezelStyle = .rounded; editControls.append(result); return result }
    private func integer(_ field:NSTextField,_ range:ClosedRange<Int>,_ title:String) throws -> Int { guard let value = Int(field.stringValue), range.contains(value) else { throw AutoClickerMacro.problem("\(title) must be between \(range.lowerBound) and \(range.upperBound).") }; return value }
    private func currentClick() throws -> AutoClickerStep {
        var point: CGPoint?
        if target.indexOfSelectedItem == 1 { point = CGPoint(x:try integer(xField,-100000...100000,"X"),y:try integer(yField,-100000...100000,"Y")) }
        return .click(button:mouseButton.titleOfSelectedItem!.lowercased(),clicks:clickCount.indexOfSelectedItem+1,point:point)
    }
    private func updateSteps(_ selected:Int? = nil) { table.reloadData(); if let selected, macroSteps.indices.contains(selected) { table.selectRowIndexes(IndexSet(integer:selected),byExtendingSelection:false) } }
    private func error(_ error:Error) { status.stringValue = error.localizedDescription; NSSound.beep() }
    private func setRunning(_ running:Bool) { stop.isEnabled = running; for control in editControls { control.isEnabled = !running }; if !running { targetChanged(); repeatChanged() }; updateHotkeyControls(); refreshPermission() }
    private func refreshPermission() {
        let trusted = macAccess.isTrusted()
        let previous = permissionWasTrusted
        permissionWasTrusted = trusted
        if previous == true && !trusted {
            cancelRun()
            status.stringValue = "Mac access was turned off. Automation stopped and the hotkey was disabled."
        } else if previous == false && trusted {
            status.stringValue = "Mac access is ready. Nothing started automatically; press Start when you are ready."
        }
        start.isEnabled = trusted && !runner.isRunning
        start.toolTip = trusted ? "Run the chosen settings after the countdown" : "Set up Mac access before starting. Your settings remain editable."
        hotkeyEnable.isEnabled = trusted
        hotkeyEnable.toolTip = trusted ? "Explicitly reserve this shortcut; this does not start clicking" : "Set up Mac access before enabling a global shortcut"
        setupButton.title = trusted ? "Mac access…" : "Set up Mac access…"
        permission.stringValue = trusted ? "Mac ready · access allowed" : "Mac setup needed · no clicks sent"
        permission.textColor = trusted ? .systemGreen : .secondaryLabelColor
        setupStatus?.stringValue = trusted ? "Ready — this copy of NetVista Studio has access. Close this panel and press Start when ready." : "Not ready — macOS has not allowed this copy of NetVista Studio to control the mouse and keyboard."
        if !trusted && settingsOpenFailed { setupStatus?.stringValue = "Open System Settings manually, then Privacy & Security → Accessibility (or Device Control and Data Access). Press Check Again when you return." }
        setupStatus?.textColor = trusted ? .systemGreen : .secondaryLabelColor
        setupSettingsButton?.title = trusted ? "Open Mac Settings" : "Open Mac Settings…"
    }
    @objc private func homeAction() { cancelRun(); closeMacSetup(); onShowStudioHome?() }
    private func chosenHotkey() -> AutoClickerHotkeyBinding {
        AutoClickerHotkeyBinding(key:(hotkeyKey.titleOfSelectedItem ?? "F6").lowercased(), control:hotkeyControl.state == .on, alt:hotkeyAlt.state == .on, shift:hotkeyShift.state == .on, command:hotkeyCommand.state == .on)
    }
    private func updateHotkeyControls() {
        let editable = !globalHotkey.isArmed && !runner.isRunning
        for control in [hotkeyKey as NSControl,hotkeyControl,hotkeyAlt,hotkeyShift,hotkeyCommand] { control.isEnabled = editable }
        if globalHotkey.isArmed { hotkeyDescription.stringValue = "\(chosenHotkey().title) is enabled · press once to start, again to stop. Escape always cancels." }
        else { hotkeyDescription.stringValue = "Hotkey disabled. Enable it deliberately; it is never enabled automatically on launch." }
    }
    @objc private func toggleHotkey() {
        if hotkeyEnable.state != .on { cancelRun(); status.stringValue = "Hotkey disabled. Automation stopped."; return }
        do {
            guard macAccess.isTrusted() else { throw AutoClickerMacro.problem("Set up Mac access first. No hotkey was enabled and no clicks were sent.") }
            let binding = chosenHotkey(); try binding.validate()
            try globalHotkey.arm(binding:binding) { [weak self] in
                guard let self else { return }
                if self.runner.isRunning { self.stopAction() }
                else if NSApp.modalWindow == nil { self.startAction() }
                else { self.status.stringValue = "Close the open dialog before starting from the hotkey." }
            }
            UserDefaults.standard.set(["key":hotkeyKey.titleOfSelectedItem ?? "F6","control":binding.control,"alt":binding.alt,"shift":binding.shift,"command":binding.command],forKey:"netvista.autoclicker.hotkey")
            status.stringValue = "Hotkey enabled. Press \(binding.title) when ready; enabling it does not start clicking."
        } catch { globalHotkey.disarm(); hotkeyEnable.state = .off; self.error(error) }
        updateHotkeyControls()
    }
    @objc private func repeatChanged() { repeats.isEnabled = !runner.isRunning && untilStopped.state != .on }
    @objc private func intervalUnitChanged() {
        let nextUnit = intervalUnit.indexOfSelectedItem
        if let value = Double(interval.stringValue), let milliseconds = try? AutoClickerTiming.milliseconds(value,unit:previousIntervalUnit), AutoClickerTiming.multipliers.indices.contains(nextUnit) {
            interval.stringValue = String(milliseconds/AutoClickerTiming.multipliers[nextUnit])
        }
        previousIntervalUnit = nextUnit
        timingChanged()
    }
    @objc private func timingChanged() {
        do {
            guard let value = Double(interval.stringValue) else { throw AutoClickerMacro.problem("Enter a number for the interval.") }
            let milliseconds = try AutoClickerTiming.milliseconds(value,unit:intervalUnit.indexOfSelectedItem)
            intervalDescription.textColor = .secondaryLabelColor
            intervalDescription.stringValue = milliseconds < 1000 ? "Requested pause: \(milliseconds) ms · up to \(String(format:"%.1f",1000/milliseconds)) cycles/s before processing overhead. Actual speed depends on the OS and target app." : "Requested pause: \(milliseconds/1000) seconds between cycles. Long waits remain cancellable."
        } catch { intervalDescription.textColor = .systemRed; intervalDescription.stringValue = error.localizedDescription }
    }
    func controlTextDidChange(_ notification: Notification) { if notification.object as? NSTextField === interval { timingChanged() } }
    @objc private func modeChanged() {
        macroPanel.isHidden = mode.selectedSegment == 0
        macroPanel.invalidateIntrinsicContentSize(); macroPanel.superview?.invalidateIntrinsicContentSize(); view.needsLayout = true
        status.stringValue = mode.selectedSegment == 0 ? "Auto click repeats your click settings. Macro steps are not run in this mode." : "Macro mode runs the listed steps, then waits the cycle interval before repeating."
    }
    @objc private func targetChanged() { let fixed = target.indexOfSelectedItem == 1; xField.isEnabled = fixed; yField.isEnabled = fixed }
    @objc private func requestPermission() {
        guard !runner.isRunning else { status.stringValue = "Stop the current run before changing Mac setup."; return }
        if let setupWindow { setupWindow.makeKeyAndOrderFront(nil); return }
        guard let host = view.window else { return }
        // Entering setup always disarms the hotkey; closing a settings dialog
        // cannot unexpectedly start a previously armed run in another app.
        cancelRun()
        let panel = NSWindow(contentRect:NSRect(x:0,y:0,width:610,height:470),styleMask:[.titled],backing:.buffered,defer:false)
        panel.title = "Mac setup — Auto Clicker"; panel.appearance = NSAppearance(named:.darkAqua)
        let body = NSStackView(); body.orientation = .vertical; body.alignment = .leading; body.spacing = 16; body.translatesAutoresizingMaskIntoConstraints = false
        let root = NSView(); panel.contentView = root; root.addSubview(body)
        NSLayoutConstraint.activate([body.leadingAnchor.constraint(equalTo:root.leadingAnchor,constant:24),body.trailingAnchor.constraint(equalTo:root.trailingAnchor,constant:-24),body.topAnchor.constraint(equalTo:root.topAnchor,constant:24),body.bottomAnchor.constraint(lessThanOrEqualTo:root.bottomAnchor,constant:-24)])
        add(label("Allow clicks on this Mac",size:23,weight:.semibold),to:body)
        let state = wrap(""); setupStatus = state; add(state,to:body)
        add(wrap("1. Open Mac Settings below.\n2. Under Privacy & Security → Accessibility (or Device Control and Data Access), allow NetVista Studio.\n3. Come back here and press Check Again. Nothing starts by itself."),to:body)
        let settings = NSButton(title:"Open Mac Settings…",target:self,action:#selector(openMacSettings)); settings.bezelStyle = .rounded; setupSettingsButton = settings
        let reveal = NSButton(title:"Show This App in Finder",target:self,action:#selector(revealMacApplication)); reveal.bezelStyle = .rounded
        add(row([settings,reveal]),to:body)
        let path = wrap(macAccess.applicationURL.path); path.font = .monospacedSystemFont(ofSize:11,weight:.regular); path.isSelectable = true; add(path,to:body)
        let warning = macAccess.localBuild ? "This is a local development build, not a Developer ID release. Rebuilding it can make a previous permission entry stale." : "If the switch is already on but this panel says Not ready, macOS may have saved permission for another copy or an older build."
        add(wrap(warning + "\nIn Settings, remove only the old NetVista permission entry, then add the exact app shown above using +. If macOS asks, reopen the app afterward. This does not delete your projects. Do not disable Mac security."),to:body)
        add(NSBox.separator(),to:body)
        let check = NSButton(title:"Check Again",target:self,action:#selector(checkMacAccess)); check.bezelStyle = .rounded
        let done = NSButton(title:"Done",target:self,action:#selector(closeMacSetup)); done.bezelStyle = .rounded; done.keyEquivalent = "\r"
        add(row([check,NSView(),done]),to:body)
        setupWindow = panel; refreshPermission(); host.beginSheet(panel)
    }
    @objc private func openMacSettings() {
        macAccess.requestTrust()
        settingsOpenFailed = !macAccess.openSettings()
        refreshPermission()
        // The OS prompt is asynchronous. Never infer consent from opening it.
        DispatchQueue.main.async { [weak self] in self?.refreshPermission() }
    }
    @objc private func revealMacApplication() { macAccess.revealApplication() }
    @objc private func checkMacAccess() { refreshPermission() }
    @objc private func closeMacSetup() {
        guard let panel = setupWindow else { return }
        panel.sheetParent?.endSheet(panel); panel.orderOut(nil)
        setupWindow = nil; setupStatus = nil; setupSettingsButton = nil
        refreshPermission()
    }
    @objc private func capturePoint() {
        guard !runner.isRunning else { return }; status.stringValue = "Move the pointer to your target. Capturing in 3 seconds…"
        DispatchQueue.main.asyncAfter(deadline:.now()+3) { [weak self] in
            guard let self, !self.runner.isRunning, let point = CGEvent(source:nil)?.location else { return }
            self.xField.stringValue = String(Int(point.x)); self.yField.stringValue = String(Int(point.y)); self.target.selectItem(at:1); self.targetChanged(); self.status.stringValue = "Captured \(Int(point.x)), \(Int(point.y)). Nothing was clicked."
        }
    }
    @objc private func addClick() { guard macroSteps.count < 1000 else { return }; do { macroSteps.append(try currentClick()); updateSteps(macroSteps.count-1) } catch { self.error(error) } }
    @objc private func addKey() { guard macroSteps.count < 1000 else { return }; macroSteps.append(AutoClickerStep(type:"key",key:key.titleOfSelectedItem)); updateSteps(macroSteps.count-1) }
    @objc private func addWait() { guard macroSteps.count < 1000 else { return }; do { macroSteps.append(.wait(try integer(waitField,1...3_600_000,"Wait"))); updateSteps(macroSteps.count-1) } catch { self.error(error) } }
    @objc private func deleteStep() { let row = table.selectedRow; guard macroSteps.indices.contains(row) else { return }; macroSteps.remove(at:row); updateSteps(min(row,macroSteps.count-1)) }
    private func move(_ offset:Int) { let row = table.selectedRow,next = row+offset; guard macroSteps.indices.contains(row), macroSteps.indices.contains(next) else { return }; macroSteps.swapAt(row,next); updateSteps(next) }
    @objc private func moveStepUp() { move(-1) }
    @objc private func moveStepDown() { move(1) }
    @objc private func editStep() {
        let selected = table.selectedRow; guard macroSteps.indices.contains(selected) else { return }
        let original = macroSteps[selected]
        let alert = NSAlert(); alert.messageText = "Edit step \(selected+1)"; alert.addButton(withTitle:"Save step"); alert.addButton(withTitle:"Cancel")
        let grid: NSGridView; let value = NSTextField(string:String(original.duration_ms ?? 500))
        let keyChoice = NSPopUpButton(); keyChoice.addItems(withTitles:Array(AutoClickerMacro.keyCodes.keys).sorted()); keyChoice.selectItem(withTitle:original.key ?? "space")
        let buttons = NSPopUpButton(); buttons.addItems(withTitles:["left","right","middle"]); buttons.selectItem(withTitle:original.button ?? "left")
        let clicks = NSPopUpButton(); clicks.addItems(withTitles:["Single click","Double click"]); clicks.selectItem(at:(original.clicks ?? 1)-1)
        let fixed = NSButton(checkboxWithTitle:"Use fixed coordinates",target:nil,action:nil); fixed.state = original.x == nil ? .off : .on
        let x = NSTextField(string:String(Int(original.x ?? 400))), y = NSTextField(string:String(Int(original.y ?? 400)))
        switch original.type {
        case "wait": grid = NSGridView(views:[[label("Wait (ms)"),value]])
        case "key": grid = NSGridView(views:[[label("Key"),keyChoice]])
        default: grid = NSGridView(views:[[label("Button"),buttons],[label("Click type"),clicks],[fixed,NSView()],[label("X"),x],[label("Y"),y]])
        }
        grid.frame = NSRect(x:0,y:0,width:370,height:original.type == "click" ? 175 : 45); grid.rowSpacing = 9; grid.columnSpacing = 12; alert.accessoryView = grid
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        do {
            let replacement: AutoClickerStep
            switch original.type {
            case "wait": replacement = .wait(try integer(value,1...3_600_000,"Wait"))
            case "key": replacement = AutoClickerStep(type:"key",key:keyChoice.titleOfSelectedItem)
            default:
                let point = fixed.state == .on ? CGPoint(x:try integer(x,-100000...100000,"X"),y:try integer(y,-100000...100000,"Y")) : nil
                replacement = .click(button:buttons.titleOfSelectedItem!,clicks:clicks.indexOfSelectedItem+1,point:point)
            }
            macroSteps[selected] = replacement; updateSteps(selected)
        } catch { self.error(error) }
    }
    @objc private func startAction() {
        do {
            guard macAccess.isTrusted() else { refreshPermission(); throw AutoClickerMacro.problem("Set up Mac access first. No clicks have been sent.") }
            guard setupWindow == nil else { throw AutoClickerMacro.problem("Close Mac setup before starting. No clicks have been sent.") }
            let steps = mode.selectedSegment == 0 ? [try currentClick()] : macroSteps
            if globalHotkey.isArmed && steps.contains(where:{ $0.type == "key" && $0.key == chosenHotkey().key }) { throw AutoClickerMacro.problem("The macro uses its own start/stop key. Choose another hotkey or disable the hotkey before running this macro.") }
            guard let value = Double(interval.stringValue) else { throw AutoClickerMacro.problem("Enter a valid interval number.") }
            let milliseconds = try AutoClickerTiming.milliseconds(value,unit:intervalUnit.indexOfSelectedItem)
            try runner.start(steps:steps,repeats:untilStopped.state == .on ? nil : integer(repeats,1...1_000_000,"Repeat count"),intervalMS:milliseconds,delaySeconds:Double(integer(delay,1...30,"Start delay")))
            setRunning(true)
        } catch { self.error(error) }
    }
    @objc private func stopAction() { runner.stop(); status.stringValue = "Stopping safely…" }
    @objc private func openMacro() {
        let panel = NSOpenPanel(); panel.title = "Open NetVista Macro"; panel.allowedContentTypes = [.json,UTType(filenameExtension:"netvistamacro") ?? .data]; panel.allowsOtherFileTypes = true; panel.allowsMultipleSelection = false
        panel.directoryURL = FileManager.default.urls(for:.downloadsDirectory,in:.userDomainMask).first
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { let document = try AutoClickerMacro.read(url); macroName.stringValue = document.name; macroSteps = document.steps; updateSteps(); mode.selectedSegment = 1; modeChanged(); status.stringValue = "Opened \(document.name). Review the steps before pressing Start." } catch { self.error(error) }
    }
    @objc private func saveMacro() {
        let document = AutoClickerMacro(name:macroName.stringValue,steps:macroSteps)
        do { try document.validate() } catch { self.error(error); return }
        let panel = NSSavePanel(); panel.title = "Save NetVista Macro"; panel.allowedContentTypes = [UTType(filenameExtension:"netvistamacro") ?? .data,.json]; panel.allowsOtherFileTypes = true; panel.nameFieldStringValue = "\(document.name).netvistamacro"
        panel.directoryURL = FileManager.default.urls(for:.downloadsDirectory,in:.userDomainMask).first
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try document.write(url); status.stringValue = "Saved \(url.lastPathComponent) with editable steps." } catch { self.error(error) }
    }
    #if AUTO_CLICKER_UI_CHECKS
    func checkMacAccessState(trusted:Bool) {
        refreshPermission()
        precondition(start.isEnabled == (trusted && !runner.isRunning))
        precondition(hotkeyEnable.isEnabled == trusted)
        precondition(!runner.isRunning,"Permission checks must never start input")
        if !trusted { precondition(!globalHotkey.isArmed && hotkeyEnable.state == .off,"Permission revocation must disarm") }
    }
    func checkMacSetupIsInert() {
        requestPermission()
        precondition(setupWindow != nil && !runner.isRunning && !globalHotkey.isArmed)
        let bounds = setupWindow!.contentView!.bounds
        setupWindow!.contentView!.layoutSubtreeIfNeeded()
        func labels(_ view:NSView) -> [NSTextField] { (view as? NSTextField).map { [$0] } ?? view.subviews.flatMap { labels($0) } }
        let text = labels(setupWindow!.contentView!).map(\.stringValue).joined(separator:"\n")
        precondition(text.contains(macAccess.applicationURL.path),"Show the exact running bundle, not a guessed application path")
        for label in labels(setupWindow!.contentView!) {
            precondition(bounds.contains(label.convert(label.bounds,to:setupWindow!.contentView!)),"Setup text must fit its sheet")
        }
    }
    func checkMacSetupOpenSettings() { openMacSettings() }
    func checkMacSetupReveal() { revealMacApplication() }
    func checkMacSetupClose() { closeMacSetup(); precondition(setupWindow == nil && !runner.isRunning && !globalHotkey.isArmed) }
    func checkMacSetupFallback() { precondition(setupStatus?.stringValue.contains("manually") == true) }
    func checkMacArmForRevocation() {
        hotkeyEnable.state = .on; toggleHotkey()
        precondition(globalHotkey.isArmed && !runner.isRunning)
    }
    func checkConfigurationControls() throws {
        precondition(!globalHotkey.isArmed && hotkeyEnable.state == .off,"Opening the tool must not arm its shortcut")
        precondition(!hotkeyKey.itemTitles.contains("F8") && !hotkeyKey.itemTitles.contains("Escape"))
        let oldValue = interval.stringValue, oldUnit = intervalUnit.indexOfSelectedItem
        interval.stringValue = "0.1"; intervalUnit.selectItem(at:0); timingChanged()
        let fastest = try AutoClickerTiming.milliseconds(Double(interval.stringValue)!,unit:intervalUnit.indexOfSelectedItem)
        precondition(fastest == 0.1)
        interval.stringValue = "24"; intervalUnit.selectItem(at:3); timingChanged()
        precondition(intervalDescription.stringValue.contains("86400"))
        interval.stringValue = oldValue; intervalUnit.selectItem(at:oldUnit); timingChanged()
        previousIntervalUnit = oldUnit
        intervalUnit.selectItem(at:1); intervalUnitChanged()
        let converted = try AutoClickerTiming.milliseconds(Double(interval.stringValue)!,unit:1)
        let original = try AutoClickerTiming.milliseconds(Double(oldValue)!,unit:oldUnit)
        precondition(abs(converted-original) < 1e-8,"Changing units must preserve the requested speed")
        interval.stringValue = oldValue; intervalUnit.selectItem(at:oldUnit); previousIntervalUnit = oldUnit; timingChanged()
        untilStopped.state = .on; repeatChanged(); precondition(!repeats.isEnabled)
        untilStopped.state = .off; repeatChanged(); precondition(repeats.isEnabled)
        precondition(!runner.isRunning && !globalHotkey.isArmed)
    }
    func checkFixedControls(macro:Bool) {
        mode.selectedSegment = macro ? 1 : 0; modeChanged(); view.layoutSubtreeIfNeeded()
        for control in [start,stop,status] {
            let frame = control.convert(control.bounds,to:view)
            precondition(view.bounds.contains(frame),"Safety control must stay onscreen: \(frame) inside \(view.bounds)")
            precondition(frame.minX >= 20,"Control must retain outer padding")
        }
        let fieldFrame = xField.convert(xField.bounds,to:view)
        precondition(fieldFrame.minX >= 24 && fieldFrame.maxX <= view.bounds.width-24,"Scrollable settings must retain padding")
        precondition(macroPanel.isHidden == !macro,"Auto click hides macro construction controls")
        precondition(!runner.isRunning,"Layout checks must never arm automation")
    }
    #endif
}

private extension NSBox {
    static func separator() -> NSBox { let box = NSBox(); box.boxType = .separator; return box }
}
