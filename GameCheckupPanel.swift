import Cocoa

final class GameCheckupPanelViewController:NSViewController,NSTableViewDataSource,NSTableViewDelegate {
    var onClose:(()->Void)?
    private var report:GameCheckupReport?
    private var pendingProject:GameProject?
    private let scriptsReady:Bool
    private let locate:(GameCheckupIssue)->Void
    private let table = NSTableView()
    private let detailTitle = NSTextField(wrappingLabelWithString:"")
    private let detailPath = NSTextField(wrappingLabelWithString:"")
    private let detailMessage = NSTextField(wrappingLabelWithString:"")
    private let resultCount = NSTextField(labelWithString:"")
    private var filterIndex = 0
    private var locateButton:GameButton!
    private var shown:[GameCheckupIssue] = []

    init(project:GameProject,scriptsReady:Bool,onLocate:@escaping(GameCheckupIssue)->Void) {
        pendingProject = project; self.scriptsReady = scriptsReady; locate = onLocate
        super.init(nibName:nil,bundle:nil); preferredContentSize = NSSize(width:940,height:630)
    }
    required init?(coder:NSCoder) { fatalError() }

    override func loadView() {
        view = NSView(); view.appearance = NSAppearance(named:.darkAqua); view.wantsLayer = true
        view.layer?.backgroundColor = NSColor(calibratedWhite:0.105,alpha:1).cgColor
        let title = NSTextField(labelWithString:"Game Checkup"); title.font = .systemFont(ofSize:24,weight:.semibold)
        let subtitle = NSTextField(wrappingLabelWithString:"Catch setup mistakes before play-testing. Nothing in your project is changed.")
        subtitle.font = .systemFont(ofSize:13); subtitle.textColor = .secondaryLabelColor
        let filter = GamePopup(["All findings","Errors","Warnings","Tips"]) { [weak self] index in self?.showFilter(index) }
        filter.setAccessibilityLabel("Filter game checkup findings")
        resultCount.font = .systemFont(ofSize:12); resultCount.textColor = .secondaryLabelColor
        let filters = gameRow([filter,resultCount]); filters.spacing = 12

        for (id,caption,width) in [("severity","Status",80.0),("title","Finding",235.0),("location","Level / object",155.0)] {
            let column = NSTableColumn(identifier:NSUserInterfaceItemIdentifier(id)); column.title = caption
            column.width = width; column.minWidth = id == "severity" ? 65 : 96; table.addTableColumn(column)
        }
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.rowHeight = 28; table.usesAlternatingRowBackgroundColors = true
        table.dataSource = self; table.delegate = self; table.target = self; table.doubleAction = #selector(locateSelected)
        table.setAccessibilityLabel("Game checkup findings")
        let results = NSScrollView(); results.documentView = table; results.hasVerticalScroller = true; results.hasHorizontalScroller = true; results.borderType = .bezelBorder

        detailTitle.font = .systemFont(ofSize:18,weight:.semibold)
        detailPath.font = .systemFont(ofSize:12,weight:.semibold); detailPath.textColor = .secondaryLabelColor
        detailMessage.font = .systemFont(ofSize:14); detailMessage.isSelectable = true
        for label in [detailTitle,detailPath,detailMessage] { label.lineBreakMode = .byWordWrapping }
        let details = GameScroll(); details.borderType = .bezelBorder; details.drawsBackground = true; details.backgroundColor = NSColor(calibratedWhite:0.075,alpha:1)
        details.add(detailTitle,fill:true); details.add(detailPath,fill:true); details.add(detailMessage,fill:true)
        let note = NSTextField(wrappingLabelWithString:"This is a setup check, not a play-test. It doesn't execute scripts or decode audio. Use Play to confirm that your game plays as intended.")
        note.font = .systemFont(ofSize:12); note.textColor = .secondaryLabelColor
        let done = GameButton("Done") { [weak self] in self?.close() }; done.keyEquivalent = "\u{1b}"
        locateButton = GameButton("Go to finding") { [weak self] in self?.locateSelected() }
        let spacer = NSView(); spacer.setContentHuggingPriority(.defaultLow,for:.horizontal)
        let footer = gameRow([spacer,done,locateButton]); footer.spacing = 10
        for child in [title,subtitle,filters,results,details,note,footer] { view.addSubview(child); child.translatesAutoresizingMaskIntoConstraints = false }
        NSLayoutConstraint.activate([
            title.leadingAnchor.constraint(equalTo:view.leadingAnchor,constant:24),title.topAnchor.constraint(equalTo:view.topAnchor,constant:22),
            subtitle.leadingAnchor.constraint(equalTo:title.leadingAnchor),subtitle.trailingAnchor.constraint(equalTo:view.trailingAnchor,constant:-24),subtitle.topAnchor.constraint(equalTo:title.bottomAnchor,constant:8),
            filters.leadingAnchor.constraint(equalTo:title.leadingAnchor),filters.trailingAnchor.constraint(lessThanOrEqualTo:subtitle.trailingAnchor),filters.topAnchor.constraint(equalTo:subtitle.bottomAnchor,constant:16),
            results.leadingAnchor.constraint(equalTo:title.leadingAnchor),results.topAnchor.constraint(equalTo:filters.bottomAnchor,constant:12),results.bottomAnchor.constraint(equalTo:note.topAnchor,constant:-14),results.widthAnchor.constraint(equalTo:view.widthAnchor,multiplier:0.56),
            details.leadingAnchor.constraint(equalTo:results.trailingAnchor,constant:14),details.trailingAnchor.constraint(equalTo:subtitle.trailingAnchor),details.topAnchor.constraint(equalTo:results.topAnchor),details.bottomAnchor.constraint(equalTo:results.bottomAnchor),
            note.leadingAnchor.constraint(equalTo:title.leadingAnchor),note.trailingAnchor.constraint(equalTo:subtitle.trailingAnchor),note.bottomAnchor.constraint(equalTo:footer.topAnchor,constant:-12),
            footer.leadingAnchor.constraint(equalTo:title.leadingAnchor),footer.trailingAnchor.constraint(equalTo:subtitle.trailingAnchor),footer.bottomAnchor.constraint(equalTo:view.bottomAnchor,constant:-18),footer.heightAnchor.constraint(equalToConstant:32)
        ])
        showFilter(0)
        if let snapshot = pendingProject {
            pendingProject = nil
            DispatchQueue.global(qos:.userInitiated).async { [weak self,scriptsReady] in
                let finished = GameCheckup.inspect(snapshot,scriptsReady:scriptsReady)
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    self.report = finished
                    subtitle.stringValue = "Reviewed \(finished.levelCount) \(finished.levelCount == 1 ? "level" : "levels") and \(finished.objectCount) \(finished.objectCount == 1 ? "object" : "objects"). Nothing in your project was changed."
                    self.showFilter(self.filterIndex)
                }
            }
        }
    }

    override func viewDidAppear() {
        super.viewDidAppear(); view.window?.contentMinSize = NSSize(width:800,height:500); view.window?.makeFirstResponder(table)
    }
    func numberOfRows(in tableView:NSTableView)->Int { shown.count }
    func tableView(_ tableView:NSTableView,viewFor column:NSTableColumn?,row:Int)->NSView? {
        guard shown.indices.contains(row),let column else { return nil }
        let item = shown[row]
        let label = NSTextField(labelWithString:column.identifier.rawValue == "severity" ? item.severity.title : column.identifier.rawValue == "title" ? item.title : item.location)
        label.lineBreakMode = .byTruncatingTail; label.font = .systemFont(ofSize:12,weight:column.identifier.rawValue == "severity" ? .semibold : .regular)
        if column.identifier.rawValue == "severity" { label.textColor = item.severity == .error ? .systemRed : item.severity == .warning ? .systemOrange : .secondaryLabelColor }
        return label
    }
    func tableViewSelectionDidChange(_ notification:Notification) { updateDetails() }

    private func showFilter(_ index:Int) {
        filterIndex = index
        guard let report else { resultCount.stringValue = "Checking project…"; updateDetails(); return }
        shown = index == 0 ? report.issues : report.issues.filter { $0.severity.rawValue == index-1 }
        let extra = report.omittedCount > 0 ? " · \(report.omittedCount) beyond report limit" : ""
        resultCount.stringValue = "\(shown.count) \(shown.count == 1 ? "finding" : "findings")"+extra
        table.reloadData()
        if !shown.isEmpty { table.selectRowIndexes(IndexSet(integer:0),byExtendingSelection:false) }
        else { table.deselectAll(nil) }
        updateDetails()
    }
    private func updateDetails() {
        guard let report else {
            locateButton?.isEnabled = false
            detailTitle.stringValue = "Checking your game…"; detailPath.stringValue = ""
            detailMessage.stringValue = "You can close this panel without making changes."
            return
        }
        let selected = shown.indices.contains(table.selectedRow) ? shown[table.selectedRow] : nil
        locateButton?.isEnabled = selected != nil
        detailTitle.stringValue = selected?.title ?? (report.issues.isEmpty ? "No setup issues found" : "No findings in this filter")
        detailPath.stringValue = selected.map { $0.severity.title + " · " + $0.location } ?? ""
        detailMessage.stringValue = selected?.detail ?? (report.issues.isEmpty ? "Try a run in Play to check movement, controls and level transitions." : "Choose All findings to see the full report.")
    }
    @objc private func locateSelected() {
        guard shown.indices.contains(table.selectedRow),view.window != nil else { return }
        let item = shown[table.selectedRow]
        close(); locate(item)
    }
    private func close() {
        if let onClose { onClose() }
        else if let window = view.window { if let parent = window.sheetParent { parent.endSheet(window) }; window.close() }
    }

    #if GAME_CHECKUP_PANEL_CHECKS
    func checkFilter(_ index:Int) { showFilter(index) }
    func checkLocate() { locateSelected() }
    var checkIssueCount:Int { shown.count }
    var checkDetailTitle:String { detailTitle.stringValue }
    var checkCanLocate:Bool { locateButton.isEnabled }
    var checkIsReady:Bool { report != nil }
    #endif
}
