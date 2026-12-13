import Cocoa

private func gameScreenColour(_ hex:String,alpha:Double = 1)->NSColor {
    let value = UInt32(hex.dropFirst(),radix:16) ?? 0xFFFFFF
    return NSColor(srgbRed:CGFloat((value>>16)&255)/255,green:CGFloat((value>>8)&255)/255,blue:CGFloat(value&255)/255,alpha:CGFloat(max(0,min(1,alpha))))
}

enum GameScreenDrawing {
    static func rect(_ element:GameScreenElement,in bounds:NSRect)->NSRect {
        NSRect(x:bounds.minX+element.x*bounds.width,y:bounds.minY+element.y*bounds.height,width:element.width*bounds.width,height:element.height*bounds.height)
    }
    static func draw(_ element:GameScreenElement,in rect:NSRect,canvasHeight:CGFloat,opacity:Double = 1) {
        NSGraphicsContext.saveGraphicsState(); NSBezierPath(rect:rect).addClip()
        gameScreenColour(element.backgroundColour,alpha:element.backgroundOpacity*opacity).setFill()
        NSBezierPath(roundedRect:rect,xRadius:8,yRadius:8).fill()
        let fontSize = max(8,min(160,element.fontSize*Double(canvasHeight)/720))
        let paragraph = NSMutableParagraphStyle(); paragraph.lineBreakMode = .byWordWrapping
        (element.text as NSString).draw(in:rect.insetBy(dx:10,dy:8),withAttributes:[.font:NSFont.systemFont(ofSize:fontSize,weight:.medium),.foregroundColor:gameScreenColour(element.textColour,alpha:opacity),.paragraphStyle:paragraph])
        NSGraphicsContext.restoreGraphicsState()
    }
}

/// One native, pointer-transparent overlay for both SpriteKit and SceneKit.
/// Text is always literal text, never interpreted as HTML or JavaScript.
final class GamePresentationOverlay:NSView {
    private struct Item:Equatable { var id:UUID; var screen:GameScreenElement; var opacity:Double }
    private struct Dialogue:Equatable { var id:UUID; var name:String; var text:String }
    private var items:[Item] = [], lines:[Dialogue] = []
    override var isFlipped:Bool { true }
    override func hitTest(_ point:NSPoint)->NSView? { nil }
    func update(objects:[GameObject],destroyed:Set<UUID> = [],dialogues:[UUID:GameDialogueState] = [:]) {
        let newItems = objects.compactMap { object -> Item? in
            guard object.visible,!destroyed.contains(object.id),let screen = object.screen else { return nil }
            return Item(id:object.id,screen:screen,opacity:object.opacity)
        }
        let newLines = objects.compactMap { object -> Dialogue? in
            guard !destroyed.contains(object.id),let dialogue = dialogues[object.id] else { return nil }
            return Dialogue(id:object.id,name:object.name,text:dialogue.text)
        }
        guard newItems != items || newLines != lines else { return }
        items = newItems; lines = newLines; needsDisplay = true
        setAccessibilityLabel((newItems.map { $0.screen.text }+newLines.map { $0.name+": "+$0.text }).joined(separator:"\n"))
    }
    override func draw(_ dirtyRect:NSRect) {
        for item in items { GameScreenDrawing.draw(item.screen,in:GameScreenDrawing.rect(item.screen,in:bounds),canvasHeight:bounds.height,opacity:item.opacity) }
        let visible = Array(lines.suffix(3)), height = min(128,max(74,bounds.height*0.18)), gap:CGFloat = 10
        for (index,line) in visible.enumerated() {
            let rect = NSRect(x:bounds.width*0.08,y:max(8,bounds.height-CGFloat(visible.count-index)*(height+gap)),width:bounds.width*0.84,height:height)
            var element = GameScreenElement(); element.text = line.name+"\n"+line.text; element.fontSize = 25; element.backgroundOpacity = 0.94
            GameScreenDrawing.draw(element,in:rect,canvasHeight:max(600,bounds.height))
        }
    }
}

private final class GameScreenCanvas:NSView {
    var objects:[GameObject] = [] { didSet { needsDisplay = true } }
    var selection:UUID? { didSet { needsDisplay = true } }
    var selected:((UUID?)->Void)?, moved:((UUID,Double,Double,Double,Double,Bool)->Void)?
    private var drag:(UUID,NSPoint,GameScreenElement,Bool)?
    override var isFlipped:Bool { true }
    override var acceptsFirstResponder:Bool { true }
    override func draw(_ dirtyRect:NSRect) {
        NSColor(calibratedWhite:0.075,alpha:1).setFill(); bounds.fill()
        NSColor(calibratedWhite:0.12,alpha:1).setStroke()
        let grid = NSBezierPath(); grid.lineWidth = 0.5
        for i in 1..<10 { let x = bounds.width*Double(i)/10,y = bounds.height*Double(i)/10; grid.move(to:NSPoint(x:x,y:0)); grid.line(to:NSPoint(x:x,y:bounds.height)); grid.move(to:NSPoint(x:0,y:y)); grid.line(to:NSPoint(x:bounds.width,y:y)) }; grid.stroke()
        for object in objects {
            guard let element = object.screen else { continue }
            let rect = GameScreenDrawing.rect(element,in:bounds)
            if object.visible { GameScreenDrawing.draw(element,in:rect,canvasHeight:bounds.height,opacity:object.opacity) }
            if object.id == selection {
                let path = NSBezierPath(rect:rect); path.lineWidth = 2; NSColor.systemTeal.setStroke(); path.stroke()
                NSColor.white.setFill(); NSRect(x:rect.maxX-8,y:rect.maxY-8,width:8,height:8).fill()
                if !object.visible { ("Hidden in game" as NSString).draw(at:NSPoint(x:rect.minX+6,y:rect.minY+6),withAttributes:[.font:NSFont.systemFont(ofSize:11),.foregroundColor:NSColor.systemTeal]) }
            }
        }
        if objects.isEmpty { ("Add text or a popup, then drag it into place." as NSString).draw(at:NSPoint(x:24,y:24),withAttributes:[.font:NSFont.systemFont(ofSize:14),.foregroundColor:NSColor.secondaryLabelColor]) }
    }
    override func mouseDown(with event:NSEvent) {
        window?.makeFirstResponder(self); let point = convert(event.locationInWindow,from:nil)
        guard let object = objects.reversed().first(where:{ $0.screen.map { GameScreenDrawing.rect($0,in:bounds).insetBy(dx:-3,dy:-3).contains(point) } ?? false }),let element = object.screen else { selected?(nil); return }
        selected?(object.id)
        let rect = GameScreenDrawing.rect(element,in:bounds)
        drag = (object.id,point,element,NSRect(x:rect.maxX-14,y:rect.maxY-14,width:20,height:20).contains(point))
    }
    override func mouseDragged(with event:NSEvent) { move(event,finished:false) }
    override func mouseUp(with event:NSEvent) { move(event,finished:true); drag = nil }
    private func move(_ event:NSEvent,finished:Bool) {
        guard let (id,start,element,resize) = drag,bounds.width>0,bounds.height>0 else { return }
        let point = convert(event.locationInWindow,from:nil),dx = Double((point.x-start.x)/bounds.width),dy = Double((point.y-start.y)/bounds.height)
        if resize { moved?(id,element.x,element.y,max(0.03,min(1-element.x,element.width+dx)),max(0.03,min(1-element.y,element.height+dy)),finished) }
        else { moved?(id,max(0,min(1-element.width,element.x+dx)),max(0,min(1-element.height,element.y+dy)),element.width,element.height,finished) }
    }
}

/// Draft-based native screen layout tool. Apply is one parent-editor undo step.
final class GameScreenBuilderViewController:NSViewController,NSTableViewDataSource,NSTableViewDelegate {
    var onClose:(()->Void)?
    private(set) var draft:GameProject
    private let commit:(GameProject)throws->Void
    private var selectedID:UUID?
    private let table = NSTableView(),properties = GameScroll(),canvas = GameScreenCanvas()
    private let status = NSTextField(wrappingLabelWithString:"Drag to move. Drag the bottom-right handle to resize. Text is saved inside your game.")
    private var history:[GameProject] = [], future:[GameProject] = [], dragStart:GameProject?
    private var undoButton:GameButton!,redoButton:GameButton!
    private var restoring = false
    private var screenObjects:[GameObject] { draft.objects.filter { $0.screen != nil } }
    init(project:GameProject,onApply:@escaping(GameProject)throws->Void) {
        draft = project; GameLevelEditing.sync(&draft); commit = onApply
        selectedID = draft.objects.first(where:{ $0.screen != nil })?.id
        super.init(nibName:nil,bundle:nil)
    }
    required init?(coder:NSCoder) { fatalError() }
    override func loadView() {
        view = NSView(); view.appearance = NSAppearance(named:.darkAqua); view.wantsLayer = true; view.layer?.backgroundColor = NSColor(calibratedWhite:0.11,alpha:1).cgColor
        let title = gameLabel("SCREEN DESIGNER",strong:true)
        let subtitle = gameLabel("Text & popups · independent of your world camera")
        undoButton = GameButton("Undo") { [weak self] in self?.undo() }; redoButton = GameButton("Redo") { [weak self] in self?.redo() }
        let toolbar = gameRow([title,subtitle,undoButton,redoButton])
        let column = NSTableColumn(identifier:NSUserInterfaceItemIdentifier("screen")); column.width = 170; table.addTableColumn(column); table.headerView = nil; table.rowHeight = 34; table.dataSource = self; table.delegate = self
        let list = NSScrollView(); list.documentView = table; list.hasVerticalScroller = true
        let actions = NSStackView(views:[GameButton("＋ Text") { [weak self] in self?.add(popup:false) },GameButton("＋ Popup card") { [weak self] in self?.add(popup:true) },GameButton("Delete") { [weak self] in self?.delete() },GameButton("Move forward") { [weak self] in self?.reorder(1) },GameButton("Move backward") { [weak self] in self?.reorder(-1) }]); actions.orientation = .vertical; actions.alignment = .leading; actions.spacing = 6
        let side = NSStackView(views:[gameLabel("SCREEN LAYERS",strong:true),list,actions]); side.orientation = .vertical; side.spacing = 10; side.alignment = .leading
        list.widthAnchor.constraint(equalTo:side.widthAnchor).isActive = true; list.heightAnchor.constraint(greaterThanOrEqualToConstant:180).isActive = true
        canvas.wantsLayer = true; canvas.layer?.borderWidth = 1; canvas.layer?.borderColor = NSColor.separatorColor.cgColor
        canvas.selected = { [weak self] id in self?.selectedID = id; self?.refresh() }
        canvas.moved = { [weak self] id,x,y,width,height,finished in
            guard let self,let index = self.draft.objects.firstIndex(where:{ $0.id == id }) else { return }
            if self.dragStart == nil { self.dragStart = self.draft }
            self.draft.objects[index].screen?.x = x; self.draft.objects[index].screen?.y = y; self.draft.objects[index].screen?.width = width; self.draft.objects[index].screen?.height = height
            self.canvas.objects = self.screenObjects
            if finished { if let before = self.dragStart,before != self.draft { self.record(before) }; self.dragStart = nil; self.refresh() }
        }
        let cancel = GameButton("Cancel") { [weak self] in self?.close() }; cancel.keyEquivalent = "\u{1b}"
        let apply = GameButton("Apply screen") { [weak self] in self?.apply() }; apply.keyEquivalent = "\r"
        let space = NSView(); space.setContentHuggingPriority(.defaultLow,for:.horizontal)
        let footer = gameRow([status,space,cancel,apply]); status.font = .systemFont(ofSize:11); status.textColor = .secondaryLabelColor
        for child in [toolbar,side,canvas,properties,footer] { view.addSubview(child); child.translatesAutoresizingMaskIntoConstraints = false }
        NSLayoutConstraint.activate([
            toolbar.topAnchor.constraint(equalTo:view.topAnchor,constant:16),toolbar.leadingAnchor.constraint(equalTo:view.leadingAnchor,constant:16),toolbar.trailingAnchor.constraint(lessThanOrEqualTo:view.trailingAnchor,constant:-16),
            side.leadingAnchor.constraint(equalTo:view.leadingAnchor,constant:16),side.topAnchor.constraint(equalTo:toolbar.bottomAnchor,constant:16),side.bottomAnchor.constraint(equalTo:footer.topAnchor,constant:-16),side.widthAnchor.constraint(equalToConstant:180),
            properties.trailingAnchor.constraint(equalTo:view.trailingAnchor,constant:-8),properties.topAnchor.constraint(equalTo:side.topAnchor),properties.bottomAnchor.constraint(equalTo:side.bottomAnchor),properties.widthAnchor.constraint(equalToConstant:250),
            canvas.leadingAnchor.constraint(equalTo:side.trailingAnchor,constant:16),canvas.trailingAnchor.constraint(equalTo:properties.leadingAnchor,constant:-8),canvas.centerYAnchor.constraint(equalTo:side.centerYAnchor),canvas.heightAnchor.constraint(equalTo:canvas.widthAnchor,multiplier:9.0/16.0),canvas.topAnchor.constraint(greaterThanOrEqualTo:side.topAnchor),canvas.bottomAnchor.constraint(lessThanOrEqualTo:side.bottomAnchor),
            footer.leadingAnchor.constraint(equalTo:view.leadingAnchor,constant:16),footer.trailingAnchor.constraint(equalTo:view.trailingAnchor,constant:-16),footer.bottomAnchor.constraint(equalTo:view.bottomAnchor,constant:-16),footer.heightAnchor.constraint(greaterThanOrEqualToConstant:32)
        ])
        refresh()
    }
    override func viewDidAppear() { super.viewDidAppear(); view.window?.contentMinSize = NSSize(width:1000,height:600) }
    func numberOfRows(in tableView:NSTableView)->Int { screenObjects.count }
    func tableView(_ tableView:NSTableView,viewFor tableColumn:NSTableColumn?,row:Int)->NSView? { guard screenObjects.indices.contains(row) else { return nil }; let object = screenObjects[row]; return gameLabel((object.visible ? "◉  " : "○  ")+object.name,strong:true) }
    func tableViewSelectionDidChange(_ notification:Notification) { guard !restoring,screenObjects.indices.contains(table.selectedRow) else { return }; view.window?.makeFirstResponder(nil); selectedID = screenObjects[table.selectedRow].id; refresh() }
    private func refresh() {
        canvas.objects = screenObjects; canvas.selection = selectedID
        restoring = true; table.reloadData(); if let row = screenObjects.firstIndex(where:{ $0.id == selectedID }) { table.selectRowIndexes(IndexSet(integer:row),byExtendingSelection:false) } else { table.deselectAll(nil) }; restoring = false
        undoButton?.isEnabled = !history.isEmpty; redoButton?.isEnabled = !future.isEmpty
        inspect()
    }
    private func inspect() {
        properties.clear()
        guard let object = draft.objects.first(where:{ $0.id == selectedID }),let screen = object.screen else { properties.add(gameLabel("Select a text layer or add a new one.")); return }
        properties.add(gameLabel("TEXT PROPERTIES",strong:true))
        properties.add(GameText(object.name) { [weak self] value in self?.change { $0.name = String(value.prefix(80)) } })
        properties.add(GameButton(object.visible ? "◉ Visible in game" : "○ Hidden in game") { [weak self] in self?.change { $0.visible.toggle() } })
        let text = GameScreenTextField(screen.text) { [weak self] value in self?.change { $0.screen?.text = value } }
        properties.add(gameLabel("TEXT · literal text, not HTML")); properties.add(text,fill:true)
        for (caption,key) in [("Left",\GameScreenElement.x),("Top",\GameScreenElement.y),("Width",\GameScreenElement.width),("Height",\GameScreenElement.height)] {
            properties.add(gameRow([gameLabel(caption+" %"),GameNumber(screen[keyPath:key]*100,range:(key == \GameScreenElement.x || key == \GameScreenElement.y) ? 0...97 : 3...100) { [weak self] value in self?.change { object in
                guard var element = object.screen else { return }; element[keyPath:key] = value/100
                element.width = min(element.width,1-element.x); element.height = min(element.height,1-element.y)
                object.screen = element
            } }]))
        }
        properties.add(gameRow([gameLabel("Font size"),GameNumber(screen.fontSize,range:8...160) { [weak self] value in self?.change { $0.screen?.fontSize = value } }]))
        properties.add(gameRow([gameLabel("Text colour"),GameColourWell(gameScreenColour(screen.textColour)) { [weak self] value in self?.change { $0.screen?.textColour = value } }]))
        properties.add(gameRow([gameLabel("Card colour"),GameColourWell(gameScreenColour(screen.backgroundColour)) { [weak self] value in self?.change { $0.screen?.backgroundColour = value } }]))
        properties.add(gameRow([gameLabel("Card opacity"),GameNumber(screen.backgroundOpacity,range:0...1) { [weak self] value in self?.change { $0.screen?.backgroundOpacity = value } }]))
        properties.add(gameRow([gameLabel("Layer opacity"),GameNumber(object.opacity,range:0...1) { [weak self] value in self?.change { $0.opacity = value } }]))
        properties.add(NSTextField(wrappingLabelWithString:"Use Show / Hide nodes to open a popup. Set its event to Once after N seconds, When key is pressed, or When touching object. Apply before switching levels."),fill:true)
    }
    private func record(_ before:GameProject) { guard before != draft else { return }; history.append(before); if history.count>40 { history.removeFirst() }; future.removeAll() }
    private func change(_ body:(inout GameObject)->Void) {
        guard let index = draft.objects.firstIndex(where:{ $0.id == selectedID }) else { return }
        let before = draft; var object = draft.objects[index]; body(&object)
        if object.visible != draft.objects[index].visible, let controls = GamePopupControls.settings(for:draft.objects[index]) {
            do { try GamePopupControls.configure(&object,openKey:controls.openKey,closeKey:controls.closeKey,startsVisible:object.visible,preserveEnabled:true) }
            catch { status.stringValue = error.localizedDescription; return }
        }
        draft.objects[index] = object; record(before); refresh()
    }
    private func add(popup:Bool) {
        view.window?.makeFirstResponder(nil)
        guard screenObjects.count<128,draft.objects.count<2000 else { status.stringValue = "Use up to 128 screen layers and 2,000 objects per level."; return }
        let before = draft
        var screen = GameScreenElement(); screen.text = popup ? "Welcome to your game\nYour next adventure starts here." : "Your text here"
        screen.x = popup ? 0.2 : 0.06; screen.y = popup ? 0.3 : 0.06; screen.width = popup ? 0.6 : 0.4; screen.height = popup ? 0.32 : 0.14; screen.fontSize = popup ? 32 : 28; screen.backgroundOpacity = popup ? 0.94 : 0
        var object = GameObject(name:(popup ? "Popup card " : "Screen text ")+String(screenObjects.count+1),kind:.empty); object.screen = screen
        draft.objects.append(object); selectedID = object.id; record(before); refresh()
        status.stringValue = popup ? "Popup added. Hide it initially, then use a Show node when it should appear." : "Text added. Drag it anywhere on the screen."
    }
    private func delete() {
        guard let id = selectedID else { return }; let before = draft
        draft.objects.removeAll { $0.id == id }
        // Object removal must not leave dangling node/contact references.
        for i in draft.objects.indices { for r in draft.objects[i].rules.indices {
            if draft.objects[i].rules[r].otherID == id { draft.objects[i].rules[r].otherID = nil; draft.objects[i].rules[r].enabled = false }
            let removed = Set(draft.objects[i].rules[r].actions.filter { $0.targetID == id }.map(\.id))
            draft.objects[i].rules[r].actions.removeAll { removed.contains($0.id) }
            draft.objects[i].rules[r].graph?.wires.removeAll { removed.contains($0.from) || removed.contains($0.to) }
            draft.objects[i].rules[r].graph?.positions.removeAll { removed.contains($0.id) }
        } }
        selectedID = screenObjects.last?.id; record(before); refresh()
    }
    private func reorder(_ direction:Int) {
        guard let id = selectedID,let index = draft.objects.firstIndex(where:{ $0.id == id }) else { return }
        let screens = draft.objects.indices.filter { draft.objects[$0].screen != nil }
        guard let at = screens.firstIndex(of:index),screens.indices.contains(at+direction) else { return }
        let before = draft; draft.objects.swapAt(index,screens[at+direction]); record(before); refresh()
    }
    private func undo() { view.window?.makeFirstResponder(nil); guard let previous = history.popLast() else { return }; future.append(draft); draft = previous; selectedID = screenObjects.last?.id; refresh() }
    private func redo() { view.window?.makeFirstResponder(nil); guard let next = future.popLast() else { return }; history.append(draft); draft = next; selectedID = screenObjects.last?.id; refresh() }
    private func apply() {
        view.window?.makeFirstResponder(nil)
        do { var candidate = draft; GameLevelEditing.sync(&candidate); try candidate.validate(); try commit(candidate); draft = candidate; close() }
        catch { status.stringValue = error.localizedDescription }
    }
    private func close() { if let onClose { onClose() } else if let window = view.window { if let parent = window.sheetParent { parent.endSheet(window) }; window.close() } }
    #if GAME_SCREEN_CHECKS
    func checkDraftAndApply() {
        let original = draft; add(popup:false); add(popup:true); precondition(draft.objects.count == original.objects.count+2)
        change { $0.screen?.text = "<script>not executed</script>\nHello!"; $0.screen?.x = 0.25 }
        precondition(draft.objects.last!.screen!.text.contains("<script>"))
        let snapshot = draft; undo(); redo(); precondition(snapshot == draft)
        reorder(-1); precondition(draft.objects[0].screen!.text.contains("<script>")); undo()
        apply()
    }
    func checkCancel() { add(popup:false); close() }
    func checkRejection() { add(popup:true); apply(); precondition(!status.stringValue.isEmpty) }
    func checkDrag() {
        add(popup:false); canvas.frame = NSRect(x:0,y:0,width:640,height:360)
        let screen = draft.objects.last!.screen!,rect = GameScreenDrawing.rect(screen,in:canvas.bounds)
        func event(_ type:NSEvent.EventType,_ p:NSPoint)->NSEvent { NSEvent.mouseEvent(with:type,location:canvas.convert(p,to:nil),modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:view.window!.windowNumber,context:nil,eventNumber:0,clickCount:1,pressure:1)! }
        let start = NSPoint(x:rect.midX,y:rect.midY),end = NSPoint(x:start.x+64,y:start.y+36)
        canvas.mouseDown(with:event(.leftMouseDown,start)); canvas.mouseDragged(with:event(.leftMouseDragged,end)); canvas.mouseUp(with:event(.leftMouseUp,end))
        precondition(abs(draft.objects.last!.screen!.x-screen.x-0.1)<0.0001 && abs(draft.objects.last!.screen!.y-screen.y-0.1)<0.0001)
        undo(); precondition(draft.objects.last!.screen! == screen)
    }
    var checkStatus:String { status.stringValue }
    #endif
}

private final class GameScreenTextField:NSTextField,NSTextFieldDelegate {
    private let accepted:(String)->Void
    init(_ value:String,accepted:@escaping(String)->Void) {
        self.accepted = accepted; super.init(frame:.zero); stringValue = value; delegate = self
        usesSingleLineMode = false; maximumNumberOfLines = 0; lineBreakMode = .byWordWrapping
        cell?.wraps = true; cell?.isScrollable = false; heightAnchor.constraint(greaterThanOrEqualToConstant:78).isActive = true
    }
    required init?(coder:NSCoder) { fatalError() }
    func controlTextDidEndEditing(_ obj:Notification) { accepted(String(stringValue.prefix(2000))) }
}
