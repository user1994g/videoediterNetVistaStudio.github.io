import AppKit
import ImageIO

/// Reusable cells keep large Steam libraries cheap to scroll. Decode only
/// bounded thumbnails for visible rows, never full-size art on the UI thread.
private final class GameRunnerRow: NSTableCellView {
    let cover = NSImageView()
    let name = NSTextField(labelWithString: "")
    let detail = NSTextField(labelWithString: "")
    let action = NSButton()
    private var representedKey: NSString?
    private static let thumbnails: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 120
        return cache
    }()
    private static let loader = DispatchQueue(label: "studio.runner.covers", qos: .userInitiated)

    override init(frame: NSRect) {
        super.init(frame: frame)
        name.font = .systemFont(ofSize: 14, weight: .semibold)
        detail.font = .systemFont(ofSize: 11)
        detail.textColor = .secondaryLabelColor
        for label in [name, detail] {
            label.lineBreakMode = .byTruncatingTail
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        }
        action.bezelStyle = .rounded
        cover.wantsLayer = true
        cover.layer?.cornerRadius = 5
        cover.layer?.masksToBounds = true
        cover.layer?.backgroundColor = NSColor(white: 0.22, alpha: 1).cgColor
        cover.imageScaling = .scaleProportionallyUpOrDown
        cover.contentTintColor = .secondaryLabelColor
        for item in [cover, name, detail, action] {
            item.translatesAutoresizingMaskIntoConstraints = false
            addSubview(item)
        }
        NSLayoutConstraint.activate([
            cover.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 11),
            cover.centerYAnchor.constraint(equalTo: centerYAnchor),
            cover.widthAnchor.constraint(equalToConstant: 108),
            cover.heightAnchor.constraint(equalToConstant: 50),
            name.leadingAnchor.constraint(equalTo: cover.trailingAnchor, constant: 15),
            name.bottomAnchor.constraint(equalTo: centerYAnchor, constant: -2),
            name.trailingAnchor.constraint(equalTo: action.leadingAnchor, constant: -14),
            detail.leadingAnchor.constraint(equalTo: name.leadingAnchor),
            detail.trailingAnchor.constraint(equalTo: name.trailingAnchor),
            detail.topAnchor.constraint(equalTo: centerYAnchor, constant: 3),
            action.centerYAnchor.constraint(equalTo: centerYAnchor),
            action.widthAnchor.constraint(equalToConstant: 104),
            action.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14)
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func show(_ entry: GameRunnerEntry, root: URL?) {
        name.stringValue = entry.game.name
        name.toolTip = entry.game.name
        let source = entry.installed ? "Installed here" : "Not installed here"
        detail.stringValue = "\(source)   ·   App ID \(entry.game.appID)"
        action.title = root == nil ? "Set up Steam" : (entry.installed ? "Play" : "Install…")
        action.bezelColor = entry.installed ? .systemGreen : nil
        action.setAccessibilityLabel("\(action.title) \(entry.game.name)")
        let id = entry.game.appID
        representedKey = nil
        cover.image = NSImage(systemSymbolName: "gamecontroller", accessibilityDescription: nil)
        guard let root else { return }
        let key = "\(root.path)/\(id)" as NSString
        representedKey = key
        if let image = Self.thumbnails.object(forKey: key) {
            cover.image = image
            return
        }
        Self.loader.async { [weak self] in
            guard let url = GameRunnerCatalog.artwork(at: root, appID: id),
                  let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let thumb = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: 256,
                    kCGImageSourceShouldCacheImmediately: true
                  ] as CFDictionary) else { return }
            DispatchQueue.main.async {
                let image = NSImage(cgImage: thumb, size: .zero)
                Self.thumbnails.setObject(image, forKey: key)
                if self?.representedKey == key { self?.cover.image = image }
            }
        }
    }
}

final class GameRunnerLibraryView: NSView, NSTableViewDataSource, NSTableViewDelegate {
    var onRequest: ((GameRunnerTarget, String) -> Void)?
    var onSync: (() -> Void)?
    private let table = NSTableView()
    private let scope = NSSegmentedControl(labels: ["My games", "Installed"], trackingMode: .selectOne, target: nil, action: nil)
    private let search = NSSearchField()
    private let count = NSTextField(labelWithString: "")
    private let empty = NSTextField(wrappingLabelWithString: "")
    private let message = NSStackView()
    private let sync = NSButton()
    private let manualPlay = NSButton()
    private let manualInstall = NSButton()
    private let spinner = NSProgressIndicator()
    private let scanner = DispatchQueue(label: "studio.runner.steam", qos: .userInitiated)
    private var generation = UUID()
    private var client: GameRunnerSteamClient?
    private var local: [GameRunnerEntry] = []
    private var synced: [GameRunnerEntry]?
    private var installedIDs = Set<UInt32>()
    private var filtered: [GameRunnerEntry] = []
    private var loading = false
    private var requestedID: UInt32? { GameRunnerRuntime.steamAppID(from: search.stringValue) }

    override init(frame: NSRect) {
        super.init(frame: frame)
        scope.selectedSegment = 1
        scope.target = self
        scope.action = #selector(filter)
        scope.setAccessibilityLabel("Filter games")
        scope.setToolTip("Games from your last Steam sync", forSegment: 0)
        scope.setToolTip("Games installed here, including those installed by other Steam users", forSegment: 1)
        search.placeholderString = "Search games, paste a Steam link or ID"
        search.setAccessibilityLabel("Search games, Steam store link or App ID")
        search.target = self
        search.action = #selector(filter)
        search.sendsSearchStringImmediately = true
        search.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        count.font = .systemFont(ofSize: 12, weight: .medium)
        count.textColor = .secondaryLabelColor
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        manualPlay.title = "Play ID"
        manualPlay.action = #selector(playID)
        manualInstall.title = "Install ID…"
        manualInstall.action = #selector(installID)
        for button in [manualPlay, manualInstall] {
            button.bezelStyle = .rounded
            button.target = self
            button.isHidden = true
        }
        let tools = NSStackView(views: [scope, count, spinner, NSView(), search, manualInstall, manualPlay])
        tools.spacing = 8
        tools.detachesHiddenViews = true
        let width = search.widthAnchor.constraint(equalToConstant: 310)
        width.priority = .defaultHigh
        width.isActive = true
        let column = NSTableColumn(identifier: .init("game"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.setAccessibilityLabel("Steam games")
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.style = .plain
        table.headerView = nil
        table.rowHeight = 68
        table.intercellSpacing = NSSize(width: 0, height: 1)
        table.allowsColumnReordering = false
        table.allowsColumnResizing = false
        table.delegate = self
        table.dataSource = self
        table.target = self
        table.doubleAction = #selector(doubleClick)
        table.usesAlternatingRowBackgroundColors = true
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.documentView = table
        scroll.wantsLayer = true
        scroll.layer?.masksToBounds = true
        scroll.layer?.cornerRadius = 8
        empty.alignment = .center
        empty.font = .systemFont(ofSize: 14, weight: .medium)
        empty.textColor = .secondaryLabelColor
        sync.title = "Sync my games"
        sync.target = self
        sync.action = #selector(syncGames)
        sync.bezelStyle = .rounded
        sync.isHidden = true
        message.orientation = .vertical
        message.alignment = .centerX
        message.spacing = 12
        message.addArrangedSubview(empty)
        message.addArrangedSubview(sync)
        for item in [tools, scroll, message] {
            item.translatesAutoresizingMaskIntoConstraints = false
            addSubview(item)
        }
        NSLayoutConstraint.activate([
            tools.leadingAnchor.constraint(equalTo: leadingAnchor),
            tools.trailingAnchor.constraint(equalTo: trailingAnchor),
            tools.topAnchor.constraint(equalTo: topAnchor),
            search.widthAnchor.constraint(greaterThanOrEqualToConstant: 165),
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            scroll.topAnchor.constraint(equalTo: tools.bottomAnchor, constant: 12),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor),
            empty.widthAnchor.constraint(equalTo: scroll.widthAnchor, multiplier: 0.86),
            message.centerXAnchor.constraint(equalTo: scroll.centerXAnchor),
            message.centerYAnchor.constraint(equalTo: scroll.centerYAnchor)
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// A missing snapshot is different from a successful sync of an empty library.
    /// Never infer ownership from installation manifests or store-page caches.
    func reload(_ client: GameRunnerSteamClient?, games: [GameRunnerSteamGame]? = nil, showGames: Bool = false) {
        let token = UUID()
        generation = token
        let changed = client?.identifier != self.client?.identifier
        let hasSource = client != nil || games != nil
        if changed || showGames || client == nil || (games == nil && synced != nil) {
            search.stringValue = ""
            scope.selectedSegment = games == nil ? 1 : 0
        }
        // Clear the previous account immediately, including during an in-flight scan.
        local = []
        synced = nil
        installedIDs = []
        self.client = client
        loading = hasSource
        search.isEnabled = hasSource
        scope.isEnabled = client != nil
        filter()
        guard hasSource else { spinner.stopAnimation(nil); return }
        spinner.startAnimation(nil)
        scanner.async { [weak self] in
            let local = (client?.installedGames() ?? []).map { GameRunnerEntry(game: $0, installed: true) }
            let ids = Set(local.map { $0.game.appID })
            var seen = Set<UInt32>()
            let synced = games?.compactMap { game -> GameRunnerEntry? in
                guard game.appID > 0, seen.insert(game.appID).inserted else { return nil }
                return GameRunnerEntry(game: game, installed: ids.contains(game.appID))
            }
            DispatchQueue.main.async {
                guard let self, self.generation == token else { return }
                self.local = local
                self.installedIDs = ids
                self.synced = synced
                self.loading = false
                self.spinner.stopAnimation(nil)
                self.filter()
            }
        }
    }

    @objc private func filter() {
        let query = search.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let id = requestedID
        let term = id.map(String.init) ?? query
        let games = scope.selectedSegment == 0
        let entries = games ? (synced ?? []) : local
        filtered = entries.filter { $0.matches(term, installedOnly: false) }
        count.stringValue = filtered.count == 1 ? "1 game" : "\(filtered.count) games"
        manualPlay.isHidden = client == nil || id == nil
        manualInstall.isHidden = manualPlay.isHidden || loading || id.map(installedIDs.contains) == true
        table.reloadData()
        message.isHidden = !filtered.isEmpty
        sync.isHidden = !search.isEnabled || loading || !filtered.isEmpty || !query.isEmpty || onSync == nil
            || (!games && synced != nil)
        if !search.isEnabled {
            empty.stringValue = "Add or locate Steam to see your games."
        } else if loading {
            empty.stringValue = "Looking for games…"
        } else if !query.isEmpty && client == nil {
            empty.stringValue = "No matches in My games. Try another title or App ID."
        } else if !query.isEmpty {
            empty.stringValue = id == nil ? "No matches. Try a Steam store link or numeric App ID."
                : "Not listed here. Use the buttons above to send this ID to Steam."
        } else if !games {
            empty.stringValue = "No games installed here.\n" + (synced == nil
                ? "Sync your Steam library to choose a game to install."
                : "Open My games or the Steam Library to install a game.")
        } else if synced == nil {
            empty.stringValue = "Sync your Steam library to see your games.\nInstalled shows local games from any Steam account."
        } else {
            empty.stringValue = "No games were returned by the last sync.\nCheck the account in Steam and try again."
        }
    }

    @objc private func syncGames() { onSync?() }

    func focusSearch() {
        if search.isEnabled { window?.makeFirstResponder(search) }
    }

    func numberOfRows(in tableView: NSTableView) -> Int { filtered.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard filtered.indices.contains(row) else { return nil }
        let key = NSUserInterfaceItemIdentifier("steamGame")
        let cell = table.makeView(withIdentifier: key, owner: self) as? GameRunnerRow ?? GameRunnerRow(frame: .zero)
        cell.identifier = key
        cell.show(filtered[row], root: client?.root)
        cell.action.target = self
        cell.action.action = #selector(rowAction(_:))
        return cell
    }

    @objc private func rowAction(_ sender: NSButton) { request(row: table.row(for: sender)) }
    @objc private func doubleClick() { request(row: table.clickedRow) }

    private func request(row: Int) {
        guard filtered.indices.contains(row) else { return }
        let entry = filtered[row]
        onRequest?(entry.installed ? .steamGame(entry.game.appID) : .steamInstall(entry.game.appID), entry.game.name)
    }

    @objc private func playID() {
        if let id = requestedID { onRequest?(.steamGame(id), "App ID \(id)") }
    }

    @objc private func installID() {
        if let id = requestedID { onRequest?(.steamInstall(id), "App ID \(id)") }
    }
}
