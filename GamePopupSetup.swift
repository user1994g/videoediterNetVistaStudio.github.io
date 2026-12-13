import Cocoa

/// An isolated draft. Apply generates normal Show/Hide nodes in one parent undo
/// step; Cancel does not change the popup, its visibility or its custom rules.
final class GamePopupSetupViewController: NSViewController {
    var onClose: (() -> Void)?
    private let object: GameObject
    private let commit: (GameObject) throws -> Void
    private let openKey = NSPopUpButton(), closeKey = NSPopUpButton()
    private let startsVisible = NSButton(checkboxWithTitle:"Visible when the level starts",target:nil,action:nil)
    private let preview = NSTextField(wrappingLabelWithString:"")
    private let behaviour = NSTextField(wrappingLabelWithString:"")
    private let status = NSTextField(wrappingLabelWithString:"")

    init(object: GameObject, onApply: @escaping (GameObject) throws -> Void) {
        self.object = object; commit = onApply
        super.init(nibName:nil,bundle:nil); preferredContentSize = NSSize(width:800,height:600)
    }
    required init?(coder:NSCoder) { fatalError() }
    override func loadView() {
        view = NSView(); view.appearance = NSAppearance(named:.darkAqua); view.wantsLayer = true
        view.layer?.backgroundColor = NSColor(calibratedWhite:0.11,alpha:1).cgColor
        let title = NSTextField(labelWithString:"Popup controls"); title.font = .systemFont(ofSize:24,weight:.semibold)
        let subtitle = NSTextField(wrappingLabelWithString:"Choose how “\(object.name)” opens and closes. No hand-wiring needed."); subtitle.textColor = .secondaryLabelColor
        let current = GamePopupControls.settings(for:object) ?? GamePopupControlSettings(openKey:"e",closeKey:"space",startsVisible:object.visible)
        for picker in [openKey,closeKey] {
            picker.addItems(withTitles:GamePopupControls.keys.map(GamePopupControls.keyTitle)); picker.target = self; picker.action = #selector(updatePreview)
            picker.widthAnchor.constraint(equalToConstant:180).isActive = true
        }
        openKey.selectItem(at:GamePopupControls.keys.firstIndex(of:current.openKey) ?? 0)
        closeKey.selectItem(at:GamePopupControls.keys.firstIndex(of:current.closeKey) ?? 1)
        openKey.setAccessibilityLabel("Open popup key"); closeKey.setAccessibilityLabel("Close popup key")
        startsVisible.state = current.startsVisible ? .on : .off; startsVisible.target = self; startsVisible.action = #selector(updatePreview)
        preview.stringValue = String((object.screen?.text ?? "Choose a screen text or popup first.").prefix(240))
        preview.font = .systemFont(ofSize:18,weight:.medium); preview.maximumNumberOfLines = 5
        let card = NSView(); card.wantsLayer = true; card.layer?.backgroundColor = NSColor(calibratedRed:0.08,green:0.1,blue:0.14,alpha:1).cgColor; card.layer?.cornerRadius = 10
        card.addSubview(preview); preview.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([preview.leadingAnchor.constraint(equalTo:card.leadingAnchor,constant:20),preview.trailingAnchor.constraint(equalTo:card.trailingAnchor,constant:-20),preview.topAnchor.constraint(equalTo:card.topAnchor,constant:18),preview.bottomAnchor.constraint(lessThanOrEqualTo:card.bottomAnchor,constant:-18),card.heightAnchor.constraint(equalToConstant:140)])
        let movement = NSTextField(wrappingLabelWithString:"WASD / arrows keep working. If you choose a movement key here, it will both move the player and operate the popup. E and Space are useful defaults.")
        movement.font = .systemFont(ofSize:12); movement.textColor = .secondaryLabelColor
        let help = NSTextField(wrappingLabelWithString:"Apply creates three ordinary editable node events: level start, open key and close key. Existing unrelated gameplay stays untouched. To make an interactive pause menu, further game logic is still needed.")
        help.font = .systemFont(ofSize:12); help.textColor = .secondaryLabelColor
        behaviour.font = .systemFont(ofSize:13,weight:.medium)
        let form = NSStackView(views:[gameLabel("KEYBOARD CONTROLS",strong:true),gameRow([gameLabel("Open"),openKey,gameLabel("Close"),closeKey]),startsVisible,behaviour,card,movement,help])
        form.orientation = .vertical; form.alignment = .leading; form.spacing = 16
        for child in [behaviour,card,movement,help] { child.widthAnchor.constraint(equalTo:form.widthAnchor).isActive = true }
        status.textColor = .systemOrange; status.font = .systemFont(ofSize:12)
        let cancel = GameButton("Cancel") { [weak self] in self?.close() }; cancel.keyEquivalent = "\u{1b}"
        let apply = GameButton("Apply popup controls") { [weak self] in self?.apply() }; apply.keyEquivalent = "\r"
        let spacer = NSView(); spacer.setContentHuggingPriority(.defaultLow,for:.horizontal)
        let footer = gameRow([spacer,cancel,apply])
        for child in [title,subtitle,form,status,footer] { view.addSubview(child); child.translatesAutoresizingMaskIntoConstraints = false }
        NSLayoutConstraint.activate([
            title.leadingAnchor.constraint(equalTo:view.leadingAnchor,constant:24),title.topAnchor.constraint(equalTo:view.topAnchor,constant:22),
            subtitle.leadingAnchor.constraint(equalTo:title.leadingAnchor),subtitle.trailingAnchor.constraint(equalTo:view.trailingAnchor,constant:-24),subtitle.topAnchor.constraint(equalTo:title.bottomAnchor,constant:8),
            form.leadingAnchor.constraint(equalTo:title.leadingAnchor),form.trailingAnchor.constraint(equalTo:subtitle.trailingAnchor),form.topAnchor.constraint(equalTo:subtitle.bottomAnchor,constant:22),form.bottomAnchor.constraint(lessThanOrEqualTo:status.topAnchor,constant:-12),
            status.leadingAnchor.constraint(equalTo:title.leadingAnchor),status.trailingAnchor.constraint(equalTo:subtitle.trailingAnchor),status.bottomAnchor.constraint(equalTo:footer.topAnchor,constant:-10),status.heightAnchor.constraint(greaterThanOrEqualToConstant:30),
            footer.leadingAnchor.constraint(equalTo:title.leadingAnchor),footer.trailingAnchor.constraint(equalTo:subtitle.trailingAnchor),footer.bottomAnchor.constraint(equalTo:view.bottomAnchor,constant:-18),footer.heightAnchor.constraint(equalToConstant:32)
        ])
        updatePreview()
    }
    override func viewDidAppear() { super.viewDidAppear(); view.window?.contentMinSize = NSSize(width:760,height:600) }
    @objc private func updatePreview() {
        let a = GamePopupControls.keyTitle(GamePopupControls.keys[max(0,openKey.indexOfSelectedItem)])
        let b = GamePopupControls.keyTitle(GamePopupControls.keys[max(0,closeKey.indexOfSelectedItem)])
        behaviour.stringValue = "\(a) → Show     ·     \(b) → Hide     ·     Starts \(startsVisible.state == .on ? "visible" : "hidden")"
        status.stringValue = ""
    }
    private func apply() {
        view.window?.makeFirstResponder(nil)
        do {
            var candidate = object
            try GamePopupControls.configure(&candidate,openKey:GamePopupControls.keys[max(0,openKey.indexOfSelectedItem)],closeKey:GamePopupControls.keys[max(0,closeKey.indexOfSelectedItem)],startsVisible:startsVisible.state == .on)
            try commit(candidate); close()
        } catch { status.stringValue = error.localizedDescription }
    }
    private func close() { if let onClose { onClose() } else if let window = view.window { if let parent = window.sheetParent { parent.endSheet(window) }; window.close() } }
    #if GAME_POPUP_SETUP_CHECKS
    func checkConfigure(open:String,close:String,visible:Bool) { openKey.selectItem(at:GamePopupControls.keys.firstIndex(of:open)!); closeKey.selectItem(at:GamePopupControls.keys.firstIndex(of:close)!); startsVisible.state = visible ? .on : .off; updatePreview() }
    func checkApply() { apply() }
    func checkCancel() { close() }
    var checkStatus:String { status.stringValue }
    #endif
}
