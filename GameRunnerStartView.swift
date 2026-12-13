import AppKit

/// No files are fetched until the user chooses Download & open Steam.
final class GameRunnerStartView: NSView {
    var onStart: ((GameRunnerSetup.Mode) -> Void)?
    var onCancel: (() -> Void)?
    var onLocate: (() -> Void)?
    var onSync: (() -> Void)?
    var onReturn: (() -> Void)?
    private let choice = NSSegmentedControl(labels: ["Windows games", "Mac games"], trackingMode: .selectOne, target: nil, action: nil)
    private let headline = NSTextField(labelWithString: "Play your Steam games")
    private let descriptionLabel = NSTextField(wrappingLabelWithString: "")
    private let detail = NSTextField(wrappingLabelWithString: "")
    private let action = NSButton()
    private let back = NSButton()
    private let locate = NSButton()
    private let sync = NSButton()
    private let progress = NSProgressIndicator()
    private let terms = NSButton()
    private var busy = false
    private var hasClient = false
    private var mode: GameRunnerSetup.Mode { choice.selectedSegment == 1 ? .mac : .windows }

    override init(frame: NSRect) {
        super.init(frame: frame)
        let surface = NSView()
        surface.wantsLayer = true
        surface.layer?.cornerRadius = 14
        surface.layer?.backgroundColor = NSColor(srgbRed: 0.135, green: 0.15, blue: 0.18, alpha: 1).cgColor
        surface.layer?.borderWidth = 1
        surface.layer?.borderColor = NSColor(white: 1, alpha: 0.10).cgColor
        surface.translatesAutoresizingMaskIntoConstraints = false
        addSubview(surface)

        headline.font = .systemFont(ofSize: 26, weight: .semibold)
        headline.alignment = .center
        choice.selectedSegment = 0
        choice.target = self
        choice.action = #selector(updateChoice)
        choice.controlSize = .large
        choice.setAccessibilityLabel("Which games would you like to play?")
        for i in 0..<2 { choice.setWidth(156, forSegment: i) }
        descriptionLabel.font = .systemFont(ofSize: 14)
        detail.font = .systemFont(ofSize: 12)
        for label in [descriptionLabel, detail] {
            label.alignment = .center
            label.widthAnchor.constraint(equalToConstant: 510).isActive = true
        }
        func configure(_ button: NSButton, _ title: String, _ selector: Selector) {
            button.target = self
            button.action = selector
            button.title = title
            button.bezelStyle = .rounded
        }
        configure(action, "Download & open Steam", #selector(start))
        action.controlSize = .large
        action.isBordered = false
        action.wantsLayer = true
        action.layer?.cornerRadius = 9
        action.layer?.backgroundColor = NSColor(srgbRed: 0.10, green: 0.38, blue: 0.81, alpha: 1).cgColor
        action.contentTintColor = .white
        action.font = .systemFont(ofSize: 14, weight: .semibold)
        action.heightAnchor.constraint(equalToConstant: 38).isActive = true
        action.widthAnchor.constraint(greaterThanOrEqualToConstant: 228).isActive = true
        configure(locate, "Locate existing Steam…", #selector(locateApp))
        configure(sync, "Sync my games…", #selector(syncGames))
        configure(back, "Back to games", #selector(goBack))
        configure(terms, "Steam Subscriber Agreement ↗", #selector(steamTerms))
        terms.isBordered = false
        terms.font = .systemFont(ofSize: 11)
        terms.contentTintColor = .secondaryLabelColor
        progress.style = .bar
        progress.minValue = 0
        progress.maxValue = 1
        progress.controlSize = .small
        progress.widthAnchor.constraint(equalToConstant: 324).isActive = true
        progress.isHidden = true

        let links = NSStackView(views: [back, locate, sync])
        links.spacing = 12
        links.detachesHiddenViews = true
        let content = NSStackView(views: [headline, choice, descriptionLabel, progress, action, detail, links, terms])
        content.orientation = .vertical
        content.alignment = .centerX
        content.detachesHiddenViews = true
        content.spacing = 15
        content.translatesAutoresizingMaskIntoConstraints = false
        surface.addSubview(content)
        NSLayoutConstraint.activate([
            surface.widthAnchor.constraint(equalToConstant: 608),
            surface.centerXAnchor.constraint(equalTo: centerXAnchor),
            surface.centerYAnchor.constraint(equalTo: centerYAnchor),
            content.leadingAnchor.constraint(equalTo: surface.leadingAnchor, constant: 24),
            content.trailingAnchor.constraint(equalTo: surface.trailingAnchor, constant: -24),
            content.topAnchor.constraint(equalTo: surface.topAnchor, constant: 26),
            content.bottomAnchor.constraint(equalTo: surface.bottomAnchor, constant: -24)
        ])
        configureForNextLaunch(hasClient: false)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configureForNextLaunch(hasClient: Bool, preferred: GameRunnerSetup.Mode? = nil) {
        guard !busy else { return }
        self.hasClient = hasClient
        back.isHidden = !hasClient
        sync.isHidden = hasClient
        if let preferred { choice.selectedSegment = preferred == .mac ? 1 : 0 }
        updateChoice()
    }

    @objc private func updateChoice() {
        guard !busy else { return }
        headline.stringValue = "Play your Steam games"
        descriptionLabel.stringValue = mode == .windows
            ? "NetVista installs Windows support and Steam for you.\nSign in with Steam, then choose a game to install or play."
            : "NetVista installs Valve’s Mac client for you.\nSign in with Steam to play games that support macOS."
        detail.textColor = .secondaryLabelColor
        detail.stringValue = mode == .windows
            ? "Wine + Steam installer · 231 MB, plus Steam updates and games.\nSome games won’t run on Mac. Apple silicon may require Rosetta."
            : "Steam installer · 4.8 MB, plus Steam updates and games.\nSteam handles your password and Steam Guard."
        action.title = "Download & open Steam"
    }

    func showProgress(_ message: String, fraction: Double?, canCancel: Bool) {
        busy = true
        headline.stringValue = "Getting Steam ready"
        choice.isHidden = true
        locate.isHidden = true
        sync.isHidden = true
        back.isHidden = true
        descriptionLabel.stringValue = message
        detail.textColor = .secondaryLabelColor
        detail.stringValue = "Steam will open for sign-in when it’s ready. Its first update can take a few minutes."
        action.title = canCancel ? "Cancel download" : "Please wait…"
        action.isEnabled = canCancel
        progress.isHidden = false
        progress.isIndeterminate = fraction == nil
        if let fraction { progress.doubleValue = fraction }
        progress.startAnimation(nil)
    }

    func finish(error: Error?) {
        busy = false
        sync.isHidden = hasClient
        choice.isHidden = false
        locate.isHidden = false
        back.isHidden = !hasClient
        progress.stopAnimation(nil)
        progress.isHidden = true
        action.isEnabled = true
        updateChoice()
        if let error, (error as? URLError)?.code != .cancelled {
            action.title = "Retry download"
            detail.textColor = .systemOrange
            detail.stringValue = error.localizedDescription
        }
    }

    @objc private func start() { if busy { onCancel?() } else { onStart?(mode) } }
    @objc private func locateApp() { onLocate?() }
    @objc private func syncGames() { onSync?() }
    @objc private func goBack() { onReturn?() }
    @objc private func steamTerms() {
        NSWorkspace.shared.open(URL(string: "https://store.steampowered.com/subscriber_agreement/")!)
    }
}
