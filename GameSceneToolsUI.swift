import Cocoa

/// Scene management edits an isolated draft. Applying is a single editor undo
/// transaction; merely selecting a row or cancelling never changes the game.
final class GameLevelManagerViewController: NSViewController, NSTableViewDataSource, NSTableViewDelegate {
    private var draft: GameProject
    private let commit: (GameProject) throws -> Void
    private let table = NSTableView()
    private let name = NSTextField()
    private let details = NSTextField(wrappingLabelWithString:"")
    private let status = NSTextField(wrappingLabelWithString:"")
    private var chosen: UUID?
    private var restoringSelection = false

    init(project:GameProject,onCommit:@escaping (GameProject)throws->Void) {
        draft = project; GameLevelEditing.sync(&draft); chosen = draft.activeSceneID; commit = onCommit
        super.init(nibName:nil,bundle:nil)
    }
    required init?(coder:NSCoder) { fatalError() }
    override func loadView() {
        view = NSView(frame:NSRect(x:0,y:0,width:820,height:540)); view.appearance = NSAppearance(named:.darkAqua)
        view.wantsLayer = true; view.layer?.backgroundColor = NSColor(calibratedWhite:0.11,alpha:1).cgColor
        let title = NSTextField(labelWithString:"Levels & scenes"); title.font = .systemFont(ofSize:22,weight:.semibold)
        let subtitle = NSTextField(wrappingLabelWithString:"Build separate levels in one game. All levels share your sprites, models and code.")
        subtitle.textColor = .secondaryLabelColor
        let column = NSTableColumn(identifier:.init("level")); column.width = 300; table.addTableColumn(column)
        table.headerView = nil; table.rowHeight = 44; table.dataSource = self; table.delegate = self
        let scroll = NSScrollView(); scroll.documentView = table; scroll.hasVerticalScroller = true
        name.target = self; name.action = #selector(rename); name.placeholderString = "Level name"
        details.textColor = .secondaryLabelColor
        let help = NSTextField(wrappingLabelWithString:"An empty level starts with no objects. Duplicate a level to copy its layout and node behaviours. Switching levels keeps the current level's work. Deleting a level does not delete its shared asset files.")
        help.textColor = .secondaryLabelColor
        let inspector = NSStackView(views:[gameLabel("LEVEL NAME",strong:true),name,GameButton("Rename level") { [weak self] in self?.rename() },details,help])
        inspector.orientation = .vertical; inspector.alignment = .leading; inspector.spacing = 14
        for child in [name,details,help] { child.widthAnchor.constraint(equalTo:inspector.widthAnchor).isActive = true }
        let actions = gameRow([GameButton("＋ New empty level") { [weak self] in self?.newLevel() },GameButton("Duplicate") { [weak self] in self?.duplicate() },GameButton("Delete") { [weak self] in self?.delete() }])
        let cancel = GameButton("Cancel") { [weak self] in self?.dismiss() }; cancel.keyEquivalent = "\u{1b}"
        let apply = GameButton("Open selected level") { [weak self] in self?.apply() }; apply.keyEquivalent = "\r"
        let spacer = NSView(); spacer.setContentHuggingPriority(.defaultLow,for:.horizontal)
        let footer = gameRow([status,spacer,cancel,apply]); status.textColor = .secondaryLabelColor; status.font = .systemFont(ofSize:11)
        for child in [title,subtitle,scroll,inspector,actions,footer] { view.addSubview(child); child.translatesAutoresizingMaskIntoConstraints = false }
        NSLayoutConstraint.activate([
            title.leadingAnchor.constraint(equalTo:view.leadingAnchor,constant:20),title.topAnchor.constraint(equalTo:view.topAnchor,constant:20),
            subtitle.leadingAnchor.constraint(equalTo:title.leadingAnchor),subtitle.trailingAnchor.constraint(equalTo:view.trailingAnchor,constant:-20),subtitle.topAnchor.constraint(equalTo:title.bottomAnchor,constant:8),
            scroll.leadingAnchor.constraint(equalTo:title.leadingAnchor),scroll.topAnchor.constraint(equalTo:subtitle.bottomAnchor,constant:20),scroll.widthAnchor.constraint(equalTo:view.widthAnchor,multiplier:0.48),scroll.bottomAnchor.constraint(equalTo:actions.topAnchor,constant:-12),
            inspector.leadingAnchor.constraint(equalTo:scroll.trailingAnchor,constant:22),inspector.trailingAnchor.constraint(equalTo:view.trailingAnchor,constant:-20),inspector.topAnchor.constraint(equalTo:scroll.topAnchor),inspector.bottomAnchor.constraint(lessThanOrEqualTo:footer.topAnchor,constant:-20),
            actions.leadingAnchor.constraint(equalTo:scroll.leadingAnchor),actions.bottomAnchor.constraint(equalTo:footer.topAnchor,constant:-20),
            footer.leadingAnchor.constraint(equalTo:title.leadingAnchor),footer.trailingAnchor.constraint(equalTo:view.trailingAnchor,constant:-20),footer.bottomAnchor.constraint(equalTo:view.bottomAnchor,constant:-18),footer.heightAnchor.constraint(greaterThanOrEqualToConstant:28)
        ])
        refresh()
    }
    override func viewDidAppear() {
        super.viewDidAppear()
        guard let window = view.window else { return }
        window.contentMinSize = NSSize(width:820,height:540)
        let current = window.contentView?.bounds.size ?? .zero
        window.setContentSize(NSSize(width:max(820,current.width),height:max(540,current.height)))
    }
    func numberOfRows(in tableView:NSTableView)->Int { draft.scenes?.count ?? 0 }
    func tableView(_ tableView:NSTableView,viewFor tableColumn:NSTableColumn?,row:Int)->NSView? {
        guard let levels = draft.scenes, levels.indices.contains(row) else { return nil }
        let level = levels[row]
        let label = NSTextField(labelWithString:"\(level.id == draft.activeSceneID ? "◉" : "◇")  \(level.name)\n    \(level.objects.count) objects")
        label.font = .systemFont(ofSize:12); label.lineBreakMode = .byTruncatingTail; return label
    }
    func tableViewSelectionDidChange(_ notification:Notification) {
        guard !restoringSelection, let levels = draft.scenes, levels.indices.contains(table.selectedRow) else { return }
        let next = levels[table.selectedRow].id
        guard next != chosen else { return }
        do { try commitPendingName(); chosen = next; inspect() }
        catch {
            status.stringValue = error.localizedDescription
            if let previous = levels.firstIndex(where:{ $0.id == chosen }) {
                restoringSelection = true; table.selectRowIndexes(IndexSet(integer:previous),byExtendingSelection:false); restoringSelection = false
            }
        }
    }
    private func refresh() {
        restoringSelection = true
        table.reloadData()
        if let index = draft.scenes?.firstIndex(where:{ $0.id == chosen }) { table.selectRowIndexes(IndexSet(integer:index),byExtendingSelection:false) }
        restoringSelection = false
        inspect()
    }
    private func inspect() {
        guard let level = draft.scenes?.first(where:{ $0.id == chosen }) else { return }
        name.stringValue = level.name
        details.stringValue = "\(draft.dimension.rawValue) level · \(level.objects.count) objects\n\(level.objects.reduce(0) { $0+$1.rules.count }) node events\n\(draft.assets.count) shared assets"
    }
    private func commitPendingName() throws {
        guard let chosen, let level = draft.scenes?.first(where:{ $0.id == chosen }) else { return }
        let value = name.currentEditor()?.string ?? name.stringValue
        if value.trimmingCharacters(in:.whitespacesAndNewlines) != level.name {
            try GameLevelEditing.rename(in:&draft,id:chosen,name:value)
            if let row = draft.scenes?.firstIndex(where:{ $0.id == chosen }) {
                table.reloadData(forRowIndexes:IndexSet(integer:row),columnIndexes:IndexSet(integer:0))
            }
        }
    }
    @objc private func rename() { perform { } }
    private func newLevel() { perform { chosen = try GameLevelEditing.add(to:&draft,name:"Level \((draft.scenes?.count ?? 0)+1)") } }
    private func duplicate() { perform { guard let chosen else { return }; self.chosen = try GameLevelEditing.duplicate(in:&draft,id:chosen) } }
    private func delete() {
        guard let chosen, let level = draft.scenes?.first(where:{ $0.id == chosen }) else { return }
        let alert = NSAlert(); alert.messageText = "Delete \(level.name)?"; alert.informativeText = "This removes the level and its objects from this draft. Cancel the manager to discard draft changes, or use Undo after applying. Shared assets are kept."
        alert.addButton(withTitle:"Delete level"); alert.addButton(withTitle:"Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        perform(saveName:false) { try GameLevelEditing.remove(in:&draft,id:chosen); self.chosen = draft.activeSceneID }
    }
    private func perform(saveName:Bool = true,_ action:()throws->Void) {
        do { if saveName { try commitPendingName() }; try action(); status.stringValue = "Draft changed · Apply to keep these changes."; refresh() }
        catch { status.stringValue = error.localizedDescription }
    }
    private func apply() {
        view.window?.makeFirstResponder(nil)
        do {
            guard let chosen else { return }
            try commitPendingName()
            try GameLevelEditing.switchLevel(in:&draft,to:chosen); try commit(draft); dismiss()
        }
        catch { status.stringValue = error.localizedDescription }
    }
    private func dismiss() { guard let window = view.window else { return }; if let parent = window.sheetParent { parent.endSheet(window) }; window.close() }
    #if GAME_SCENE_TOOLS_CHECKS
    func checkLevelDraft() throws {
        let original = draft
        newLevel(); precondition(draft.scenes!.count == original.scenes!.count+1)
        name.stringValue = "Second level"; rename(); precondition(draft.scenes!.last!.name == "Second level")
        duplicate(); precondition(draft.scenes!.count == original.scenes!.count+2)
        precondition(draft.scenes!.last!.name == "Second level copy")
        apply()
    }
    func checkPendingLevelNames() throws {
        let first = chosen!
        name.stringValue = "Renamed before add"
        newLevel()
        precondition(draft.scenes!.first(where:{ $0.id == first })!.name == "Renamed before add","Creating a level must preserve the previous name draft")
        let second = chosen!
        name.stringValue = "Renamed before switch"
        table.selectRowIndexes(IndexSet(integer:0),byExtendingSelection:false)
        precondition(chosen == first && draft.scenes!.first(where:{ $0.id == second })!.name == "Renamed before switch","Selecting another level must preserve the current name draft")
        name.stringValue = " "
        table.selectRowIndexes(IndexSet(integer:1),byExtendingSelection:false)
        precondition(chosen == first && table.selectedRow == 0 && !status.stringValue.isEmpty,"Invalid names must keep their draft and selection for correction")
        name.stringValue = "Corrected name"
        table.selectRowIndexes(IndexSet(integer:1),byExtendingSelection:false)
        precondition(chosen == second && draft.scenes!.first(where:{ $0.id == first })!.name == "Corrected name")
    }
    func checkCancel() { dismiss() }
    #endif
}

/// Original, local starter artwork. Pixel buffers make the same PNG portable to
/// both game exporters without relying on system fonts or downloaded images.
enum GameSpriteLibrary {
    static func make(_ kind:GameBuiltInSprite,dimension:GameDimension) throws -> (asset:GameAsset,object:GameObject) {
        let pixels = raster(kind)
        let asset = GameAsset(path:"sprites/"+UUID().uuidString+"/"+kind.rawValue.replacingOccurrences(of:" ",with:"-")+".png",data:try pixels.png())
        var object = GameObject(name:kind.rawValue,kind:.sprite,size:kind == .tree ? 4 : kind == .player ? 2 : 1,imageID:asset.id)
        object.scaleX = Double(kind == .player ? 32 : pixels.width)/Double(pixels.height)
        // The editor grid and standard floor top are at -0.5. Sprite planes are
        // centre-anchored, so placing their centre at zero buries tall artwork.
        if dimension == .threeD { object.y = object.size*object.scaleY/2-0.5 }
        if kind == .player {
            object.spriteSheet = GameSpriteSheet(columns:4,rows:1,frames:4,fps:8)
            let movement = GameAction(kind:.keyboard,value:4), condition = GameAction(kind:.ifKey,text:"movement"), animate = GameAction(kind:.spriteAnimation,value:1), stop = GameAction(kind:.stopAnimation,value:1)
            var rule = GameRule(actions:[movement,condition,animate,stop])
            rule.graph = GameGraph(wires:[.init(from:rule.id,to:movement.id),.init(from:movement.id,to:condition.id),.init(from:condition.id,port:.yes,to:animate.id),.init(from:condition.id,port:.no,to:stop.id)],positions:[.init(id:rule.id,x:30,y:100),.init(id:movement.id,x:300,y:100),.init(id:condition.id,x:570,y:100),.init(id:animate.id,x:840,y:35),.init(id:stop.id,x:840,y:190)])
            object.rules = [rule]
        }
        return (asset,object)
    }

    /// A character preview must show the same single frame as the runtime,
    /// rather than stretching its complete four-frame texture sheet onscreen.
    static func preview(_ kind:GameBuiltInSprite,frame:Int = 0) -> GamePixelRaster {
        let sheet = raster(kind)
        guard kind == .player else { return sheet }
        return sheet.cropped(x:((frame%4)+4)%4*32,y:0,width:32,height:32) ?? sheet
    }

    static func raster(_ kind:GameBuiltInSprite) -> GamePixelRaster {
        var image = GamePixelRaster(width:kind == .player ? 128 : kind == .cloud ? 64 : kind == .tree ? 48 : 32,height:kind == .tree ? 64 : 32)
        switch kind {
        case .player:
            for frame in 0..<4 {
                let x = frame*32, shift = [0,2,0,-2][frame]
                image.rect(x+10,3,12,9,"#C88962"); image.rect(x+9,2,14,4,"#302D43"); image.rect(x+9,5,3,5,"#302D43")
                image.rect(x+19,7,2,2,"#201F2C"); image.rect(x+19,11,4,2,"#C88962")
                image.rect(x+10,13,12,10,"#4485D9"); image.rect(x+8,14,3,9,"#E3A075"); image.rect(x+22,14,3,9,"#C88962")
                image.rect(x+11,23,4,6+max(0,shift),"#263753"); image.rect(x+18,23,4,6+max(0,-shift),"#263753")
                image.rect(x+9+shift,28,7,3,"#31303C"); image.rect(x+17-shift,28,7,3,"#31303C")
            }
        case .coin:
            image.ellipse(3,2,25,28,"#8E591E"); image.ellipse(3,2,22,28,"#EDAB24"); image.ellipse(6,5,16,22,"#FFDD63"); image.rect(12,8,4,15,"#D39420"); image.rect(8,6,2,5,"#FFF0A2")
        case .crate:
            image.rect(2,2,28,28,"#59402E"); image.rect(4,4,24,24,"#A97542")
            for x in [5,12,19] { image.rect(x,5,5,22,"#BB8B51") }
            for i in 0..<22 { image.rect(5+i,5+i,3,3,"#E0B16B") }
            image.rect(3,3,26,3,"#D29E5D"); image.rect(3,26,26,3,"#D29E5D")
            for x in [5,25] { for y in [5,25] { image.rect(x,y,2,2,"#49372B") } }
        case .grass:
            image.rect(0,8,32,24,"#76513A"); image.rect(0,7,32,6,"#488C43")
            for x in stride(from:0,to:32,by:4) { image.rect(x,3+(x%3),2,8,"#68B454"); image.rect(x+2,8,2,4,"#8BC66B") }
            for (x,y) in [(3,17),(14,14),(24,23),(6,28),(19,28),(29,15)] { image.rect(x,y,3,2,"#A7744F") }
        case .tree:
            image.rect(21,28,8,35,"#79543D"); image.rect(21,36,3,27,"#A4734B"); image.rect(16,60,18,4,"#79543D")
            image.ellipse(8,14,32,30,"#28664A"); image.ellipse(3,11,27,25,"#327F50"); image.ellipse(17,5,27,28,"#439958"); image.ellipse(11,0,26,24,"#63AF65"); image.ellipse(6,15,18,15,"#68B86B")
            image.rect(21,39,4,7,"#79543D"); image.rect(26,34,7,4,"#79543D")
        case .leaves:
            image.rect(14,16,3,16,"#6C6840"); image.ellipse(4,8,12,18,"#4D9D61"); image.ellipse(15,4,13,20,"#77BC6D"); image.ellipse(1,18,15,10,"#68AD62"); image.rect(13,11,2,15,"#A4CF86")
        case .cloud:
            image.ellipse(4,14,55,16,"#B1C2DF"); image.ellipse(8,8,20,20,"#E4EAF5"); image.ellipse(23,2,24,26,"#F4F6FA"); image.ellipse(39,11,20,17,"#E4EAF5"); image.rect(12,19,39,7,"#E4EAF5")
        }
        return image
    }
}

struct GamePixelRaster: Equatable {
    var width:Int, height:Int, bytes:[UInt8]
    init(width:Int,height:Int) { self.width = width; self.height = height; bytes = [UInt8](repeating:0,count:width*height*4) }
    mutating func pixel(_ x:Int,_ y:Int,_ colour:String?) {
        guard (0..<width).contains(x), (0..<height).contains(y) else { return }
        let rgb = colour.flatMap { UInt32($0.dropFirst(),radix:16) } ?? 0, index = (y*width+x)*4
        bytes[index] = UInt8((rgb>>16)&255); bytes[index+1] = UInt8((rgb>>8)&255); bytes[index+2] = UInt8(rgb&255); bytes[index+3] = colour == nil ? 0 : 255
    }
    mutating func rect(_ x:Int,_ y:Int,_ w:Int,_ h:Int,_ colour:String) {
        guard w > 0, h > 0 else { return }
        let left = min(width,max(0,x)), right = min(width,max(0,x+w)), top = min(height,max(0,y)), bottom = min(height,max(0,y+h))
        guard left < right, top < bottom else { return }
        for py in top..<bottom { for px in left..<right { pixel(px,py,colour) } }
    }
    mutating func ellipse(_ x:Int,_ y:Int,_ w:Int,_ h:Int,_ colour:String) {
        guard w > 0, h > 0 else { return }
        let left = min(width,max(0,x)), right = min(width,max(0,x+w)), top = min(height,max(0,y)), bottom = min(height,max(0,y+h))
        guard left < right, top < bottom else { return }
        for py in top..<bottom { for px in left..<right { let dx = (Double(px-x)+0.5)/Double(w)*2-1, dy = (Double(py-y)+0.5)/Double(h)*2-1; if dx*dx+dy*dy <= 1 { pixel(px,py,colour) } } }
    }
    func image() -> NSImage? {
        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:width,pixelsHigh:height,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:width*4,bitsPerPixel:32), let data = bitmap.bitmapData else { return nil }
        bytes.withUnsafeBufferPointer { if let source = $0.baseAddress { data.update(from:source,count:bytes.count) } }
        let image = NSImage(size:NSSize(width:width,height:height)); image.addRepresentation(bitmap); return image
    }
    func cropped(x:Int,y:Int,width:Int,height:Int) -> Self? {
        guard x >= 0, y >= 0, width > 0, height > 0,
              width <= self.width, height <= self.height,
              x <= self.width-width, y <= self.height-height else { return nil }
        var result = Self(width:width,height:height)
        for row in 0..<height {
            let source = ((y+row)*self.width+x)*4, destination = row*width*4
            result.bytes.replaceSubrange(destination..<destination+width*4,with:bytes[source..<source+width*4])
        }
        return result
    }
    func png() throws -> Data {
        guard let image = image(), let bitmap = image.representations.first as? NSBitmapImageRep, let data = bitmap.representation(using:.png,properties:[:]) else { throw GameProjectError.invalid("Could not create the sprite image.") }
        return data
    }
}

/// A compact native sprite workshop: useful local starter assets and a real
/// transparent pixel canvas, not a static thumbnail picker pretending to paint.
final class GameSpriteLibraryViewController: NSViewController {
    private let dimension:GameDimension
    private let commit:(GameAsset,GameObject)throws->Void
    private var kind:GameBuiltInSprite = .player
    private var drawing = false
    private let canvas = GameSpritePixelView()
    private let name = NSTextField(string:"My sprite")
    private let status = NSTextField(wrappingLabelWithString:"")
    private let help = NSTextField(wrappingLabelWithString:"")
    private let tools = NSStackView()
    private var tabs:NSSegmentedControl!
    private var library:GamePopup!
    private var sizePicker:GamePopup!
    private var brush:NSButton!
    private var undo:GameButton!, redo:GameButton!
    private var previewButton:GameButton!
    private var previewTimer:Timer?
    private var previewFrame = 0
    private var drawingControls:[NSView] = []
    private var pixelColour = "#70A9EC"
    private var drawRaster = GamePixelRaster(width:32,height:32)
    private var history:[GamePixelRaster] = [], future:[GamePixelRaster] = []

    init(dimension:GameDimension,onCommit:@escaping (GameAsset,GameObject)throws->Void) { self.dimension = dimension; commit = onCommit; super.init(nibName:nil,bundle:nil) }
    required init?(coder:NSCoder) { fatalError() }
    deinit { previewTimer?.invalidate() }
    override func loadView() {
        view = NSView(frame:NSRect(x:0,y:0,width:860,height:650)); view.appearance = NSAppearance(named:.darkAqua)
        view.wantsLayer = true; view.layer?.backgroundColor = NSColor(calibratedWhite:0.11,alpha:1).cgColor
        let title = NSTextField(labelWithString:"Sprite Studio"); title.font = .systemFont(ofSize:22,weight:.semibold)
        let subtitle = gameLabel("Original starter sprites, or draw your own transparent pixel art.")
        tabs = NSSegmentedControl(labels:["Sprite library","Draw a sprite"],trackingMode:.selectOne,target:self,action:#selector(changeTab)); tabs.selectedSegment = 0
        library = GamePopup(GameBuiltInSprite.allCases.map(\.rawValue)) { [weak self] index in guard let self else { return }; self.kind = GameBuiltInSprite.allCases[index]; self.refresh() }
        previewButton = GameButton("▶ Preview walk") { [weak self] in self?.togglePreview() }
        sizePicker = GamePopup(["16 × 16","32 × 32","64 × 64"],selected:1) { [weak self] index in self?.resizeCanvas([16,32,64][index]) }
        brush = NSButton(checkboxWithTitle:"Eraser",target:self,action:#selector(changeBrush))
        let well = GameColourWell(NSColor(srgbRed:0.44,green:0.66,blue:0.93,alpha:1)) { [weak self] colour in self?.pixelColour = colour; self?.canvas.colour = colour }
        undo = GameButton("Undo stroke") { [weak self] in self?.undoStroke() }; redo = GameButton("Redo") { [weak self] in self?.redoStroke() }
        let clear = GameButton("Clear") { [weak self] in self?.clearCanvas() }
        tools.orientation = .vertical; tools.alignment = .leading; tools.spacing = 12
        help.font = .systemFont(ofSize:12); help.textColor = .secondaryLabelColor
        let nameLabel = gameLabel("NAME",strong:true), canvasLabel = gameLabel("PIXEL CANVAS",strong:true)
        let brushRow = gameRow([well,brush]), historyRow = gameRow([undo,redo,clear])
        drawingControls = [nameLabel,name,canvasLabel,sizePicker,brushRow,historyRow]
        for item in [gameLabel("SPRITE",strong:true),library,previewButton,nameLabel,name,canvasLabel,sizePicker,brushRow,historyRow,help] as [NSView] { tools.addArrangedSubview(item) }
        for item in [library!,name,sizePicker!,help] as [NSView] { item.widthAnchor.constraint(equalTo:tools.widthAnchor).isActive = true }
        canvas.colour = pixelColour
        canvas.began = { [weak self] in self?.rememberRaster() }
        canvas.changed = { [weak self] image in self?.drawRaster = image; self?.updateUndo() }
        let cancel = GameButton("Cancel") { [weak self] in self?.dismiss() }; cancel.keyEquivalent = "\u{1b}"
        let add = GameButton("Add sprite to scene") { [weak self] in self?.apply() }; add.keyEquivalent = "\r"
        let spacer = NSView(); spacer.setContentHuggingPriority(.defaultLow,for:.horizontal)
        status.font = .systemFont(ofSize:11); status.textColor = .secondaryLabelColor
        let footer = gameRow([status,spacer,cancel,add])
        for item in [title,subtitle,tabs!,canvas,tools,footer] as [NSView] { view.addSubview(item); item.translatesAutoresizingMaskIntoConstraints = false }
        NSLayoutConstraint.activate([
            title.leadingAnchor.constraint(equalTo:view.leadingAnchor,constant:20),title.topAnchor.constraint(equalTo:view.topAnchor,constant:20),
            subtitle.leadingAnchor.constraint(equalTo:title.leadingAnchor),subtitle.topAnchor.constraint(equalTo:title.bottomAnchor,constant:6),
            tabs.trailingAnchor.constraint(equalTo:view.trailingAnchor,constant:-20),tabs.centerYAnchor.constraint(equalTo:title.centerYAnchor),
            canvas.leadingAnchor.constraint(equalTo:title.leadingAnchor),canvas.topAnchor.constraint(equalTo:subtitle.bottomAnchor,constant:24),canvas.bottomAnchor.constraint(equalTo:footer.topAnchor,constant:-20),canvas.trailingAnchor.constraint(equalTo:tools.leadingAnchor,constant:-20),
            tools.topAnchor.constraint(equalTo:canvas.topAnchor),tools.trailingAnchor.constraint(equalTo:view.trailingAnchor,constant:-20),tools.widthAnchor.constraint(equalToConstant:260),tools.bottomAnchor.constraint(lessThanOrEqualTo:canvas.bottomAnchor),
            footer.leadingAnchor.constraint(equalTo:title.leadingAnchor),footer.trailingAnchor.constraint(equalTo:view.trailingAnchor,constant:-20),footer.bottomAnchor.constraint(equalTo:view.bottomAnchor,constant:-18),footer.heightAnchor.constraint(greaterThanOrEqualToConstant:28)
        ])
        refresh()
    }
    override func viewDidAppear() {
        super.viewDidAppear()
        guard let window = view.window else { return }
        window.contentMinSize = NSSize(width:860,height:650)
        let current = window.contentView?.bounds.size ?? .zero
        window.setContentSize(NSSize(width:max(860,current.width),height:max(650,current.height)))
    }
    override func viewWillDisappear() { stopPreview(); super.viewWillDisappear() }
    @objc private func changeTab() { drawing = tabs.selectedSegment == 1; refresh() }
    @objc private func changeBrush() { canvas.erasing = brush.state == .on }
    private func refresh() {
        stopPreview()
        library.isEnabled = !drawing; sizePicker.isEnabled = drawing; name.isEnabled = drawing; brush.isEnabled = drawing
        drawingControls.forEach { $0.isHidden = !drawing }
        previewButton.isHidden = drawing || kind != .player
        canvas.editable = drawing; canvas.raster = drawing ? drawRaster : GameSpriteLibrary.preview(kind); canvas.needsDisplay = true
        help.stringValue = drawing ? "Click or drag pixels to paint. Eraser clears to transparency. One drag is one undo step; changing size resets the draft canvas. Add embeds the PNG in your game." : kind.detail+"\n\n\(kind == .player ? "Includes a four-frame walk sheet and connected movement/animation nodes." : "Add it, then use the Properties and node panels to add behaviours.")\nAll artwork is generated locally."
        status.stringValue = drawing ? "Transparent draft · \(drawRaster.width) × \(drawRaster.height) pixels" : "\(kind.rawValue) · \(dimension.rawValue) sprite"
        updateUndo()
    }
    private func stopPreview() { previewTimer?.invalidate(); previewTimer = nil; previewFrame = 0; previewButton?.title = "▶ Preview walk" }
    private func togglePreview() {
        guard !drawing, kind == .player else { return }
        if previewTimer != nil { stopPreview(); canvas.raster = GameSpriteLibrary.preview(kind); canvas.needsDisplay = true; return }
        previewButton.title = "■ Stop preview"
        previewTimer = Timer(timeInterval:1.0/8,repeats:true) { [weak self] _ in
            guard let self else { return }
            guard self.view.window?.isVisible == true else { self.stopPreview(); return }
            self.previewFrame = (self.previewFrame+1)%4
            self.canvas.raster = GameSpriteLibrary.preview(.player,frame:self.previewFrame); self.canvas.needsDisplay = true
        }
        RunLoop.main.add(previewTimer!,forMode:.common)
    }
    private func rememberRaster() {
        history.append(drawRaster)
        if history.count > 40 { history.removeFirst(history.count-40) }
        future.removeAll()
    }
    private func updateUndo() { undo?.isEnabled = drawing && !history.isEmpty; redo?.isEnabled = drawing && !future.isEmpty }
    private func resizeCanvas(_ size:Int) {
        guard size != drawRaster.width else { return }
        if drawRaster.bytes.contains(where:{ $0 != 0 }) {
            let alert = NSAlert(); alert.messageText = "Reset the pixel canvas?"; alert.informativeText = "A new canvas starts empty. You can Undo this reset while this window remains open."; alert.addButton(withTitle:"Reset canvas"); alert.addButton(withTitle:"Cancel")
            guard alert.runModal() == .alertFirstButtonReturn else { sizePicker.selectItem(at:[16,32,64].firstIndex(of:drawRaster.width) ?? 1); return }
        }
        rememberRaster(); drawRaster = GamePixelRaster(width:size,height:size); refresh()
    }
    private func clearCanvas() { guard drawing, drawRaster.bytes.contains(where:{ $0 != 0 }) else { return }; rememberRaster(); drawRaster = GamePixelRaster(width:drawRaster.width,height:drawRaster.height); refresh() }
    private func undoStroke() { guard drawing, let previous = history.popLast() else { return }; future.append(drawRaster); drawRaster = previous; sizePicker.selectItem(at:[16,32,64].firstIndex(of:drawRaster.width) ?? 1); refresh() }
    private func redoStroke() { guard drawing, let next = future.popLast() else { return }; history.append(drawRaster); drawRaster = next; sizePicker.selectItem(at:[16,32,64].firstIndex(of:drawRaster.width) ?? 1); refresh() }
    private func apply() {
        view.window?.makeFirstResponder(nil)
        do {
            if drawing {
                guard drawRaster.bytes.enumerated().contains(where:{ $0.offset%4 == 3 && $0.element != 0 }) else { throw GameProjectError.invalid("Draw at least one visible pixel before adding this sprite.") }
                let title = name.stringValue.trimmingCharacters(in:.whitespacesAndNewlines)
                guard !title.isEmpty, title.count <= 80 else { throw GameProjectError.invalid("Give your sprite a name of 1–80 characters.") }
                let asset = GameAsset(path:"sprites/"+UUID().uuidString+"/drawing.png",data:try drawRaster.png())
                var object = GameObject(name:title,kind:.sprite,size:2,imageID:asset.id)
                if dimension == .threeD { object.y = object.size*object.scaleY/2-0.5 }
                try commit(asset,object)
            } else { let result = try GameSpriteLibrary.make(kind,dimension:dimension); try commit(result.asset,result.object) }
            dismiss()
        } catch { status.stringValue = error.localizedDescription }
    }
    private func dismiss() { stopPreview(); guard let window = view.window else { return }; if let parent = window.sheetParent { parent.endSheet(window) }; window.close() }
    #if GAME_SCENE_TOOLS_CHECKS
    func checkPixelPainting() {
        drawing = true; tabs.selectedSegment = 1; refresh(); view.layoutSubtreeIfNeeded()
        let point = NSPoint(x:canvas.bounds.midX,y:canvas.bounds.midY)
        func event(_ type:NSEvent.EventType,_ p:NSPoint)->NSEvent { NSEvent.mouseEvent(with:type,location:canvas.convert(p,to:nil),modifierFlags:[],timestamp:0,windowNumber:view.window!.windowNumber,context:nil,eventNumber:1,clickCount:1,pressure:1)! }
        canvas.mouseDown(with:event(.leftMouseDown,point))
        canvas.mouseDragged(with:event(.leftMouseDragged,NSPoint(x:point.x+45,y:point.y+20)))
        canvas.mouseUp(with:event(.leftMouseUp,NSPoint(x:point.x+45,y:point.y+20)))
        let painted = drawRaster
        precondition(painted.bytes.contains { $0 != 0 } && history.count == 1,"One real mouse stroke should paint a continuous line and create one undo step")
        undoStroke(); precondition(drawRaster.bytes.allSatisfy { $0 == 0 })
        redoStroke(); precondition(drawRaster == painted)
        brush.state = .on; changeBrush()
        canvas.mouseDown(with:event(.leftMouseDown,point)); canvas.mouseUp(with:event(.leftMouseUp,point))
        precondition(drawRaster != painted,"Eraser must alter the painted pixels")
        undoStroke(); precondition(drawRaster == painted)
        name.stringValue = "Painted fixture"
    }
    func checkFramePreview() {
        drawing = false; tabs.selectedSegment = 0; kind = .player; refresh()
        precondition(canvas.raster.width == 32 && canvas.raster.height == 32,"Player preview must match one runtime frame, not the entire sprite sheet")
        let first = canvas.raster
        togglePreview(); precondition(previewTimer != nil)
        previewTimer?.fire()
        precondition(canvas.raster != first && previewFrame == 1,"Walk preview must advance actual frame pixels")
        drawing = true; tabs.selectedSegment = 1; refresh()
        precondition(previewTimer == nil,"Painting must stop the library preview")
        for index in 0..<50 { drawRaster.pixel(index%32,index/32,"#FF0000"); clearCanvas() }
        precondition(history.count == 40,"Canvas resets must share the bounded undo history")
        let count = history.count; clearCanvas(); precondition(history.count == count,"Clearing an empty canvas must not add redundant undo steps")
    }
    func checkApply() { apply() }
    func checkCancel() { dismiss() }
    var checkStatus:String { status.stringValue }
    #endif
}

private final class GameSpritePixelView:NSView {
    override var isFlipped:Bool { true }
    var raster = GamePixelRaster(width:32,height:32)
    var editable = false, erasing = false
    var colour = "#70A9EC"
    var began:(()->Void)?, changed:((GamePixelRaster)->Void)?
    private var last:(Int,Int)?
    private var painting = false
    private var area:NSRect {
        let size = min((bounds.width-24)/CGFloat(raster.width),(bounds.height-24)/CGFloat(raster.height))
        let w = CGFloat(raster.width)*size, h = CGFloat(raster.height)*size
        return NSRect(x:(bounds.width-w)/2,y:(bounds.height-h)/2,width:w,height:h)
    }
    override func draw(_ dirtyRect:NSRect) {
        NSColor(calibratedWhite:0.09,alpha:1).setFill(); bounds.fill()
        let rect = area
        NSGraphicsContext.saveGraphicsState(); NSBezierPath(rect:rect).addClip()
        for row in 0...Int(rect.height/12) { for column in 0...Int(rect.width/12) {
            NSColor(calibratedWhite:(row+column)%2 == 0 ? 0.21 : 0.27,alpha:1).setFill()
            NSRect(x:rect.minX+CGFloat(column*12),y:rect.minY+CGFloat(row*12),width:12,height:12).fill()
        } }
        NSGraphicsContext.current?.imageInterpolation = .none
        raster.image()?.draw(in:rect,from:.zero,operation:.sourceOver,fraction:1,respectFlipped:true,hints:nil)
        if editable, rect.width/CGFloat(raster.width) >= 7 {
            NSColor.white.withAlphaComponent(0.13).setStroke(); let grid = NSBezierPath(); grid.lineWidth = 0.5
            for x in 0...raster.width { let px = rect.minX+CGFloat(x)/CGFloat(raster.width)*rect.width; grid.move(to:NSPoint(x:px,y:rect.minY)); grid.line(to:NSPoint(x:px,y:rect.maxY)) }
            for y in 0...raster.height { let py = rect.minY+CGFloat(y)/CGFloat(raster.height)*rect.height; grid.move(to:NSPoint(x:rect.minX,y:py)); grid.line(to:NSPoint(x:rect.maxX,y:py)) }; grid.stroke()
        }
        NSGraphicsContext.restoreGraphicsState()
    }
    override func mouseDown(with event:NSEvent) { guard editable, area.contains(convert(event.locationInWindow,from:nil)) else { return }; began?(); painting = true; last = nil; paint(event) }
    override func mouseDragged(with event:NSEvent) { if painting { paint(event) } }
    override func mouseUp(with event:NSEvent) { if painting { paint(event) }; painting = false; last = nil }
    private func paint(_ event:NSEvent) {
        let point = convert(event.locationInWindow,from:nil), rect = area
        guard rect.contains(point), rect.width > 0, rect.height > 0 else { last = nil; return }
        let x = min(raster.width-1,max(0,Int((point.x-rect.minX)/rect.width*CGFloat(raster.width)))), y = min(raster.height-1,max(0,Int((point.y-rect.minY)/rect.height*CGFloat(raster.height))))
        let previous = last ?? (x,y), count = max(abs(x-previous.0),abs(y-previous.1))
        for step in 0...max(1,count) {
            let t = Double(step)/Double(max(1,count))
            raster.pixel(Int((Double(previous.0)+Double(x-previous.0)*t).rounded()),Int((Double(previous.1)+Double(y-previous.1)*t).rounded()),erasing ? nil : colour)
        }
        last = (x,y); changed?(raster); needsDisplay = true
    }
}
