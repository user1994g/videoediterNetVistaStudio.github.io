import Cocoa

/// Native source workspace for an isolated draft. Building/enabling is a
/// separate, explicitly confirmed action; saving source alone never runs it.
final class GameScriptEditorViewController: NSViewController, NSTextViewDelegate, NSWindowDelegate {
    private var script: GameScript
    private var savedScript: GameScript
    private let onSave: (GameScript) throws -> Void
    private let onBuildEnabled: (GameScript, @escaping (Result<Void,Error>) -> Void) -> Void
    private let code = NSTextView(), diagnostics = NSTextView(), name = NSTextField()
    private let status = NSTextField(labelWithString:"Source only · Not running")
    private var buildButton: GameButton!
    private var saveButton: GameButton!
    private var templatePicker: GamePopup!
    private var building = false
    private var highlightTask: DispatchWorkItem?
    private let ownerDescription: String

    init(script:GameScript,ownerDescription:String = "Commands control the object this script is attached to.",onSave:@escaping (GameScript)throws->Void,
         onBuildEnabled:@escaping (GameScript,@escaping(Result<Void,Error>)->Void)->Void) {
        self.script = script; savedScript = script; self.ownerDescription = ownerDescription; self.onSave = onSave; self.onBuildEnabled = onBuildEnabled
        super.init(nibName:nil,bundle:nil)
    }
    required init?(coder:NSCoder) { fatalError("Use the script initializer") }
    deinit { highlightTask?.cancel() }

    override func loadView() {
        view = NSView(frame:NSRect(x:0,y:0,width:1020,height:720)); view.wantsLayer = true
        view.appearance = NSAppearance(named:.darkAqua); view.layer?.backgroundColor = NSColor(calibratedWhite:0.09,alpha:1).cgColor
        let heading = NSTextField(labelWithString:"C++ Script Studio"); heading.font = .systemFont(ofSize:20,weight:.semibold)
        name.stringValue = script.name; name.placeholderString = "Script name"; name.widthAnchor.constraint(greaterThanOrEqualToConstant:160).isActive = true
        templatePicker = GamePopup(GameScriptTemplate.allCases.map(\.rawValue)) { [weak self] _ in self?.replaceWithTemplate() }
        let header = gameRow([heading,space(),name,gameLabel("EXAMPLE"),templatePicker]); header.spacing = 12
        let owner = NSTextField(labelWithString:ownerDescription); owner.textColor = .secondaryLabelColor; owner.font = .systemFont(ofSize:12); owner.lineBreakMode = .byTruncatingMiddle
        owner.setAccessibilityLabel("Script target: "+ownerDescription)

        configure(code,editable:true); code.string = script.source; code.delegate = self
        code.setAccessibilityLabel("C++ source editor")
        let source = NSScrollView(); source.documentView = code; source.hasVerticalScroller = true; source.hasHorizontalScroller = true
        source.borderType = .bezelBorder; source.autohidesScrollers = true
        code.minSize = NSSize(width:0,height:0); code.maxSize = NSSize(width:CGFloat.greatestFiniteMagnitude,height:CGFloat.greatestFiniteMagnitude)
        code.isVerticallyResizable = true; code.isHorizontallyResizable = true; code.autoresizingMask = [.width]
        code.textContainer?.containerSize = NSSize(width:CGFloat.greatestFiniteMagnitude,height:CGFloat.greatestFiniteMagnitude)
        code.textContainer?.widthTracksTextView = false
        source.verticalRulerView = GameScriptLineNumbers(textView:code,scrollView:source); source.hasVerticalRuler = true; source.rulersVisible = true

        configure(diagnostics,editable:false); diagnostics.setAccessibilityLabel("C++ compiler diagnostics and API guide")
        diagnostics.string = Self.guide
        let console = NSScrollView(); console.documentView = diagnostics; console.hasVerticalScroller = true
        diagnostics.autoresizingMask = [.width]; diagnostics.isVerticallyResizable = true
        diagnostics.textContainer?.widthTracksTextView = true
        console.borderType = .bezelBorder
        let consoleHeader = gameRow([gameLabel("BUILD OUTPUT / QUICK API",strong:true),space(),GameButton("API reference") { [weak self] in self?.showGuide() }])
        let caution = NSTextField(wrappingLabelWithString:"Trusted code only. C++ runs as a separate local program with your normal file and network access—not a security sandbox. Opening a game does not enable its scripts.")
        caution.font = .systemFont(ofSize:11); caution.textColor = .secondaryLabelColor
        caution.setContentCompressionResistancePriority(.required,for:.vertical)
        buildButton = GameButton("Build & Enable C++…") { [weak self] in self?.confirmBuild() }
        buildButton.bezelColor = .systemBlue
        saveButton = GameButton("Save source") { [weak self] in self?.saveDraft() }
        let close = GameButton("Close") { [weak self] in self?.requestClose() }
        let export = GameButton("Export source…") { [weak self] in self?.exportSource() }
        let importButton = GameButton("Import .cpp…") { [weak self] in self?.importSource() }
        status.font = .systemFont(ofSize:11); status.lineBreakMode = .byTruncatingTail
        let footer = gameRow([status,space(),importButton,export,close,saveButton,buildButton]); footer.spacing = 8
        for child in [header,owner,source,consoleHeader,console,caution,footer] { view.addSubview(child); child.translatesAutoresizingMaskIntoConstraints = false }
        NSLayoutConstraint.activate([
            header.leadingAnchor.constraint(equalTo:view.leadingAnchor,constant:16),header.trailingAnchor.constraint(equalTo:view.trailingAnchor,constant:-16),header.topAnchor.constraint(equalTo:view.topAnchor,constant:12),header.heightAnchor.constraint(equalToConstant:35),
            owner.leadingAnchor.constraint(equalTo:header.leadingAnchor),owner.trailingAnchor.constraint(equalTo:header.trailingAnchor),owner.topAnchor.constraint(equalTo:header.bottomAnchor,constant:6),owner.heightAnchor.constraint(equalToConstant:18),
            source.leadingAnchor.constraint(equalTo:header.leadingAnchor),source.trailingAnchor.constraint(equalTo:header.trailingAnchor),source.topAnchor.constraint(equalTo:owner.bottomAnchor,constant:8),source.heightAnchor.constraint(greaterThanOrEqualToConstant:230),
            consoleHeader.leadingAnchor.constraint(equalTo:header.leadingAnchor),consoleHeader.trailingAnchor.constraint(equalTo:header.trailingAnchor),consoleHeader.topAnchor.constraint(equalTo:source.bottomAnchor,constant:10),consoleHeader.heightAnchor.constraint(equalToConstant:24),
            console.leadingAnchor.constraint(equalTo:header.leadingAnchor),console.trailingAnchor.constraint(equalTo:header.trailingAnchor),console.topAnchor.constraint(equalTo:consoleHeader.bottomAnchor,constant:4),console.heightAnchor.constraint(equalToConstant:145),
            caution.leadingAnchor.constraint(equalTo:header.leadingAnchor),caution.trailingAnchor.constraint(equalTo:header.trailingAnchor),caution.topAnchor.constraint(equalTo:console.bottomAnchor,constant:8),
            footer.leadingAnchor.constraint(equalTo:header.leadingAnchor),footer.trailingAnchor.constraint(equalTo:header.trailingAnchor),footer.topAnchor.constraint(equalTo:caution.bottomAnchor,constant:8),footer.bottomAnchor.constraint(equalTo:view.bottomAnchor,constant:-12),footer.heightAnchor.constraint(equalToConstant:30)
        ])
        highlight()
    }
    override func viewDidAppear() {
        super.viewDidAppear(); view.window?.delegate = self; view.window?.contentMinSize = NSSize(width:940,height:650)
        view.window?.title = "C++ Script Studio — NetVista Game Maker"
    }
    private func configure(_ text:NSTextView,editable:Bool) {
        text.isEditable = editable; text.isRichText = false; text.isAutomaticQuoteSubstitutionEnabled = false
        text.isAutomaticDashSubstitutionEnabled = false; text.isAutomaticSpellingCorrectionEnabled = false
        text.isAutomaticTextReplacementEnabled = false; text.isContinuousSpellCheckingEnabled = false
        text.usesFindBar = true; text.font = .monospacedSystemFont(ofSize:13,weight:.regular)
        text.backgroundColor = NSColor(calibratedWhite:0.065,alpha:1); text.textColor = .labelColor
        text.textContainerInset = NSSize(width:12,height:12)
    }
    private func space() -> NSView { let v = NSView(); v.setContentHuggingPriority(.defaultLow,for:.horizontal); return v }
    private func draft() throws -> GameScript {
        var value = script; value.name = name.stringValue.trimmingCharacters(in:.whitespacesAndNewlines); value.source = code.string
        try value.validate(); return value
    }
    private var dirty: Bool { (try? draft()) != savedScript }
    private func saveDraft() {
        do { let value = try draft(); try onSave(value); script = value; savedScript = value; status.stringValue = "Source saved · Build & Enable is required before it can run." }
        catch { show(error) }
    }
    private func confirmBuild() {
        guard !building else { return }
        let alert = NSAlert(); alert.messageText = "Build and enable this trusted C++ code?"
        alert.informativeText = "C++ is native code. When you press Play, it runs with your Mac user's normal file and network access. The worker process protects the editor from ordinary crashes and timeouts, but is NOT a security sandbox. Only continue for code you wrote or trust. Source edits and opening another project require a new build."
        alert.addButton(withTitle:"Build & Enable"); alert.addButton(withTitle:"Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        beginBuild()
    }
    private func beginBuild() {
        do {
            let value = try draft(); try onSave(value); script = value; savedScript = value
            building = true; setControlsEnabled(false); status.stringValue = "Building C++… The editor stays responsive."
            diagnostics.string = "Compiling with C++17…\nThe source is only enabled if the build succeeds."
            onBuildEnabled(value) { [weak self] result in
                DispatchQueue.main.async {
                    guard let self else { return }; self.building = false; self.setControlsEnabled(true)
                    switch result {
                    case .success: self.diagnostics.string = "Build succeeded. C++ is enabled for the saved source in this editor session.\nClose this window and press Play to run it.\nNodes run first; C++ commands follow asynchronously. Stop ends worker processes."
                        self.status.stringValue = "Build succeeded · Ready for Play"
                    case .failure(let error): self.show(error); self.status.stringValue = "Build failed · Not enabled"
                    }
                }
            }
        } catch { show(error) }
    }
    private func setControlsEnabled(_ value:Bool) { buildButton.isEnabled = value; saveButton.isEnabled = value; name.isEnabled = value; code.isEditable = value; templatePicker.isEnabled = value }
    private func show(_ error:Error) { diagnostics.string = String(error.localizedDescription.prefix(64*1024)); status.stringValue = "Check the output below." }
    private func showGuide() { diagnostics.string = Self.guide }
    private func replaceWithTemplate() {
        guard !building else { return }
        let alert = NSAlert(); alert.messageText = "Replace this source with an example?"; alert.informativeText = "Your current draft will be replaced. The example is not enabled until you explicitly build it."
        alert.addButton(withTitle:"Replace draft"); alert.addButton(withTitle:"Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        code.string = GameScriptTemplate.allCases[templatePicker.indexOfSelectedItem].source; textDidChange(Notification(name:NSText.didChangeNotification))
    }
    func textDidChange(_ notification:Notification) {
        status.stringValue = "Draft changed · Save, then rebuild to use these changes."
        highlightTask?.cancel(); let task = DispatchWorkItem { [weak self] in self?.highlight() }; highlightTask = task
        DispatchQueue.main.asyncAfter(deadline:.now()+0.15,execute:task)
        view.window?.isDocumentEdited = dirty
    }
    func textView(_ textView:NSTextView,shouldChangeTextIn affectedCharRange:NSRange,replacementString:String?) -> Bool {
        guard textView === code, let replacementString else { return true }
        let current = code.string as NSString
        guard NSMaxRange(affectedCharRange) <= current.length,
              current.replacingCharacters(in:affectedCharRange,with:replacementString).utf8.count <= 128*1024 else {
            status.stringValue = "A script can contain up to 128 KB of UTF-8 source."; NSSound.beep(); return false
        }
        return true
    }
    private func highlight() {
        guard let storage = code.textStorage else { return }; let text = code.string as NSString, range = NSRange(location:0,length:text.length)
        storage.beginEditing(); storage.addAttribute(.foregroundColor,value:NSColor.labelColor,range:range)
        let patterns: [(String,NSColor)] = [(#"\b(?:void|const|double|float|int|bool|if|else|for|while|return|static|class|struct|auto|true|false|include|namespace)\b"#,.systemPurple),(#"\b(?:nv|Input|Commands|Key|on_start|on_update|std)\b"#,.systemTeal),(#"\b[0-9]+(?:\.[0-9]+)?\b"#,.systemOrange),(#"\"(?:[^\"\\]|\\.)*\""#,.systemRed),(#"//[^\n]*|/\*[\s\S]*?\*/"#,.secondaryLabelColor)]
        for (pattern,colour) in patterns { if let regex = try? NSRegularExpression(pattern:pattern) { for match in regex.matches(in:code.string,range:range) { storage.addAttribute(.foregroundColor,value:colour,range:match.range) } } }
        storage.endEditing()
    }
    private func exportSource() {
        do {
            let value = try draft(), panel = NSSavePanel(); panel.title = "Export C++ source and SDK to a new folder"; panel.nameFieldStringValue = "NetVista-Cpp-Source"
            guard panel.runModal() == .OK, let url = panel.url else { return }
            try GameScriptSDK.exportSource(value,to:url)
            diagnostics.string = "Exported script.cpp, netvista.hpp, worker.cpp and README.md.\nThis is behaviour source, not a standalone game. Keep the .netvistagame for scenes and assets."
        } catch { show(error) }
    }
    private func importSource() {
        guard !building else { return }
        let panel = NSOpenPanel(); panel.title = "Import C++ source as an inert draft"; panel.allowedFileTypes = ["cpp","cc","cxx","h","hpp"]; panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let info = try url.resourceValues(forKeys:[.fileSizeKey,.isRegularFileKey])
            guard info.isRegularFile == true, (info.fileSize ?? 0) <= 128*1024 else { throw GameProjectError.invalid("Choose a C++ source file under 128 KB.") }
            let data = try Data(contentsOf:url)
            guard data.count <= 128*1024, let text = String(data:data,encoding:.utf8), !text.contains("\0") else { throw GameProjectError.invalid("Use UTF-8 C++ source without null bytes, up to 128 KB.") }
            let alert = NSAlert(); alert.messageText = "Replace this draft with \(url.lastPathComponent)?"; alert.informativeText = "Importing does not compile or run the file. Review its contents before choosing Build & Enable."
            alert.addButton(withTitle:"Import draft"); alert.addButton(withTitle:"Cancel")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
            code.string = text; textDidChange(Notification(name:NSText.didChangeNotification))
        } catch { show(error) }
    }
    private func requestClose() { guard !building, mayClose() else { return }; dismiss() }
    private func mayClose() -> Bool {
        guard !dirty else {
            let alert = NSAlert(); alert.messageText = "Save changes to this C++ source?"; alert.addButton(withTitle:"Save"); alert.addButton(withTitle:"Cancel"); alert.addButton(withTitle:"Discard draft")
            switch alert.runModal() {
            case .alertFirstButtonReturn:
                do { let value = try draft(); try onSave(value); script = value; savedScript = value; return true } catch { show(error); return false }
            case .alertThirdButtonReturn: return true
            default: return false
            }
        }
        return true
    }
    func windowShouldClose(_ sender:NSWindow) -> Bool { guard !building, mayClose() else { return false }; if let parent = sender.sheetParent { parent.endSheet(sender); sender.orderOut(nil); return false }; return true }
    private func dismiss() { guard let window = view.window else { return }; if let parent = window.sheetParent { parent.endSheet(window); window.orderOut(nil) } else { window.close() } }

    static let guide = """
    #include "netvista.hpp"
    void on_start(const nv::Input& in, nv::Commands& out) { /* once per Play */ }
    void on_update(const nv::Input& in, nv::Commands& out) { /* each worker update */ }

    Input: in.dt (seconds), in.time, in.x/y/z, in.rotation, in.size, in.opacity, in.is3D.
    Input keys: in.key(nv::Key::W) — W/A/S/D/Up/Down/Left/Right/Space/E.
    Simple WASD: out.move_with_keys(in, 4.0); handles both dimensions, diagonals and animation.
    Commands: out.move(vx,vy,vz) and out.rotate(degrees) are PER SECOND; do not multiply by dt.
    out.position(x,y,z), out.scale(size), out.opacity(0…1), out.show(), out.hide(), out.destroy().
    out.score(points), out.walk(speed=1), out.sprite_animation(speed=1), out.stop_animation(). Up to 64 commands per update.
    Persistent C++ globals/statics retain state until Stop. Use normal standard-library C++17.

    Movement respects the engine's solid axis-aligned colliders. Position teleports.
    Nodes run first. Worker replies are applied asynchronously; rendering never waits for C++.
    Using both a movement node and movement script adds both moves. Remove one if you want a single controller.
    Only this object's commands and input are exposed by this starter SDK (no cross-object queries).
    Do not write to stdout: it is reserved for the command protocol. stderr output is limited.
    Requires Apple's Command Line Tools / clang++. C++ scripts run only in native macOS preview.
    A separate process is crash isolation, NOT a security sandbox. Never enable untrusted scripts.
    """

    #if GAME_SCRIPT_EDITOR_CHECKS
    func checkDraftUI() throws {
        _ = view
        precondition(code.string.contains("on_update") && diagnostics.string.contains("Input"))
        code.string = GameScriptTemplate.spin.source
        name.stringValue = "Spin fixture"
        let value = try draft(); precondition(value.name == "Spin fixture" && value.source.contains("out.rotate"))
        saveDraft(); precondition(!dirty)
        code.string += "\n// draft only"
        precondition(dirty)
        highlight()
    }
    #endif
}

private final class GameScriptLineNumbers: NSRulerView {
    private weak var textView: NSTextView?
    init(textView:NSTextView,scrollView:NSScrollView) {
        self.textView = textView; super.init(scrollView:scrollView,orientation:.verticalRuler); clientView = textView; ruleThickness = 46
    }
    required init(coder:NSCoder) { fatalError() }
    override func drawHashMarksAndLabels(in rect:NSRect) {
        NSColor(calibratedWhite:0.085,alpha:1).setFill(); bounds.fill()
        guard let textView, let layout = textView.layoutManager, let container = textView.textContainer, layout.numberOfGlyphs > 0 else { return }
        let visible = layout.glyphRange(forBoundingRect:textView.visibleRect,in:container), text = textView.string as NSString
        let character = layout.characterIndexForGlyph(at:min(visible.location,max(0,layout.numberOfGlyphs-1)))
        var line = text.substring(to:min(character,text.length)).reduce(1) { $1 == "\n" ? $0+1 : $0 }, glyph = visible.location
        let attributes: [NSAttributedString.Key:Any] = [.font:NSFont.monospacedDigitSystemFont(ofSize:11,weight:.regular),.foregroundColor:NSColor.secondaryLabelColor]
        while glyph < NSMaxRange(visible), glyph < layout.numberOfGlyphs {
            var range = NSRange(); let fragment = layout.lineFragmentRect(forGlyphAt:glyph,effectiveRange:&range)
            let y = fragment.minY+textView.textContainerOrigin.y-textView.visibleRect.minY
            (String(line) as NSString).draw(in:NSRect(x:3,y:y,width:36,height:20),withAttributes:attributes)
            line += 1; glyph = NSMaxRange(range)
        }
    }
}
