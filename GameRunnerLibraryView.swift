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

    func show(_ entry: GameRunnerEntry, root: URL) {
        name.stringValue = entry.game.name
        name.toolTip = entry.game.name
        let source = entry.installed ? "Installed" : "Steam cache"
        detail.stringValue = "\(source)   ·   App ID \(entry.game.appID)"
        action.title = entry.installed ? "Play" : "Install…"
        action.bezelColor = entry.installed ? .systemGreen : nil
        action.setAccessibilityLabel("\(action.title) \(entry.game.name)")
        let id = entry.game.appID
        let key = "\(root.path)/\(id)" as NSString
        representedKey = key
        if let image = Self.thumbnails.object(forKey: key) {
            cover.image = image
            return
        }
        cover.image = NSImage(systemSymbolName: "gamecontroller", accessibilityDescription: nil)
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
    private let table = NSTableView()
    private let scope = NSSegmentedControl(labels: ["All", "Installed"], trackingMode: .selectOne, target: nil, action: nil)
    private let search = NSSearchField()
    private let count = NSTextField(labelWithString: "")
    private let empty = NSTextField(wrappingLabelWithString: "")
    private let manualPlay = NSButton()
    private let manualInstall = NSButton()
    private let spinner = NSProgressIndicator()
    private let scanner = DispatchQueue(label: "studio.runner.steam", qos: .userInitiated)
    private var generation = UUID()
    private var client: GameRunnerSteamClient?
    private var entries: [GameRunnerEntry] = []
    private var filtered: [GameRunnerEntry] = []
    private var loading = false
    private var requestedID: UInt32? { GameRunnerRuntime.steamAppID(from: search.stringValue) }

    override init(frame: NSRect) {
        super.init(frame: frame)
        scope.selectedSegment = 0
        scope.target = self
        scope.action = #selector(filter)
        scope.setAccessibilityLabel("Filter games")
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
        tools.spacing = 10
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
        for item in [tools, scroll, empty] {
            item.translatesAutoresizingMaskIntoConstraints = false
            addSubview(item)
        }
        NSLayoutConstraint.activate([
            tools.leadingAnchor.constraint(equalTo: leadingAnchor),
            tools.trailingAnchor.constraint(equalTo: trailingAnchor),
            tools.topAnchor.constraint(equalTo: topAnchor),
            search.widthAnchor.constraint(greaterThanOrEqualToConstant: 215),
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            scroll.topAnchor.constraint(equalTo: tools.bottomAnchor, constant: 12),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor),
            empty.widthAnchor.constraint(equalTo: scroll.widthAnchor, multiplier: 0.75),
            empty.centerXAnchor.constraint(equalTo: scroll.centerXAnchor),
            empty.centerYAnchor.constraint(equalTo: scroll.centerYAnchor)
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func reload(_ client: GameRunnerSteamClient?) {
        let token = UUID()
        generation = token
        if client?.identifier != self.client?.identifier {
            search.stringValue = ""
            scope.selectedSegment = 0
            entries = []
        }
        self.client = client
        loading = client != nil
        search.isEnabled = loading
        scope.isEnabled = loading
        filter()
        guard let client else { spinner.stopAnimation(nil); return }
        spinner.startAnimation(nil)
        scanner.async { [weak self] in
            let installed = client.installedGames()
            let cached = GameRunnerCatalog.cachedGames(at: client.root, platform: client.platform)
            let entries = GameRunnerEntry.library(installed: installed, cached: cached)
            DispatchQueue.main.async {
                guard let self, self.generation == token else { return }
                self.entries = entries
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
        filtered = entries.filter { $0.matches(term, installedOnly: scope.selectedSegment == 1) }
        count.stringValue = filtered.count == 1 ? "1 game" : "\(filtered.count) games"
        manualPlay.isHidden = client == nil || id == nil
        manualInstall.isHidden = manualPlay.isHidden || entries.contains { $0.installed && $0.game.appID == id }
        table.reloadData()
        empty.isHidden = !filtered.isEmpty
        if client == nil {
            empty.stringValue = "Install Steam for Mac or set up Windows Steam to start playing."
        } else if loading {
            empty.stringValue = "Looking for games…"
        } else if !query.isEmpty {
            empty.stringValue = id == nil ? "No matches. Try a Steam store link or numeric App ID."
                : "Not listed here. Use the buttons above to send this ID to Steam."
        } else if scope.selectedSegment == 1 {
            empty.stringValue = "No installed games found for this client.\nOpen your Steam library to install one."
        } else {
            empty.stringValue = "Sign in and pick a game in your Steam library.\nReturn here after installation to play it."
        }
    }

    func focusSearch() {
        if search.isEnabled { window?.makeFirstResponder(search) }
    }

    func numberOfRows(in tableView: NSTableView) -> Int { filtered.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard filtered.indices.contains(row), let client else { return nil }
        let key = NSUserInterfaceItemIdentifier("steamGame")
        let cell = table.makeView(withIdentifier: key, owner: self) as? GameRunnerRow ?? GameRunnerRow(frame: .zero)
        cell.identifier = key
        cell.show(filtered[row], root: client.root)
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
