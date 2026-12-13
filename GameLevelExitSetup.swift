import Cocoa

/// Keeps the project untouched until the editor accepts a validated exit graph.
final class GameLevelExitSetupViewController: NSViewController {
    var onClose: (() -> Void)?
    private let project: GameProject
    private let object: GameObject?
    private let levels: [GameLevel]
    private let commit: (GameProject, UUID) throws -> Void
    private var players: [GameObject] = []
    private let marker = NSPopUpButton(), player = NSPopUpButton(), destination = NSPopUpButton()
    private let gate = NSButton(checkboxWithTitle: "Require a minimum score", target: nil, action: nil)
    private let score = NSTextField(string: "3")
    private let route = NSTextField(wrappingLabelWithString: "")
    private let status = NSTextField(wrappingLabelWithString: "")
    private var applyButton: GameButton!
    private var selectedMarker: GameObject? { marker.indexOfSelectedItem == 1 ? object : nil }

    init(project: GameProject, object: GameObject?, onApply: @escaping (GameProject, UUID) throws -> Void) {
        self.project = project
        self.object = object.flatMap { selected in project.objects.first(where: { $0.id == selected.id && GameLevelExit.canUseMarker($0) }) }
        let all = GameLevelEditing.canonicalLevels(project)
        let current = project.activeSceneID ?? all.first?.id
        self.levels = all.filter { $0.id != current }
        self.commit = onApply
        super.init(nibName: nil, bundle: nil)
        preferredContentSize = NSSize(width: 800, height: 570)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func loadView() {
        view = NSView(); view.appearance = NSAppearance(named: .darkAqua); view.wantsLayer = true
        view.layer?.backgroundColor = NSColor(calibratedWhite: 0.11, alpha: 1).cgColor
        let title = NSTextField(labelWithString: "Connect levels")
        title.font = .systemFont(ofSize: 24, weight: .semibold)
        let intro = NSTextField(wrappingLabelWithString: "Walk into a marker to load another level. Setup creates ordinary editable nodes.")
        intro.textColor = .secondaryLabelColor
        marker.addItem(withTitle: "Create a turquoise exit marker")
        if let object { marker.addItem(withTitle: "Use \(object.name.prefix(80))") }
        // A player is usually selected immediately after adding movement; keep
        // that object the visitor, not the exit, unless the user chooses it.
        if let object, GameLevelExit.settings(for: object) != nil { marker.selectItem(at: 1) }
        marker.target = self; marker.action = #selector(changeMarker)
        marker.setAccessibilityLabel("Exit marker")
        player.setAccessibilityLabel("Player who enters the exit")
        destination.setAccessibilityLabel("Destination level")
        score.setAccessibilityLabel("Minimum score")
        let preferred = selectedMarker.flatMap(GameLevelExit.settings)
        fillPlayers(preferred: preferred?.playerID)
        destination.addItems(withTitles: levels.isEmpty ? ["Add another level in Scenes…"] : options(levels.map(\.name)))
        if let id = preferred?.destinationID, let i = levels.firstIndex(where: { $0.id == id }) { destination.selectItem(at: i) }
        destination.isEnabled = !levels.isEmpty
        gate.state = preferred?.minimumScore == nil ? .off : .on
        if let value = preferred?.minimumScore { score.stringValue = String(value) }
        score.font = .monospacedDigitSystemFont(ofSize: 13, weight: .regular); score.alignment = .right
        score.widthAnchor.constraint(equalToConstant: 112).isActive = true
        for control in [player, destination, gate] { control.target = self; control.action = #selector(updateRoute) }
        route.font = .systemFont(ofSize: 13, weight: .semibold); route.textColor = .systemTeal
        let help = NSTextField(wrappingLabelWithString: "Place a player in the destination level, away from its exits. Score and variables carry over, but each level has its own objects and spawn positions.")
        help.textColor = .secondaryLabelColor; help.font = .systemFont(ofSize: 12)
        let form = NSStackView(views: [gameLabel("EXIT MARKER", strong: true), marker, gameLabel("PLAYER & DESTINATION", strong: true), gameRow([player, gameLabel("→"), destination]), gameRow([gate, score]), route, help])
        form.orientation = .vertical; form.alignment = .leading; form.spacing = 14
        // Equal-width menus adapt when game names are long, without changing
        // their selected IDs. Their numeric prefixes also disambiguate names.
        player.widthAnchor.constraint(equalTo: destination.widthAnchor).isActive = true
        player.widthAnchor.constraint(greaterThanOrEqualToConstant: 160).isActive = true
        destination.widthAnchor.constraint(lessThanOrEqualToConstant: 310).isActive = true
        marker.widthAnchor.constraint(lessThanOrEqualTo: form.widthAnchor).isActive = true
        for label in [route, help] { label.widthAnchor.constraint(equalTo: form.widthAnchor).isActive = true }
        status.textColor = .systemOrange; status.font = .systemFont(ofSize: 12)
        let cancel = GameButton("Cancel") { [weak self] in self?.close() }; cancel.keyEquivalent = "\u{1b}"
        applyButton = GameButton("Apply level exit") { [weak self] in self?.apply() }; applyButton.keyEquivalent = "\r"
        let spacer = NSView(); spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let footer = gameRow([spacer, cancel, applyButton])
        for child in [title, intro, form, status, footer] { view.addSubview(child); child.translatesAutoresizingMaskIntoConstraints = false }
        NSLayoutConstraint.activate([
            title.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 24), title.topAnchor.constraint(equalTo: view.topAnchor, constant: 22),
            intro.leadingAnchor.constraint(equalTo: title.leadingAnchor), intro.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -24), intro.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 8),
            form.leadingAnchor.constraint(equalTo: title.leadingAnchor), form.trailingAnchor.constraint(equalTo: intro.trailingAnchor), form.topAnchor.constraint(equalTo: intro.bottomAnchor, constant: 22), form.bottomAnchor.constraint(lessThanOrEqualTo: status.topAnchor, constant: -12),
            status.leadingAnchor.constraint(equalTo: title.leadingAnchor), status.trailingAnchor.constraint(equalTo: intro.trailingAnchor), status.bottomAnchor.constraint(equalTo: footer.topAnchor, constant: -10), status.heightAnchor.constraint(greaterThanOrEqualToConstant: 28),
            footer.leadingAnchor.constraint(equalTo: title.leadingAnchor), footer.trailingAnchor.constraint(equalTo: intro.trailingAnchor), footer.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -18), footer.heightAnchor.constraint(equalToConstant: 32)
        ])
        updateRoute()
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        view.window?.contentMinSize = NSSize(width: 740, height: 540)
    }

    private func options(_ names: [String]) -> [String] {
        names.enumerated().map { "\($0.offset + 1). \($0.element.prefix(48))" }
    }

    private func fillPlayers(preferred: UUID?) {
        players = project.objects.filter { $0.id != selectedMarker?.id && $0.kind != .empty && $0.visible }
        player.removeAllItems()
        player.addItems(withTitles: players.isEmpty ? ["Add a player to this level"] : options(players.map(\.name)))
        let index = players.firstIndex(where: { $0.id == preferred }) ?? players.firstIndex(where: { GamePlayerSetup.settings(for: $0) != nil }) ?? 0
        player.selectItem(at: index)
        player.isEnabled = !players.isEmpty
    }

    @objc private func changeMarker() {
        let currentPlayer = players.indices.contains(player.indexOfSelectedItem) ? players[player.indexOfSelectedItem].id : nil
        let preset = selectedMarker.flatMap(GameLevelExit.settings)
        fillPlayers(preferred: preset?.playerID ?? currentPlayer)
        if let preset, let index = levels.firstIndex(where: { $0.id == preset.destinationID }) { destination.selectItem(at: index) }
        if let preset { gate.state = preset.minimumScore == nil ? .off : .on; score.stringValue = preset.minimumScore.map { String($0) } ?? "3" }
        updateRoute()
    }

    @objc private func updateRoute() {
        score.isEnabled = gate.state == .on
        applyButton.isEnabled = !players.isEmpty && !levels.isEmpty
        if players.isEmpty || levels.isEmpty {
            route.stringValue = ""
            status.stringValue = [players.isEmpty ? "Add a visible player to this level." : nil,
                                  levels.isEmpty ? "Use Scenes… to add another level." : nil].compactMap { $0 }.joined(separator: " ")
        } else {
            let from = selectedMarker == nil ? "New marker" : "Selected object"
            route.stringValue = gate.state == .on ? "\(from) · Touch + score check → Load level" : "\(from) · Touch → Load level"
            status.stringValue = ""
        }
    }

    private func apply() {
        view.window?.makeFirstResponder(nil)
        guard players.indices.contains(player.indexOfSelectedItem), levels.indices.contains(destination.indexOfSelectedItem) else { updateRoute(); return }
        do {
            var candidate = project
            let id = try GameLevelExit.configure(&candidate, objectID: selectedMarker?.id, playerID: players[player.indexOfSelectedItem].id,
                                                 destinationID: levels[destination.indexOfSelectedItem].id,
                                                 minimumScore: gate.state == .on ? Double(score.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)) ?? .nan : nil)
            try commit(candidate, id)
            close()
        } catch { status.stringValue = error.localizedDescription }
    }

    private func close() {
        if let onClose { onClose() }
        else if let window = view.window { if let parent = window.sheetParent { parent.endSheet(window) }; window.close() }
    }

    #if GAME_LEVEL_EXIT_CHECKS
    func checkApply(minimum: String? = nil) {
        gate.state = minimum == nil ? .off : .on
        if let minimum { score.stringValue = minimum }
        updateRoute(); apply()
    }
    func checkCancel() { close() }
    var checkStatus: String { status.stringValue }
    #endif
}
