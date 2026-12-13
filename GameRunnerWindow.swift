import AppKit
import UniformTypeIdentifiers

final class GameRunnerWindowController: NSWindowController {
    private let runner = GameRunnerViewController()

    init(discover: ((URL?, URL?) -> [GameRunnerSteamClient])? = nil,
         launch: ((GameRunnerSteamClient, GameRunnerTarget) -> Void)? = nil,
         sync: ((NSWindow, @escaping ([GameRunnerSteamGame]?) -> Void) -> Void)? = nil) {
        runner.discover = discover
        runner.launchOverride = launch
        runner.syncOverride = sync
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 972, height: 674),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        window.title = "NetVista Studio — Game Runner"
        window.appearance = NSAppearance(named: .darkAqua)
        window.isReleasedWhenClosed = false
        window.contentMinSize = NSSize(width: 810, height: 570)
        window.contentViewController = runner
        window.center()
        window.setFrameAutosaveName("NetVistaGameRunner")
        super.init(window: window)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func present() {
        runner.refresh()
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
    }
}

private final class GameRunnerViewController: NSViewController {
    var discover: ((URL?, URL?) -> [GameRunnerSteamClient])?
    var launchOverride: ((GameRunnerSteamClient, GameRunnerTarget) -> Void)?
    var syncOverride: ((NSWindow, @escaping ([GameRunnerSteamGame]?) -> Void) -> Void)?
    private var importer: GameRunnerSteamGames?
    private var games: [GameRunnerSteamGame]?
    private var gamesClientID: String?
    private let clear = NSButton()
    private static let selectedRuntimeKey = "GameRunnerWineExecutable"
    private static let selectedProfileKey = "GameRunnerWineProfile"
    private static let runtimeDownload = URL(string: "https://github.com/Gcenx/macOS_Wine_builds/releases")!
    private static let steamInstaller = URL(string: "https://cdn.fastly.steamstatic.com/client/installer/SteamSetup.exe")!
    private static let compatibility = URL(string: "https://appdb.winehq.org/")!

    private var runtime: GameRunnerRuntime?
    private var bottles: [GameRunnerBottle] = []
    private static let preferredClientKey = "GameRunnerSteamClient"
    private static let customAppKey = "GameRunnerSteamAppPath"
    private var clients: [GameRunnerSteamClient] = []
    private var confirmedWrappers: Set<String> = []
    private let library = GameRunnerLibraryView(frame: .zero)
    private let pages = NSSegmentedControl(labels: ["Steam games", "Advanced"], trackingMode: .selectOne, target: nil, action: nil)
    private let setup = GameRunnerSetup()
    private let startView = GameRunnerStartView(frame: .zero)
    private var addingClient = false
    private let reload = NSButton()
    private let addClient = NSButton()
    private let clientPicker = NSPopUpButton(frame: .zero, pullsDown: false)
    private let clientLabel = NSTextField(labelWithString: "")
    private let useProfile = NSButton()
    private let libraryButton = NSButton()
    private let sourceDescription = NSTextField(wrappingLabelWithString: "")
    private var gamesPage: NSView!
    private var windowsPage: NSView!
    private var executable: URL?
    private var launchToken: UUID?
    private var lastRefresh = Date.distantPast

    private let runtimeTitle = NSTextField(labelWithString: "Checking for Wine…")
    private let runtimeDetail = NSTextField(labelWithString: "Wine runs compatible Windows apps on your Mac.")
    private let profilePicker = NSPopUpButton(frame: .zero, pullsDown: false)
    private let newProfile = NSButton()
    private let openSteam = NSButton()
    private let fileName = NSTextField(labelWithString: "No executable selected")
    private let fileDetail = NSTextField(labelWithString: "Choose an .exe from your Mac.")
    private let runFile = NSButton()
    private let chooseFile = NSButton()
    private let status = NSTextField(wrappingLabelWithString: "")

    override func loadView() {
        let background = NSView(frame: NSRect(x: 0, y: 0, width: 972, height: 674))
        background.wantsLayer = true
        background.layer?.backgroundColor = color(0x17191d).cgColor
        background.appearance = NSAppearance(named: .darkAqua)
        view = background

        pages.selectedSegment = 0
        pages.target = self
        pages.action = #selector(changePage)
        pages.setAccessibilityLabel("Game Runner workspace")
        pages.segmentStyle = .rounded
        configure(reload, "Refresh", action: #selector(refreshPressed))
        reload.image = NSImage(systemSymbolName: "arrow.clockwise", accessibilityDescription: nil)
        reload.imagePosition = .imageLeading
        reload.toolTip = "Look for Steam, installed games and Wine again."
        reload.keyEquivalent = "r"
        reload.keyEquivalentModifierMask = .command
        let header = row([icon("gamecontroller.fill", size: 24, tint: 0xff6970),
                          label("Game Runner", size: 25, weight: .semibold), spacer(), pages, reload], spacing: 12)

        startView.onStart = { [weak self] mode in self?.prepareSteam(mode) }
        startView.onCancel = { [weak self] in self?.setup.cancel() }
        startView.onLocate = { [weak self] in self?.chooseSteamApp() }
        startView.onSync = { [weak self] in self?.syncGames() }
        startView.onReturn = { [weak self] in
            self?.addingClient = false
            self?.showClient()
        }
        configure(addClient, "Add Steam…", action: #selector(addInstallation))
        configure(clientPicker, title: "Steam installation", action: #selector(clientChanged))
        style(clientLabel, size: 13, weight: .medium, tint: 0xbac5d4)
        clientLabel.lineBreakMode = .byTruncatingMiddle
        clientLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        configure(openSteam, "Open Steam / Sign in", action: #selector(signIn))
        openSteam.toolTip = "Open the Steam client. Steam handles your login and Steam Guard."
        configure(libraryButton, "Sync my games…", action: #selector(syncGames), primary: true)
        libraryButton.toolTip = "Sign in on Steam Community and import your displayed games for this window."
        configure(clear, "Clear list", action: #selector(clearGames))
        clear.toolTip = "Forget the imported titles on this Mac. This won’t uninstall games or sign out of Steam."
        let locateSteam = button("Locate Steam…", action: #selector(chooseSteamApp))
        let steamHeader = row([label("Steam", size: 17, weight: .semibold), clientPicker, clientLabel, spacer(),
                               openSteam, libraryButton], spacing: 10)
        steamHeader.detachesHiddenViews = true
        style(sourceDescription, size: 12, tint: 0xbac5d4)
        sourceDescription.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let account = panel([steamHeader, row([sourceDescription, spacer(), clear, addClient, locateSteam], spacing: 8)],
                            spacing: 6, margin: 15)
        let hint = note("My games is a snapshot. Installed includes local games from any account. Steam checks access when you play.")
        library.onSync = { [weak self] in self?.syncGames() }
        library.onRequest = { [weak self] target, title in
            guard let self else { return }
            if self.selectedClient == nil { self.addInstallation() }
            else { self.sendToSteam(target, title: title) }
        }
        gamesPage = column([account, library, hint], spacing: 15)
        library.heightAnchor.constraint(greaterThanOrEqualToConstant: 170).isActive = true

        style(runtimeTitle, size: 15, weight: .semibold)
        style(runtimeDetail, size: 11, tint: 0xa5aab5)
        runtimeDetail.lineBreakMode = .byTruncatingMiddle
        runtimeDetail.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let getWine = button("Get Wine…", action: #selector(showWineDownloads))
        let locate = button("Locate Wine…", action: #selector(locateWine))
        locate.toolTip = "Choose a trusted Wine application or Wine executable already on this Mac."
        let runtimeHeader = row([column([runtimeTitle, runtimeDetail], spacing: 3), getWine, locate], spacing: 8)

        configure(profilePicker, title: "Windows profile", action: #selector(profileChanged))
        configure(newProfile, "New Profile…", action: #selector(createProfile))
        newProfile.toolTip = "Create a separate Windows environment for game installations and settings."
        let profileTitle = label("Windows profile", size: 12, weight: .medium)
        let runtimePanel = panel([
            runtimeHeader, divider(), row([profileTitle, profilePicker, newProfile], spacing: 10)
        ], spacing: 11, margin: 14)

        let setupSteam = button("Get installer…", action: #selector(downloadSteamInstaller))
        setupSteam.toolTip = "Download SteamSetup.exe from Valve. Nothing runs automatically."
        configure(useProfile, "Use this profile", action: #selector(useProfileForSteam))
        let steamPanel = panel([
            sectionTitle("Windows Steam", image: "rectangle.grid.2x2"),
            note("If you already have Steam in a Sikarugir app, use Locate Steam on the Steam games tab instead."),
            divider(),
            note("For a new profile, download SteamSetup.exe and run it using the controls on the right. Keep the default install folder."),
            row([setupSteam, useProfile, spacer()], spacing: 8)
        ], spacing: 11, margin: 14)

        style(fileName, size: 13, weight: .medium)
        style(fileDetail, size: 11, tint: 0xa5aab5)
        for field in [fileName, fileDetail] {
            field.lineBreakMode = .byTruncatingMiddle
            field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        }
        configure(chooseFile, "Choose .exe…", action: #selector(browseExecutable))
        configure(runFile, "Run .exe", action: #selector(runExecutable), primary: true)
        let filePanel = panel([
            sectionTitle("Windows Executable", image: "doc.badge.gearshape"),
            note("Launch a standalone Windows game or installer in the selected profile."),
            column([fileName, fileDetail], spacing: 4),
            row([chooseFile, runFile, spacer()], spacing: 8),
            divider(),
            note("Only run executables from sources you trust. A profile does not sandbox the software you run.")
        ], spacing: 10, margin: 14)
        let playOptions = row([steamPanel, filePanel], spacing: 14)
        playOptions.alignment = .top
        playOptions.distribution = .fillEqually
        steamPanel.heightAnchor.constraint(equalTo: filePanel.heightAnchor).isActive = true

        style(status, size: 12, weight: .medium, tint: 0xdde0e6)
        status.setAccessibilityLabel("Game Runner status")
        let checkCompatibility = button("Check Game Compatibility…", action: #selector(showCompatibility))
        let disclaimer = note("Wine is optional. Compatibility varies by game, graphics support and anti-cheat.")
        windowsPage = column([runtimePanel, playOptions, row([disclaimer, spacer(), checkCompatibility], spacing: 8)], spacing: 14)
        windowsPage.isHidden = true
        status.maximumNumberOfLines = 2
        status.lineBreakMode = .byTruncatingTail
        status.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let rule = divider()
        for item in [header, gamesPage!, windowsPage!, startView, rule, status] {
            item.translatesAutoresizingMaskIntoConstraints = false
            background.addSubview(item)
            item.leadingAnchor.constraint(equalTo: background.leadingAnchor, constant: 24).isActive = true
            item.trailingAnchor.constraint(equalTo: background.trailingAnchor, constant: -24).isActive = true
        }
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: background.topAnchor, constant: 18),
            gamesPage.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 18),
            gamesPage.bottomAnchor.constraint(equalTo: rule.topAnchor, constant: -14),
            startView.topAnchor.constraint(equalTo: gamesPage.topAnchor),
            startView.bottomAnchor.constraint(equalTo: gamesPage.bottomAnchor),
            windowsPage.topAnchor.constraint(equalTo: gamesPage.topAnchor),
            rule.bottomAnchor.constraint(equalTo: background.bottomAnchor, constant: -49),
            status.centerYAnchor.constraint(equalTo: background.bottomAnchor, constant: -24),
            profilePicker.widthAnchor.constraint(greaterThanOrEqualToConstant: 160)
        ])
        NotificationCenter.default.addObserver(self, selector: #selector(returnedToRunner(_:)),
            name: NSWindow.didBecomeKeyNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(closed(_:)),
            name: NSWindow.willCloseNotification, object: nil)
    }

    @objc private func closed(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, window === view.window else { return }
        importer?.stop()
        games = nil
        gamesClientID = nil
        launchToken = nil
        addingClient = false
        library.reload(nil)
    }

    @objc private func returnedToRunner(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, window === view.window,
              window.attachedSheet == nil, Date().timeIntervalSince(lastRefresh) > 0.5 else { return }
        // The client may finish signing in, installing or removing a game while away.
        refresh()
    }

    @objc private func changePage() {
        guard !setup.busy else { return }
        let games = pages.selectedSegment == 0
        startView.isHidden = true
        gamesPage.isHidden = !games
        windowsPage.isHidden = games
        view.window?.makeFirstResponder(nil)
        if games { showClient() } else { reportWindowsState() }
    }

    private var selectedClient: GameRunnerSteamClient? {
        let index = clientPicker.indexOfSelectedItem
        return clients.indices.contains(index) ? clients[index] : nil
    }

    private var selectedProfile: GameRunnerBottle? {
        let index = profilePicker.indexOfSelectedItem
        return bottles.indices.contains(index) ? bottles[index] : nil
    }

    func refresh() {
        _ = view
        guard !setup.busy else { return }
        lastRefresh = Date()
        let path = UserDefaults.standard.string(forKey: Self.selectedRuntimeKey)
        runtime = discover == nil ? GameRunnerRuntime.detect(preferredURL: path.map { URL(fileURLWithPath: $0) }) : nil
        populateRuntime()
    }

    private func populateRuntime(preferredProfile: String? = nil) {
        let previousSelection = preferredProfile ?? selectedProfile?.name ?? UserDefaults.standard.string(forKey: Self.selectedProfileKey)
        runtimeTitle.stringValue = runtime == nil ? "Set up Wine" : "Wine detected"
        runtimeDetail.stringValue = runtime?.engineURL.path ?? "Install Wine for Mac or locate an existing copy."
        runtimeDetail.toolTip = runtime?.engineURL.path
        bottles = runtime?.bottles() ?? []
        profilePicker.removeAllItems()
        if bottles.isEmpty {
            profilePicker.addItem(withTitle: runtime == nil ? "Wine required" : "No profiles yet")
            profilePicker.isEnabled = false
        } else {
            bottles.forEach { profilePicker.addItem(withTitle: $0.name) }
            let index = bottles.firstIndex { $0.name == previousSelection }
                ?? bottles.firstIndex { $0.steamURL != nil }
                ?? 0
            profilePicker.isEnabled = true
            profilePicker.selectItem(at: index)
            UserDefaults.standard.set(bottles[index].name, forKey: Self.selectedProfileKey)
        }
        updateActions()
        loadClients()
        if pages.selectedSegment == 1 { reportWindowsState() }
    }

    private func reportWindowsState() {
        if runtime == nil {
            report("Install or locate Wine for a new Windows profile. Existing Steam apps don’t require this step.")
        } else if bottles.isEmpty {
            report("Create a Windows profile to install Steam or run a game.")
        } else if selectedProfile?.steamURL == nil {
            report("To add Steam: get the installer, choose SteamSetup.exe, then click Run .exe.")
        } else {
            report("Ready to launch Windows Steam or a game in \(selectedProfile?.name ?? "the selected profile").")
        }
    }

    private func loadClients(preferred: String? = nil) {
        let previous = preferred ?? selectedClient?.identifier ?? UserDefaults.standard.string(forKey: Self.preferredClientKey)
        let custom = UserDefaults.standard.string(forKey: Self.customAppKey).map { URL(fileURLWithPath: $0) }
        if let discover {
            clients = discover(nil, nil)
        } else {
            let mac = NSRunningApplication.runningApplications(withBundleIdentifier: "com.valvesoftware.steam")
                .first?.bundleURL ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.valvesoftware.steam")
            clients = GameRunnerSteamClient.discover(macApp: mac, customApp: custom)
            if let managed = GameRunnerManagedSteam.shared.client() { clients.insert(managed, at: 0) }
        }
        if let runtime {
            clients += bottles.compactMap { GameRunnerSteamClient.profile($0, using: runtime) }
        }
        clientPicker.removeAllItems()
        if clients.isEmpty {
            clientPicker.addItem(withTitle: "No client found")
        } else {
            for client in clients {
                let item = NSMenuItem(title: client.title, action: nil, keyEquivalent: "")
                item.toolTip = client.location
                clientPicker.menu?.addItem(item)
            }
            let profileID = selectedProfile.map { "wine:\($0.name)" }
            let selection = clients.firstIndex { $0.identifier == previous }
                ?? clients.firstIndex { $0.identifier == profileID } ?? 0
            clientPicker.selectItem(at: selection)
        }
        clientPicker.isHidden = clients.count <= 1
        clientLabel.isHidden = !clientPicker.isHidden
        clientLabel.stringValue = selectedClient?.title ?? "Not installed"
        clientLabel.toolTip = selectedClient?.location
        showClient()
    }

    private func showClient(showGames: Bool = false) {
        let client = selectedClient
        if let id = gamesClientID, client?.identifier != id {
            games = nil
            gamesClientID = nil
            library.reload(nil)
        } else if games != nil { gamesClientID = client?.identifier }
        let inGames = pages.selectedSegment == 0
        let needsClient = (client == nil && games == nil) || addingClient
        startView.isHidden = !inGames || !needsClient
        gamesPage.isHidden = !inGames || needsClient
        if needsClient {
            startView.configureForNextLaunch(hasClient: client != nil || games != nil)
            report("Your Steam password stays with Steam. NetVista doesn’t store it.")
            return
        }
        clientPicker.toolTip = client?.location
        openSteam.isHidden = client == nil
        clear.isHidden = games == nil
        addClient.isHidden = clients.contains { $0.managed } && clients.contains { $0.platform == "macos" }
        addClient.title = client?.platform == "macos" ? "Add Windows games…" : "Add Steam…"
        sourceDescription.stringValue = games.map { "Imported titles: \($0.count)  ·  Sync again after switching accounts." }
            ?? "Sync your list here. Sign in to the Steam app separately to play."
        library.reload(client, games: games, showGames: showGames)
        if let client {
            report(client.managed ? "Windows games   ·   Managed by NetVista" : "\(client.title)   ·   \(client.location)")
        }
    }

    private func updateActions() {
        newProfile.isEnabled = runtime != nil
        useProfile.isEnabled = selectedProfile?.steamURL != nil
        chooseFile.isEnabled = selectedProfile != nil
        runFile.isEnabled = selectedProfile != nil && executable != nil
    }

    @objc private func refreshPressed() { refresh() }

    @objc private func profileChanged() {
        guard let selectedProfile else { return }
        UserDefaults.standard.set(selectedProfile.name, forKey: Self.selectedProfileKey)
        updateActions()
        reportWindowsState()
    }

    @objc private func useProfileForSteam() {
        refresh()
        guard let selectedProfile, selectedProfile.steamURL != nil,
              let index = clients.firstIndex(where: { $0.identifier == "wine:\(selectedProfile.name)" }) else {
            report("Install Steam in the selected Windows profile before using it for games.", failed: true)
            return
        }
        pages.selectedSegment = 0
        addingClient = false
        clientPicker.selectItem(at: index)
        UserDefaults.standard.set(clients[index].identifier, forKey: Self.preferredClientKey)
        changePage()
    }

    @objc private func clientChanged() {
        guard let client = selectedClient else { return }
        UserDefaults.standard.set(client.identifier, forKey: Self.preferredClientKey)
        showClient()
    }

    @objc private func chooseSteamApp() {
        let panel = NSOpenPanel()
        panel.title = "Locate Steam"
        panel.message = "Choose Steam for Mac or an existing Sikarugir app containing Windows Steam."
        panel.prompt = "Use Steam"
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        panel.allowedContentTypes = [.applicationBundle]
        panel.canChooseDirectories = false
        choose(panel) { [weak self] url in
            guard let self else { return }
            guard let client = GameRunnerSteamClient.application(at: url) else {
                self.report("Choose Valve’s Steam for Mac or a Sikarugir app with an installed Steam.exe.", failed: true)
                return
            }
            UserDefaults.standard.set(url.path, forKey: Self.customAppKey)
            UserDefaults.standard.set(client.identifier, forKey: Self.preferredClientKey)
            self.addingClient = false
            self.loadClients(preferred: client.identifier)
        }
    }

    @objc private func showWineDownloads() {
        if openReference(Self.runtimeDownload) {
            report("Install a Wine build for Mac, then return here and click Refresh or Locate Wine.")
        }
    }

    @objc private func downloadSteamInstaller() {
        if openReference(Self.steamInstaller) {
            report("After Valve's installer downloads, choose SteamSetup.exe and click Run .exe. Refresh when installation finishes.")
        }
    }

    @objc private func showCompatibility() { openReference(Self.compatibility) }

    @discardableResult private func openReference(_ url: URL) -> Bool {
        guard NSWorkspace.shared.open(url) else {
            report("Couldn't open the link in your browser.", failed: true); return false
        }
        return true
    }

    @objc private func locateWine() {
        let panel = NSOpenPanel()
        panel.title = "Locate Wine"
        panel.message = "Select a Wine Stable or Wine Staging application, or a Wine executable from an installation you trust."
        panel.prompt = "Use Wine"
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.treatsFilePackagesAsDirectories = false
        choose(panel) { [weak self] url in
            guard let self else { return }
            do {
                let installed = try GameRunnerRuntime(engineURL: url)
                UserDefaults.standard.set(installed.engineURL.path, forKey: Self.selectedRuntimeKey)
                self.runtime = installed
                self.populateRuntime()
            } catch {
                self.report(error.localizedDescription, failed: true)
            }
        }
    }

    @objc private func createProfile() {
        guard let runtime else { return }
        let alert = NSAlert()
        alert.messageText = "New Windows Profile"
        alert.informativeText = "Give this separate Windows installation a name. Wine sets it up when you first launch a game or installer."
        alert.addButton(withTitle: "Create")
        alert.addButton(withTitle: "Cancel")
        let name = NSTextField(frame: NSRect(x: 0, y: 0, width: 270, height: 24))
        name.placeholderString = "e.g. Steam"
        name.setAccessibilityLabel("Windows profile name")
        alert.accessoryView = name
        alert.window.initialFirstResponder = name
        let completion: (NSApplication.ModalResponse) -> Void = { [weak self] result in
            guard let self, result == .alertFirstButtonReturn else { return }
            do {
                let profile = try runtime.createProfile(named: name.stringValue)
                self.populateRuntime(preferredProfile: profile.name)
            } catch {
                self.report(error.localizedDescription, failed: true)
            }
        }
        if let window = view.window { alert.beginSheetModal(for: window, completionHandler: completion) }
        else { completion(alert.runModal()) }
    }

    @objc private func browseExecutable() {
        let panel = NSOpenPanel()
        panel.title = "Choose a Windows Executable"
        panel.prompt = "Select .exe"
        panel.directoryURL = executable?.deletingLastPathComponent()
            ?? FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        panel.allowedContentTypes = [UTType(filenameExtension: "exe") ?? .exe]
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        choose(panel) { [weak self] url in
            guard let self else { return }
            guard url.pathExtension.lowercased() == "exe" else {
                self.report("Select a Windows .exe file.", failed: true); return
            }
            self.executable = url
            self.fileName.stringValue = url.lastPathComponent
            self.fileDetail.stringValue = url.deletingLastPathComponent().path
            self.fileDetail.toolTip = url.path
            self.updateActions()
            self.report("Executable selected. Click Run .exe to open it in the selected profile.")
        }
    }

    private func choose(_ panel: NSOpenPanel, selected: @escaping (URL) -> Void) {
        panel.allowsMultipleSelection = false
        let completion: (NSApplication.ModalResponse) -> Void = { result in
            if result == .OK, let url = panel.url { selected(url) }
        }
        if let window = view.window { panel.beginSheetModal(for: window, completionHandler: completion) }
        else { completion(panel.runModal()) }
    }

    @objc private func addInstallation() {
        addingClient = true
        startView.configureForNextLaunch(hasClient: selectedClient != nil || games != nil,
            preferred: selectedClient?.platform == "macos" ? .windows : .mac)
        showClient()
    }

    private func prepareSteam(_ mode: GameRunnerSetup.Mode) {
        guard !setup.busy else { return }
        let platform = mode == .mac ? "macos" : "windows"
        if let existing = clients.first(where: { $0.platform == platform && ($0.managed || mode == .mac) }) {
            openPreparedClient(existing)
            return
        }
        pages.isEnabled = false
        reload.isEnabled = false
        report("Keep NetVista open while it prepares Steam.")
        setup.start(mode, progress: { [weak self] text, fraction, canCancel in
            self?.startView.showProgress(text, fraction: fraction, canCancel: canCancel)
        }, completion: { [weak self] result in
            guard let self else { return }
            self.pages.isEnabled = true
            self.reload.isEnabled = true
            switch result {
            case .success(let client):
                self.startView.finish(error: nil)
                self.openPreparedClient(client)
            case .failure(let error):
                self.startView.finish(error: error)
                let cancelled = (error as? URLError)?.code == .cancelled
                self.report(cancelled ? "Download cancelled." : error.localizedDescription, failed: !cancelled)
            }
        })
    }

    private func openPreparedClient(_ client: GameRunnerSteamClient) {
        addingClient = false
        UserDefaults.standard.set(client.identifier, forKey: Self.preferredClientKey)
        loadClients(preferred: client.identifier)
        guard selectedClient?.identifier == client.identifier else {
            report("Couldn't find Steam. Press Refresh to check again.", failed: true)
            return
        }
        if view.window?.isVisible == true { signIn() }
    }

    @objc private func signIn() {
        sendToSteam(.steam, title: "Steam sign-in")
    }

    @objc private func syncGames() {
        guard !setup.busy, importer == nil, let window = view.window, window.attachedSheet == nil else { return }
        let clientID = selectedClient?.identifier
        let finish: ([GameRunnerSteamGame]?) -> Void = { [weak self] list in
            guard let self else { return }
            self.importer = nil
            guard let list, self.selectedClient?.identifier == clientID else { return }
            self.games = list
            self.gamesClientID = clientID
            self.addingClient = false
            self.showClient(showGames: true)
            self.report(clientID == nil ? "Choose a title to set up Steam on this Mac."
                        : "Synced from Steam Community. Use the same account in the Steam app to play.")
        }
        if let syncOverride { syncOverride(window, finish); return }
        let sheet = GameRunnerSteamGames()
        importer = sheet
        sheet.present(in: window, completion: finish)
    }

    @objc private func clearGames() {
        games = nil
        gamesClientID = nil
        library.reload(nil)
        showClient()
        report("Imported list cleared. Sign out in the Steam app if you share this Mac.")
    }

    private func sendToSteam(_ target: GameRunnerTarget, title: String) {
        guard let client = selectedClient else { return }
        if case .wrapper(let app, _, _) = client.kind, !confirmedWrappers.contains(client.identifier) {
            guard let window = view.window else { return }
            let alert = NSAlert()
            alert.messageText = "Use this Windows Steam app?"
            alert.informativeText = "\(app.path)\n\nThis is a third-party Sikarugir wrapper, not Valve’s Mac app. Only continue if you trust this installation. Sign in only in the Steam client."
            alert.addButton(withTitle: "Use this app")
            alert.addButton(withTitle: "Cancel")
            alert.beginSheetModal(for: window) { [weak self] result in
                guard let self, result == .alertFirstButtonReturn, self.selectedClient?.identifier == client.identifier else { return }
                self.confirmedWrappers.insert(client.identifier)
                self.request(target, title: title, client: client)
            }
            return
        }
        request(target, title: title, client: client)
    }

    private func request(_ target: GameRunnerTarget, title: String, client: GameRunnerSteamClient) {
        if let launchOverride { launchOverride(client, target); return }
        let token = UUID()
        launchToken = token
        do {
            let plan = try client.launchPlan(for: target)
            switch plan {
            case .mac(let app, let link):
                let config = NSWorkspace.OpenConfiguration()
                config.activates = true
                let completion: (NSRunningApplication?, Error?) -> Void = { [weak self] running, error in
                    DispatchQueue.main.async {
                        guard let self, self.launchToken == token, self.selectedClient?.identifier == client.identifier else { return }
                        if let error {
                            self.report("Steam could not open: \(error.localizedDescription)", failed: true)
                        } else if let running {
                            running.unhide()
                            running.activate(options: [.activateAllWindows, .activateIgnoringOtherApps])
                        }
                    }
                }
                if let link {
                    NSWorkspace.shared.open([link], withApplicationAt: app, configuration: config) { [weak self] running, error in
                        guard case .steam = target, error != nil else { return completion(running, error) }
                        // A new Steam bootstrapper may not yet handle Library links.
                        // Retry the same app, never the system-wide steam:// handler.
                        DispatchQueue.main.async {
                            guard self?.launchToken == token, self?.selectedClient?.identifier == client.identifier else { return }
                            NSWorkspace.shared.openApplication(at: app, configuration: config, completionHandler: completion)
                        }
                    }
                } else {
                    NSWorkspace.shared.openApplication(at: app, configuration: config, completionHandler: completion)
                }
            case .process(let command):
                try GameRunnerRuntime.run(command) { [weak self] code in
                    guard let self, self.launchToken == token else { return }
                    if code == 0 {
                        self.refreshAfterLaunch()
                    } else {
                        self.report("Windows Steam exited with code \(code). Check this installation and the game’s compatibility.", failed: true)
                    }
                }
            }
            switch target {
            case .steam: report("Finish signing in to play in Steam. Use Sync my games to import your list here.")
            case .steamInstall: report("Installation requested for \(title). Confirm in Steam, then return here.")
            default: report("Sent \(title) to \(client.title). Check Steam for any prompts.")
            }
        } catch GameRunnerError.missingSteam {
            report("This Steam installation has changed. Refresh or locate the app again.", failed: true)
        } catch { report(error.localizedDescription, failed: true) }
    }

    @objc private func runExecutable() {
        guard let executable else { return }
        launch(.executable(executable), title: executable.lastPathComponent)
    }

    private func launch(_ target: GameRunnerTarget, title: String) {
        guard let runtime, let selectedProfile else {
            report("Set up Wine and select a Windows profile before launching.", failed: true); return
        }
        let token = UUID()
        launchToken = token
        do {
            try runtime.launch(target, in: selectedProfile) { [weak self] exitCode in
                guard let self, self.launchToken == token else { return }
                if exitCode != 0 {
                    self.report("Wine exited with code \(exitCode). Check the Wine build and compatibility for this game.", failed: true)
                } else {
                    self.refreshAfterLaunch()
                }
            }
            report("Launch requested for \(title) in \(selectedProfile.name). Watch for the Windows program to open.")
        } catch {
            report(error.localizedDescription, failed: true)
        }
    }

    private func refreshAfterLaunch() {
        let oldStatus = status.stringValue
        refresh()
        report(oldStatus)
    }

    private func report(_ message: String, failed: Bool = false) {
        status.stringValue = message
        status.textColor = color(failed ? 0xff9396 : 0xdde0e6)
        status.toolTip = message
    }

    private func color(_ hex: UInt32) -> NSColor {
        NSColor(srgbRed: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255,
                blue: CGFloat(hex & 255) / 255, alpha: 1)
    }

    private func style(_ field: NSTextField, size: CGFloat, weight: NSFont.Weight = .regular, tint: UInt32 = 0xf0f1f3) {
        field.font = .systemFont(ofSize: size, weight: weight)
        field.textColor = color(tint)
    }

    private func label(_ text: String, size: CGFloat = 13, weight: NSFont.Weight = .regular, tint: UInt32 = 0xf0f1f3) -> NSTextField {
        let field = NSTextField(labelWithString: text)
        style(field, size: size, weight: weight, tint: tint)
        return field
    }

    private func note(_ text: String) -> NSTextField {
        let field = NSTextField(wrappingLabelWithString: text)
        style(field, size: 12, tint: 0xaeb3bf)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }

    private func icon(_ name: String, size: CGFloat, tint: UInt32) -> NSImageView {
        let view = NSImageView()
        view.image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: size, weight: .medium))
        view.contentTintColor = color(tint)
        return view
    }

    private func sectionTitle(_ text: String, image: String) -> NSView {
        let symbol = icon(image, size: 15, tint: 0xff6970)
        symbol.widthAnchor.constraint(equalToConstant: 22).isActive = true
        return row([symbol, label(text, size: 17, weight: .semibold), spacer()], spacing: 7)
    }

    private func configure(_ button: NSButton, _ title: String, action: Selector, primary: Bool = false) {
        button.title = title
        button.target = self
        button.action = action
        button.bezelStyle = .rounded
        button.controlSize = .regular
        if primary { button.bezelColor = color(0xbc2932) }
        button.setContentHuggingPriority(.required, for: .horizontal)
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
    }

    private func configure(_ popup: NSPopUpButton, title: String, action: Selector) {
        popup.target = self
        popup.action = action
        popup.setAccessibilityLabel(title)
        popup.cell?.lineBreakMode = .byTruncatingTail
        popup.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    }

    private func button(_ title: String, action: Selector) -> NSButton {
        let button = NSButton()
        configure(button, title, action: action)
        return button
    }

    private func row(_ views: [NSView], spacing: CGFloat) -> NSStackView {
        let stack = NSStackView(views: views)
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.distribution = .fill
        stack.spacing = spacing
        return stack
    }

    private func column(_ views: [NSView], spacing: CGFloat) -> NSStackView {
        let stack = NSStackView(views: views)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.distribution = .fill
        stack.spacing = spacing
        stack.detachesHiddenViews = true
        NSLayoutConstraint.activate(views.map { $0.widthAnchor.constraint(equalTo: stack.widthAnchor) })
        return stack
    }

    private func panel(_ views: [NSView], spacing: CGFloat, margin: CGFloat) -> NSView {
        let result = NSView()
        result.wantsLayer = true
        result.layer?.backgroundColor = color(0x22252b).cgColor
        result.layer?.borderColor = color(0x393d46).cgColor
        result.layer?.borderWidth = 1
        result.layer?.cornerRadius = 9
        let content = column(views, spacing: spacing)
        result.addSubview(content)
        content.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: result.leadingAnchor, constant: margin),
            content.trailingAnchor.constraint(equalTo: result.trailingAnchor, constant: -margin),
            content.topAnchor.constraint(equalTo: result.topAnchor, constant: margin),
            content.bottomAnchor.constraint(lessThanOrEqualTo: result.bottomAnchor, constant: -margin)
        ])
        // Keep panels compact unless an adjacent panel requires extra height.
        let fit = content.bottomAnchor.constraint(equalTo: result.bottomAnchor, constant: -margin)
        fit.priority = .defaultLow
        fit.isActive = true
        return result
    }

    private func divider() -> NSView {
        let line = NSView()
        line.wantsLayer = true
        line.layer?.backgroundColor = color(0x393d46).cgColor
        line.heightAnchor.constraint(equalToConstant: 1).isActive = true
        return line
    }

    private func spacer() -> NSView { NSView() }
}
