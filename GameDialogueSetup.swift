import Cocoa

/// A real sheet form instead of a nested runModal alert. The recipe stays a
/// draft until the parent accepts its validated, ordinary editable node graph.
final class GameDialogueSetupViewController:NSViewController {
    var onClose:(()->Void)?
    private let owner:GameObject?
    private let players:[GameObject]
    private let commit:(GameRule)throws->Void
    private let trigger = NSPopUpButton()
    private let message = NSTextView()
    private let duration = NSTextField(string:"4")
    private let delay = NSTextField(string:"3")
    private let player = NSPopUpButton()
    private let variable = NSTextField(string:"progress")
    private let threshold = NSTextField(string:"1")
    private let timing = NSStackView(),contact = NSStackView(),progress = NSStackView()
    private let timingCaption = gameLabel("After seconds")
    private let explanation = NSTextField(wrappingLabelWithString:"")
    private let status = NSTextField(wrappingLabelWithString:"")
    private var chosenTrigger:GameDialogueTrigger { GameDialogueTrigger.allCases[max(0,min(GameDialogueTrigger.allCases.count-1,trigger.indexOfSelectedItem))] }

    init(owner:GameObject?,objects:[GameObject],onApply:@escaping(GameRule)throws->Void) {
        self.owner = owner; players = objects.filter { $0.id != owner?.id && $0.kind != .empty }; commit = onApply
        super.init(nibName:nil,bundle:nil); preferredContentSize = NSSize(width:800,height:640)
    }
    required init?(coder:NSCoder) { fatalError() }
    override func loadView() {
        view = NSView(); view.appearance = NSAppearance(named:.darkAqua); view.wantsLayer = true; view.layer?.backgroundColor = NSColor(calibratedWhite:0.11,alpha:1).cgColor
        let title = NSTextField(labelWithString:"Add dialogue"); title.font = .systemFont(ofSize:24,weight:.semibold)
        let subtitle = NSTextField(wrappingLabelWithString:"\(owner?.name ?? "Narrator") will say this line. The trigger becomes an editable node event in your scene."); subtitle.textColor = .secondaryLabelColor
        trigger.addItems(withTitles:GameDialogueTrigger.allCases.map(\.rawValue)); trigger.selectItem(at:GameDialogueTrigger.allCases.firstIndex(of:.afterDelay)!)
        trigger.target = self; trigger.action = #selector(updateTrigger); trigger.setAccessibilityLabel("Dialogue trigger")
        message.isRichText = false; message.allowsUndo = true; message.font = .systemFont(ofSize:15); message.textContainerInset = NSSize(width:12,height:12)
        message.string = "Hello, traveller!"; message.setAccessibilityLabel("Dialogue message"); message.isAutomaticQuoteSubstitutionEnabled = false; message.isAutomaticDashSubstitutionEnabled = false
        message.autoresizingMask = [.width]; message.isHorizontallyResizable = false; message.isVerticallyResizable = true
        message.textContainer?.widthTracksTextView = true; message.textContainer?.containerSize = NSSize(width:600,height:CGFloat.greatestFiniteMagnitude)
        let textScroll = NSScrollView(); textScroll.documentView = message; textScroll.hasVerticalScroller = true; textScroll.borderType = .bezelBorder
        textScroll.heightAnchor.constraint(equalToConstant:140).isActive = true
        for field in [duration,delay,threshold] { field.font = .monospacedDigitSystemFont(ofSize:13,weight:.regular); field.alignment = .right; field.widthAnchor.constraint(equalToConstant:100).isActive = true }
        duration.setAccessibilityLabel("Dialogue duration in seconds"); delay.setAccessibilityLabel("Dialogue trigger seconds"); variable.setAccessibilityLabel("Dialogue progress variable"); threshold.setAccessibilityLabel("Dialogue progress threshold")
        variable.widthAnchor.constraint(equalToConstant:200).isActive = true
        timing.orientation = .vertical; timing.alignment = .leading; timing.spacing = 8
        timing.addArrangedSubview(gameRow([timingCaption,delay]))
        contact.orientation = .vertical; contact.alignment = .leading; contact.spacing = 8
        player.addItems(withTitles:["Choose a player…"]+players.map(\.name)); player.setAccessibilityLabel("Dialogue entering player")
        contact.addArrangedSubview(gameRow([gameLabel("Player"),player]))
        let contactHelp = NSTextField(wrappingLabelWithString:players.isEmpty ? "Add a sprite or character to your scene first, then choose it here. The speaker/area itself is excluded." : "Runs when this player enters the speaker's area. Leave the area and enter again to repeat the line.")
        contact.addArrangedSubview(contactHelp)
        progress.orientation = .vertical; progress.alignment = .leading; progress.spacing = 8
        progress.addArrangedSubview(gameRow([gameLabel("Variable"),variable,gameLabel("reaches"),threshold]))
        explanation.textColor = .secondaryLabelColor; explanation.font = .systemFont(ofSize:12)
        let form = NSStackView(views:[gameLabel("WHEN TO SPEAK",strong:true),trigger,timing,contact,progress,explanation,gameLabel("MESSAGE · up to 1,000 characters",strong:true),textScroll,gameRow([gameLabel("Show for seconds"),duration])])
        form.orientation = .vertical; form.alignment = .leading; form.spacing = 12
        textScroll.widthAnchor.constraint(equalTo:form.widthAnchor).isActive = true
        explanation.widthAnchor.constraint(equalTo:form.widthAnchor).isActive = true
        contactHelp.widthAnchor.constraint(lessThanOrEqualTo:form.widthAnchor).isActive = true
        let cancel = GameButton("Cancel") { [weak self] in self?.close() }; cancel.keyEquivalent = "\u{1b}"
        let apply = GameButton("Add dialogue") { [weak self] in self?.apply() }; apply.keyEquivalent = "\r"
        let spacer = NSView(); spacer.setContentHuggingPriority(.defaultLow,for:.horizontal)
        let footer = gameRow([spacer,cancel,apply]); status.textColor = .systemOrange; status.font = .systemFont(ofSize:12)
        for child in [title,subtitle,form,status,footer] { view.addSubview(child); child.translatesAutoresizingMaskIntoConstraints = false }
        NSLayoutConstraint.activate([
            title.leadingAnchor.constraint(equalTo:view.leadingAnchor,constant:24),title.topAnchor.constraint(equalTo:view.topAnchor,constant:22),
            subtitle.leadingAnchor.constraint(equalTo:title.leadingAnchor),subtitle.trailingAnchor.constraint(equalTo:view.trailingAnchor,constant:-24),subtitle.topAnchor.constraint(equalTo:title.bottomAnchor,constant:8),
            form.leadingAnchor.constraint(equalTo:title.leadingAnchor),form.trailingAnchor.constraint(equalTo:view.trailingAnchor,constant:-24),form.topAnchor.constraint(equalTo:subtitle.bottomAnchor,constant:22),form.bottomAnchor.constraint(lessThanOrEqualTo:status.topAnchor,constant:-12),
            status.leadingAnchor.constraint(equalTo:title.leadingAnchor),status.trailingAnchor.constraint(equalTo:subtitle.trailingAnchor),status.bottomAnchor.constraint(equalTo:footer.topAnchor,constant:-10),status.heightAnchor.constraint(greaterThanOrEqualToConstant:30),
            footer.leadingAnchor.constraint(equalTo:title.leadingAnchor),footer.trailingAnchor.constraint(equalTo:subtitle.trailingAnchor),footer.bottomAnchor.constraint(equalTo:view.bottomAnchor,constant:-18),footer.heightAnchor.constraint(equalToConstant:32)
        ])
        updateTrigger()
    }
    override func viewDidAppear() { super.viewDidAppear(); view.window?.contentMinSize = NSSize(width:760,height:620); view.window?.makeFirstResponder(message) }
    @objc private func updateTrigger() {
        let chosen = chosenTrigger; timing.isHidden = ![.afterDelay,.repeating].contains(chosen); contact.isHidden = chosen != .contact; progress.isHidden = chosen != .progress
        timingCaption.stringValue = chosen == .repeating ? "Every seconds" : "After seconds"
        switch chosen {
        case .start: explanation.stringValue = "The line appears once when this level begins."
        case .afterDelay: explanation.stringValue = "The line appears once after this amount of level time."
        case .repeating: explanation.stringValue = "Repeats throughout the level. Choose an interval longer than its duration if lines should not overlap."
        case .contact: explanation.stringValue = "Position and resize the speaker/area in the scene to define the trigger region. No solid collider is needed."
        case .progress: explanation.stringValue = "Speaks once when this game variable reaches the threshold. Set or add to the same named variable with nodes to advance progress."
        }
        status.stringValue = ""; view.needsLayout = true
    }
    private func apply() {
        view.window?.makeFirstResponder(nil)
        do {
            let index = player.indexOfSelectedItem-1
            let chosen = chosenTrigger
            let rule = try GameDialogueRecipe.rule(text:message.string,duration:Double(duration.stringValue) ?? .nan,trigger:chosen,delay:[.afterDelay,.repeating].contains(chosen) ? Double(delay.stringValue) ?? .nan : 3,otherID:players.indices.contains(index) ? players[index].id : nil,variable:chosen == .progress ? variable.stringValue : "progress",threshold:chosen == .progress ? Double(threshold.stringValue) ?? .nan : 1)
            try commit(rule); close()
        } catch { status.stringValue = error.localizedDescription }
    }
    private func close() { if let onClose { onClose() } else if let window = view.window { if let parent = window.sheetParent { parent.endSheet(window) }; window.close() } }
    #if GAME_DIALOGUE_SETUP_CHECKS
    func checkTrigger(_ value:GameDialogueTrigger) {
        trigger.selectItem(at:GameDialogueTrigger.allCases.firstIndex(of:value)!); updateTrigger()
        precondition(timing.isHidden == ![.afterDelay,.repeating].contains(value))
        precondition(contact.isHidden == (value != .contact) && progress.isHidden == (value != .progress))
        if value == .contact { player.selectItem(at:1) }
        message.string = "<b>Literal dialogue</b>\nSecond line"; duration.stringValue = "2.5"; delay.stringValue = "1.5"; variable.stringValue = "quests"; threshold.stringValue = "3"
    }
    func checkApply() { apply() }
    func checkCancel() { close() }
    func checkInvalid() { message.string = " \n "; apply(); precondition(!status.stringValue.isEmpty) }
    func checkInvalidContact() { trigger.selectItem(at:GameDialogueTrigger.allCases.firstIndex(of:.contact)!); updateTrigger(); player.selectItem(at:0); message.string = "Valid message"; apply(); precondition(!status.stringValue.isEmpty) }
    func checkHiddenInputs() { trigger.selectItem(at:GameDialogueTrigger.allCases.firstIndex(of:.start)!); updateTrigger(); delay.stringValue = "invalid"; threshold.stringValue = "invalid"; variable.stringValue = ""; apply() }
    var checkStatus:String { status.stringValue }
    #endif
}
