import Cocoa
import SceneKit

/// An isolated character draft. Nothing enters the game until Add / Apply is
/// pressed, so closing the window never changes the scene or its undo history.
final class GameCharacterStudioViewController: NSViewController {
    private enum Page: Int { case person, rig, animate }
    private var page: Page
    private var mesh: GameMesh
    private var rig: GameCharacterRig
    private var settings: GameCharacterSettings?
    private var texture: NSImage?
    private let creating: Bool
    private let commit: (GameMesh, GameCharacterRig, GameCharacterSettings?, NSImage?) throws -> Void
    private var selectedJoint = 0
    private var time: Double = 0
    private var draftRotation = GameJointRotation()
    private var timer: Timer?
    private var rebuildTask: DispatchWorkItem?
    private var personNeedsRebuild = false
    private var lastTick: Double = 0
    private var closeObserver: NSObjectProtocol?
    private var renderer: GameRigRenderer?
    private let sceneView = CharacterPreviewView()
    private let scene = SCNScene()
    private let camera = SCNNode()
    private let bodyContainer = SCNNode()
    private let properties = GameScroll()
    private let timeline = CharacterTimelineView()
    private let subtitle = NSTextField(labelWithString: "")
    private let status = NSTextField(labelWithString: "")
    private let timeLabel = NSTextField(labelWithString: "0.00 s")
    private var pages: NSSegmentedControl!
    private var playButton: GameButton!
    private var commitButton: GameButton!
    private var clipPicker: GamePopup?
    private var poseFields: [CharacterValueControl] = []
    private var keySummary: NSTextField?
    private var scrubber = NSSlider()
    private var previewToolbar: NSStackView!
    private var timelineActions: [GameButton] = []

    init(mesh: GameMesh?, rig: GameCharacterRig?, settings: GameCharacterSettings?, texture: NSImage?,
         onCommit: @escaping (GameMesh, GameCharacterRig, GameCharacterSettings?, NSImage?) throws -> Void) {
        creating = mesh == nil
        self.mesh = mesh ?? GameMesh()
        self.rig = rig ?? .humanoid()
        self.settings = mesh == nil ? (settings ?? GameCharacterSettings()) : settings
        self.texture = texture
        self.commit = onCommit
        page = self.settings == nil ? .rig : .person
        self.rig.ensureAnimationLibrary()
        super.init(nibName: nil, bundle: nil)
        if mesh == nil { rebuildPerson() }
    }

    required init?(coder: NSCoder) { fatalError("Use init(mesh:rig:settings:texture:onCommit:)") }

    deinit {
        timer?.invalidate()
        rebuildTask?.cancel()
        if let closeObserver { NotificationCenter.default.removeObserver(closeObserver) }
    }

    override func loadView() {
        view = NSView(frame: NSRect(x: 0, y: 0, width: 1080, height: 740))
        view.wantsLayer = true
        view.layer?.backgroundColor = NSColor(calibratedWhite: 0.075, alpha: 1).cgColor
        let title = NSTextField(labelWithString: creating ? "Make a person" : "Character Studio")
        title.font = .systemFont(ofSize: 21, weight: .semibold)
        subtitle.font = .systemFont(ofSize: 12)
        subtitle.textColor = .secondaryLabelColor
        let heading = NSStackView(views: [title, subtitle]); heading.orientation = .vertical; heading.alignment = .leading; heading.spacing = 4
        pages = NSSegmentedControl(labels: ["Person", "Rig", "Animate"], trackingMode: .selectOne, target: self, action: #selector(changePage))
        pages.setEnabled(settings != nil, forSegment: 0)
        pages.selectedSegment = page.rawValue
        pages.segmentStyle = .rounded
        pages.toolTip = "Shape the person, fit the skeleton, then edit animation clips."
        let header = gameRow([heading, flexibleSpace(), pages])
        header.spacing = 20

        setupScene()
        let orbitHint = gameLabel("Drag to orbit · Scroll to zoom")
        let fit = GameButton("Frame person") { [weak self] in self?.framePerson() }
        playButton = GameButton("▶ Play") { [weak self] in self?.togglePreview() }
        let reset = GameButton("↺ Start") { [weak self] in self?.stopPreview(); self?.seek(0) }
        timeLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        timeLabel.widthAnchor.constraint(equalToConstant: 64).isActive = true
        previewToolbar = gameRow([orbitHint, flexibleSpace(), fit, reset, playButton, timeLabel])
        previewToolbar.spacing = 8
        let preview = NSView()
        preview.wantsLayer = true
        preview.layer?.backgroundColor = NSColor(calibratedWhite: 0.11, alpha: 1).cgColor
        preview.layer?.cornerRadius = 8
        for child in [sceneView, previewToolbar!] as [NSView] { preview.addSubview(child); child.translatesAutoresizingMaskIntoConstraints = false }
        NSLayoutConstraint.activate([
            previewToolbar.leadingAnchor.constraint(equalTo: preview.leadingAnchor, constant: 12),
            previewToolbar.trailingAnchor.constraint(equalTo: preview.trailingAnchor, constant: -12),
            previewToolbar.bottomAnchor.constraint(equalTo: preview.bottomAnchor, constant: -10),
            previewToolbar.heightAnchor.constraint(equalToConstant: 30),
            sceneView.leadingAnchor.constraint(equalTo: preview.leadingAnchor),
            sceneView.trailingAnchor.constraint(equalTo: preview.trailingAnchor),
            sceneView.topAnchor.constraint(equalTo: preview.topAnchor),
            sceneView.bottomAnchor.constraint(equalTo: previewToolbar.topAnchor, constant: -6)
        ])

        timeline.heightAnchor.constraint(equalToConstant: 116).isActive = true
        timeline.changed = { [weak self] value in self?.stopPreview(); self?.seek(value) }
        scrubber.minValue = 0; scrubber.maxValue = rig.selectedClip?.duration ?? 1
        scrubber.isContinuous = true; scrubber.target = self; scrubber.action = #selector(scrub)
        scrubber.setAccessibilityLabel("Animation playhead")
        let timelineLabel = gameLabel("ANIMATION TIMELINE", strong: true)
        let timelineHint = gameLabel("Click a key or scrub")
        let addTimelineKey = GameButton("◆ Add key") { [weak self] in self?.addKey() }
        let removeTimelineKey = GameButton("Remove") { [weak self] in self?.removeKey() }
        addTimelineKey.toolTip = "Save the selected joint’s pose at the playhead"
        removeTimelineKey.toolTip = "Remove the selected joint’s key at the playhead"
        let timelineHeader = gameRow([timelineLabel, flexibleSpace(), timelineHint, addTimelineKey, removeTimelineKey])
        timelineActions = [addTimelineKey, removeTimelineKey]
        let timelinePanel = NSStackView(views: [timelineHeader, timeline, scrubber])
        timelinePanel.orientation = .vertical; timelinePanel.alignment = .leading; timelinePanel.spacing = 6
        for child in [timelineHeader, timeline, scrubber] { child.widthAnchor.constraint(equalTo: timelinePanel.widthAnchor).isActive = true }
        let work = NSStackView(views: [preview, timelinePanel])
        work.orientation = .vertical; work.alignment = .leading; work.spacing = 12
        for child in [preview, timelinePanel] { child.widthAnchor.constraint(equalTo: work.widthAnchor).isActive = true }
        preview.heightAnchor.constraint(greaterThanOrEqualToConstant: 230).isActive = true
        properties.wantsLayer = true
        properties.layer?.backgroundColor = NSColor(calibratedWhite: 0.115, alpha: 1).cgColor
        properties.layer?.cornerRadius = 8
        properties.stack.spacing = 14

        status.font = .systemFont(ofSize: 11)
        status.textColor = .secondaryLabelColor
        status.lineBreakMode = .byTruncatingTail
        let cancel = GameButton("Cancel") { [weak self] in self?.dismiss() }
        commitButton = GameButton(creating ? "Add person to scene" : "Apply to character") { [weak self] in self?.applyDraft() }
        commitButton.keyEquivalent = "\r"
        commitButton.bezelColor = .systemBlue
        let footer = gameRow([status, flexibleSpace(), cancel, commitButton])
        footer.spacing = 10
        for child in [header, work, properties, footer] { view.addSubview(child); child.translatesAutoresizingMaskIntoConstraints = false }
        NSLayoutConstraint.activate([
            header.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20),
            header.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20),
            header.topAnchor.constraint(equalTo: view.topAnchor, constant: 16),
            header.heightAnchor.constraint(equalToConstant: 50),
            work.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20),
            work.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 16),
            work.trailingAnchor.constraint(equalTo: properties.leadingAnchor, constant: -14),
            work.bottomAnchor.constraint(equalTo: footer.topAnchor, constant: -14),
            work.widthAnchor.constraint(greaterThanOrEqualToConstant: 540),
            properties.widthAnchor.constraint(equalToConstant: 318),
            properties.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20),
            properties.topAnchor.constraint(equalTo: work.topAnchor),
            properties.bottomAnchor.constraint(equalTo: work.bottomAnchor),
            footer.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20),
            footer.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20),
            footer.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -14),
            footer.heightAnchor.constraint(equalToConstant: 32)
        ])
        rebuildRenderer()
        renderProperties()
        updateTimeline()
        status.stringValue = "Local draft · Your scene changes only when you apply."
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        view.window?.minSize = NSSize(width: 950, height: 650)
        view.window?.title = "NetVista Studio — Character Studio"
        if closeObserver == nil, let window = view.window {
            closeObserver = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { [weak self] _ in
                self?.stopPreview(); self?.rebuildTask?.cancel()
            }
        }
    }

    override func viewWillDisappear() { stopPreview(); rebuildTask?.cancel(); super.viewWillDisappear() }

    private func flexibleSpace() -> NSView {
        let space = NSView(); space.setContentHuggingPriority(.defaultLow, for: .horizontal); return space
    }

    private func setupScene() {
        scene.background.contents = NSColor(calibratedRed: 0.12, green: 0.14, blue: 0.17, alpha: 1)
        scene.rootNode.addChildNode(bodyContainer)
        camera.camera = SCNCamera(); camera.camera?.fieldOfView = 36; camera.camera?.zNear = 0.01; camera.camera?.zFar = 100
        scene.rootNode.addChildNode(camera)
        let ambient = SCNNode(); ambient.light = SCNLight(); ambient.light?.type = .ambient; ambient.light?.intensity = 650
        scene.rootNode.addChildNode(ambient)
        let key = SCNNode(); key.light = SCNLight(); key.light?.type = .omni; key.light?.intensity = 850; key.position = SCNVector3(2, 3, 4)
        scene.rootNode.addChildNode(key)
        let fill = SCNNode(); fill.light = SCNLight(); fill.light?.type = .omni; fill.light?.intensity = 450; fill.position = SCNVector3(-2, 1, -2)
        scene.rootNode.addChildNode(fill)
        for index in -10...10 {
            for horizontal in [true, false] {
                let line = SCNNode(geometry: SCNBox(width: horizontal ? 3 : 0.002, height: 0.001, length: horizontal ? 0.002 : 3, chamferRadius: 0))
                line.position = SCNVector3(horizontal ? 0 : Double(index)*0.15, -0.505, horizontal ? Double(index)*0.15 : 0)
                line.geometry?.firstMaterial?.diffuse.contents = NSColor(calibratedWhite: index == 0 ? 0.36 : 0.22, alpha: 1)
                line.geometry?.firstMaterial?.lightingModel = .constant
                scene.rootNode.addChildNode(line)
            }
        }
        sceneView.scene = scene; sceneView.pointOfView = camera; sceneView.allowsCameraControl = true
        sceneView.defaultCameraController.interactionMode = .orbitTurntable
        sceneView.defaultCameraController.target = SCNVector3(0, 0, 0)
        sceneView.antialiasingMode = .multisampling4X
        sceneView.autoenablesDefaultLighting = false
        sceneView.pickJoint = { [weak self] index in
            guard let self, self.page == .rig, self.rig.joints.indices.contains(index) else { return }
            self.selectedJoint = index; self.renderProperties(); self.updatePose()
        }
        framePerson()
    }

    private func framePerson() {
        camera.position = SCNVector3(1.05, 0.4, 2.25)
        camera.look(at: SCNVector3(0, 0, 0))
        sceneView.pointOfView = camera
        sceneView.defaultCameraController.target = SCNVector3(0, 0, 0)
    }

    private func rebuildRenderer() {
        guard isViewLoaded else { return }
        bodyContainer.childNodes.forEach { $0.removeFromParentNode() }
        let material = SCNMaterial(); material.diffuse.contents = texture ?? NSColor(calibratedRed: 0.64, green: 0.72, blue: 0.81, alpha: 1)
        material.lightingModel = .lambert; material.isDoubleSided = true
        material.diffuse.magnificationFilter = .nearest; material.diffuse.minificationFilter = .nearest
        renderer = GameRigRenderer(mesh: mesh, rig: rig, material: material)
        if let renderer { bodyContainer.addChildNode(renderer.root) }
        updatePose()
    }

    private func rebuildPerson() {
        guard let settings else { return }
        do {
            let result = try GameCharacterBuilder.build(settings: settings)
            let oldClips = rig.clips, oldActive = rig.activeClipID
            mesh = result.mesh; rig = result.rig
            if let oldClips, !oldClips.isEmpty { rig.clips = oldClips; rig.activeClipID = oldActive }
            rig.ensureAnimationLibrary()
            texture = Self.paletteTexture(settings)
            personNeedsRebuild = false
            rebuildRenderer()
        } catch { if isViewLoaded { status.stringValue = error.localizedDescription } }
    }

    private static func colour(_ hex: String) -> NSColor {
        let rgb = UInt32(hex.dropFirst(), radix: 16) ?? 0xAAB8CC
        return NSColor(srgbRed: CGFloat((rgb >> 16) & 255)/255, green: CGFloat((rgb >> 8) & 255)/255, blue: CGFloat(rgb & 255)/255, alpha: 1)
    }

    static func paletteTexture(_ settings: GameCharacterSettings) -> NSImage? {
        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 4, pixelsHigh: 1, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 16, bitsPerPixel: 32) else { return nil }
        guard let bytes = bitmap.bitmapData else { return nil }
        for (index, hex) in [settings.skinColour, settings.shirtColour, settings.trousersColour, settings.hairColour].enumerated() {
            let value = UInt32(hex.dropFirst(), radix: 16) ?? 0
            bytes[index*4] = UInt8((value >> 16) & 255); bytes[index*4+1] = UInt8((value >> 8) & 255)
            bytes[index*4+2] = UInt8(value & 255); bytes[index*4+3] = 255
        }
        let image = NSImage(size: NSSize(width: 4, height: 1)); image.addRepresentation(bitmap); return image
    }

    @objc private func changePage() {
        view.window?.makeFirstResponder(nil)
        stopPreview()
        page = Page(rawValue: pages.selectedSegment) ?? .person
        renderProperties()
        updatePose()
    }

    private func help(_ text: String) -> NSTextField {
        let label = NSTextField(wrappingLabelWithString: text)
        label.font = .systemFont(ofSize: 12); label.textColor = .secondaryLabelColor
        label.setContentCompressionResistancePriority(.required, for: .vertical)
        return label
    }

    private func section(_ title: String, description: String? = nil) {
        let label = NSTextField(labelWithString: title); label.font = .systemFont(ofSize: 15, weight: .semibold)
        properties.add(label, fill: true)
        if let description { properties.add(help(description), fill: true) }
    }

    private func renderProperties() {
        properties.clear(); poseFields.removeAll(); keySummary = nil; clipPicker = nil
        switch page {
        case .person: personProperties()
        case .rig: rigProperties()
        case .animate: animationProperties()
        }
        sceneView.pickingJoints = page == .rig
        subtitle.stringValue = settings != nil ? "A rigged, low-poly character. Shape it, pose it, make it move." : "Fit your imported mesh, then create reusable animation clips."
        playButton.isEnabled = page == .animate && rig.selectedClip != nil
        timelineActions.forEach { $0.isEnabled = page == .animate && rig.selectedClip != nil }
        updateTimeline()
    }

    private func personProperties() {
        guard let settings else { return }
        section("Body proportions", description: "Your person includes a 16-joint skeleton. Shape changes refit the joints but keep your animation clips.")
        let options: [(String, WritableKeyPath<GameCharacterSettings, Double>, ClosedRange<Double>)] = [
            ("Height (metres)", \.height, 0.5...3), ("Build", \.build, 0.6...1.6), ("Head size", \.headSize, 0.6...1.6),
            ("Arm length", \.armLength, 0.7...1.3), ("Leg length", \.legLength, 0.7...1.3)
        ]
        for (caption, key, range) in options {
            let control = CharacterValueControl(caption, value: settings[keyPath: key], range: range) { [weak self] value in
                guard let self else { return }
                self.settings?[keyPath: key] = value
                self.personNeedsRebuild = true
                self.rebuildTask?.cancel()
                let task = DispatchWorkItem { [weak self] in self?.rebuildPerson() }
                self.rebuildTask = task
                DispatchQueue.main.asyncAfter(deadline: .now()+0.08, execute: task)
            }
            properties.add(control, fill: true)
        }
        section("Appearance")
        for (caption, key) in [("Skin", \GameCharacterSettings.skinColour), ("Clothing", \GameCharacterSettings.shirtColour), ("Trousers", \GameCharacterSettings.trousersColour), ("Hair", \GameCharacterSettings.hairColour)] {
            let well = GameColourWell(Self.colour(settings[keyPath: key])) { [weak self] colour in
                guard let self else { return }
                self.settings?[keyPath: key] = colour
                if let appearance = self.settings { self.texture = Self.paletteTexture(appearance) }
                self.rebuildRenderer()
            }
            well.toolTip = "Choose \(caption.lowercased()) colour"
            properties.add(gameRow([gameLabel(caption, strong: true), flexibleSpace(), well]), fill: true)
        }
        properties.add(GameButton("Next: animate your person →") { [weak self] in self?.pages.selectedSegment = Page.animate.rawValue; self?.changePage() }, fill: true)
        properties.add(help("This is an original stylised character maker—not a face scan or a photorealistic human generator."), fill: true)
    }

    private func jointPicker(_ changed: @escaping () -> Void) -> NSView {
        let picker = GamePopup(rig.joints.enumerated().map { index, joint in "\(index+1). \(joint.name)" }, selected: selectedJoint) { [weak self] index in
            self?.selectedJoint = index; changed()
        }
        picker.setAccessibilityLabel("Selected skeleton joint")
        return picker
    }

    private func rigProperties() {
        section("Fit the skeleton", description: "Select a body part and place its joint inside the mesh. The teal dots show the bind pose; orange marks the selected joint.")
        properties.add(jointPicker { [weak self] in self?.renderProperties(); self?.updatePose() }, fill: true)
        guard rig.joints.indices.contains(selectedJoint) else { return }
        let joint = rig.joints[selectedJoint]
        for (caption, key) in [("Joint X", \GameRigJoint.x), ("Joint Y", \GameRigJoint.y), ("Joint Z", \GameRigJoint.z)] {
            let field = GameNumber(joint[keyPath: key], width: 112, range: -10...10) { [weak self] value in
                guard let self, self.rig.joints.indices.contains(self.selectedJoint) else { return }
                self.stopPreview(); self.rig.joints[self.selectedJoint][keyPath: key] = value; self.rebuildRenderer()
                self.status.stringValue = "Joint updated. Imported meshes rebind to the fitted skeleton."
            }
            properties.add(gameRow([gameLabel(caption, strong: true), flexibleSpace(), field]), fill: true)
        }
        if let parent = joint.parent { properties.add(help("Parent: \(rig.joints[parent].name)"), fill: true) }
        properties.add(GameButton("Reset humanoid skeleton…") { [weak self] in self?.resetRig() }, fill: true)
        properties.add(GameButton("Next: create animation →") { [weak self] in self?.pages.selectedSegment = Page.animate.rawValue; self?.changePage() }, fill: true)
        properties.add(help("Automatic fitting starts from an upright, front-facing T-pose. Imported meshes use proximity skin weights, so unusual poses or clothing may need manual fitting. Finger rigs, IK and imported animation clips are not available here yet."), fill: true)
    }

    private func resetRig() {
        let alert = NSAlert(); alert.messageText = "Reset the skeleton?"
        alert.informativeText = "This resets fitted joints and the animation library in this draft. Your scene stays unchanged until Apply."
        alert.addButton(withTitle: "Reset skeleton"); alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        stopPreview(); selectedJoint = 0; time = 0
        if let settings, let generated = try? GameCharacterBuilder.build(settings: settings) { rig = generated.rig }
        else { rig = .humanoid() }
        rig.ensureAnimationLibrary(); rebuildRenderer(); renderProperties()
    }

    private func animationProperties() {
        section("Animation clips", description: "Choose a preset, or make your own pose keys. The selected clip is used by this character’s Play character animation block.")
        let clips = rig.clips ?? []
        let selected = clips.firstIndex { $0.id == rig.activeClipID } ?? 0
        // NSPopUpButton's addItems(withTitles:) coalesces duplicate titles. A
        // numbered label keeps multiple Walk / custom copies independently selectable.
        let picker = GamePopup(clips.enumerated().map { "\($0.offset+1). \($0.element.name)" }, selected: selected) { [weak self] index in
            guard let self, self.rig.clips?.indices.contains(index) == true else { return }
            self.stopPreview(); self.rig.activeClipID = self.rig.clips?[index].id; self.time = 0
            self.rebuildRenderer(); self.renderProperties(); self.seek(0)
        }
        clipPicker = picker; properties.add(picker, fill: true)
        let addPreset = GamePopup(["Add preset…"] + GameAnimationPreset.allCases.map(\.rawValue)) { [weak self] index in
            guard index > 0 else { return }; self?.addPreset(GameAnimationPreset.allCases[index-1])
        }
        properties.add(gameRow([addPreset, GameButton("New clip") { [weak self] in self?.newClip() }]), fill: true)
        let actions = gameRow([GameButton("Duplicate") { [weak self] in self?.duplicateClip() }, GameButton("Delete clip…") { [weak self] in self?.deleteClip() }])
        properties.add(actions, fill: true)
        guard let clip = rig.selectedClip else { return }
        let name = CharacterTextField(clip.name) { [weak self] name in
            guard let self else { return }
            self.editClip { $0.name = String(name.prefix(80)) }
            if let picker = self.clipPicker { picker.selectedItem?.title = "\(picker.indexOfSelectedItem+1). \(String(name.prefix(80)))" }
        }
        name.setAccessibilityLabel("Animation clip name")
        properties.add(name, fill: true)
        let duration = GameNumber(clip.duration, width: 100, range: 0.1...60) { [weak self] value in self?.changeDuration(value) }
        let looping = NSButton(checkboxWithTitle: "Loop", target: self, action: #selector(changeLoop))
        looping.state = clip.loop ? .on : .off
        properties.add(gameRow([gameLabel("Seconds"), duration, flexibleSpace(), looping]), fill: true)
        section("Pose a joint")
        properties.add(jointPicker { [weak self] in self?.seek(self?.time ?? 0); self?.updateTimeline() }, fill: true)
        for (caption, key) in [("Rotate X", \GameJointRotation.x), ("Rotate Y", \GameJointRotation.y), ("Rotate Z", \GameJointRotation.z)] {
            let control = CharacterValueControl(caption + " °", value: 0, range: -180...180) { [weak self] value in
                guard let self else { return }; self.stopPreview(); self.draftRotation[keyPath: key] = value; self.previewDraftPose()
                self.status.stringValue = "Pose preview only. Press Add / Update key to save this pose at the playhead."
            }
            control.willEdit = { [weak self] in self?.stopPreview() }
            poseFields.append(control); properties.add(control, fill: true)
        }
        let keyButtons = gameRow([GameButton("◆ Add / Update key") { [weak self] in self?.addKey() }, GameButton("Remove key") { [weak self] in self?.removeKey() }])
        properties.add(keyButtons, fill: true)
        properties.add(gameRow([GameButton("◀ Previous") { [weak self] in self?.adjacentKey(-1) }, GameButton("Next ▶") { [weak self] in self?.adjacentKey(1) }, GameButton("Reset pose") { [weak self] in self?.draftRotation = GameJointRotation(); self?.syncPoseFields(); self?.previewDraftPose() }]), fill: true)
        let summary = help(""); keySummary = summary; properties.add(summary, fill: true)
        properties.add(help("Move the playhead, rotate a joint, then add a key. Each joint interpolates between its own keys. Body edits and keys stay in your game project."), fill: true)
        seek(time)
    }

    private func editClip(_ change: (inout GameAnimationClip) -> Void) {
        guard let index = rig.clips?.firstIndex(where: { $0.id == rig.activeClipID }) else { return }
        change(&rig.clips![index]); updateTimeline()
    }

    private func addPreset(_ preset: GameAnimationPreset) {
        guard (rig.clips?.count ?? 0) < 32 else { status.stringValue = "Use up to 32 animation clips per character."; return }
        stopPreview()
        let clip = preset.makeClip(rig: rig)
        rig.clips = (rig.clips ?? []) + [clip]; rig.activeClipID = clip.id; time = 0
        rebuildRenderer(); renderProperties()
        status.stringValue = "Added \(clip.name). Its pose keys are editable."
    }

    private func newClip() {
        guard (rig.clips?.count ?? 0) < 32 else { status.stringValue = "Use up to 32 animation clips per character."; return }
        stopPreview()
        var clip = GameAnimationClip(name: "Custom animation", duration: 1, loop: true)
        let poses = rig.samplePose(time: 0)
        for (joint, pose) in poses.enumerated() { clip.setKeyframe(joint: joint, time: 0, rotation: pose) }
        rig.clips = (rig.clips ?? []) + [clip]; rig.activeClipID = clip.id; time = 0
        rebuildRenderer(); renderProperties()
        status.stringValue = "New clip. Move to a later time, pose a joint, and add another key."
    }

    private func duplicateClip() {
        guard var clip = rig.selectedClip, (rig.clips?.count ?? 0) < 32 else { return }
        stopPreview(); clip.id = UUID(); clip.name = String((clip.name + " copy").prefix(80))
        for index in clip.keyframes.indices { clip.keyframes[index].id = UUID() }
        rig.clips?.append(clip); rig.activeClipID = clip.id; rebuildRenderer(); renderProperties()
    }

    private func deleteClip() {
        guard let clip = rig.selectedClip else { return }
        guard (rig.clips?.count ?? 0) > 1 else { status.stringValue = "Keep at least one clip; create another before deleting this one."; return }
        let alert = NSAlert(); alert.messageText = "Delete \(clip.name)?"; alert.informativeText = "This removes its pose keys from this draft. Cancel the studio to leave your scene unchanged."
        alert.addButton(withTitle: "Delete clip"); alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        stopPreview(); rig.clips?.removeAll { $0.id == clip.id }; rig.activeClipID = rig.clips?.first?.id; time = 0
        rebuildRenderer(); renderProperties()
    }

    private func changeDuration(_ value: Double) {
        stopPreview()
        // Scale keys with the duration; never silently discard keys beyond the new end.
        editClip { clip in
            let factor = value / clip.duration
            for index in clip.keyframes.indices { clip.keyframes[index].time *= factor }
            clip.duration = value
        }
        time = min(time, value); rebuildRenderer(); seek(time)
        status.stringValue = "Clip duration changed; all key times scaled to preserve your animation."
    }

    @objc private func changeLoop(_ button: NSButton) { stopPreview(); editClip { $0.loop = button.state == .on }; rebuildRenderer(); seek(time) }
    @objc private func scrub() { stopPreview(); seek(scrubber.doubleValue) }

    private func seek(_ value: Double) {
        time = max(0, min(rig.selectedClip?.duration ?? 1, value))
        let poses = currentPose()
        draftRotation = poses.indices.contains(selectedJoint) ? poses[selectedJoint] : GameJointRotation()
        syncPoseFields(); updatePose(); updateTimeline()
    }

    private func syncPoseFields() {
        for (field, value) in zip(poseFields, [draftRotation.x, draftRotation.y, draftRotation.z]) { field.setValue(value) }
    }

    private func previewDraftPose() {
        var poses = currentPose()
        guard poses.indices.contains(selectedJoint) else { return }
        poses[selectedJoint] = draftRotation; renderer?.poseRotations(poses)
    }

    private func updatePose() {
        if page == .animate { renderer?.poseRotations(currentPose()); renderer?.root.childNode(withName: "rig-guides", recursively: false)?.removeFromParentNode() }
        else {
            renderer?.poseRotations(Array(repeating: GameJointRotation(), count: rig.joints.count))
            if page == .rig { renderer?.guides(selected: selectedJoint) }
            else { renderer?.root.childNode(withName: "rig-guides", recursively: false)?.removeFromParentNode() }
        }
    }

    private func currentPose() -> [GameJointRotation] {
        guard var clip = rig.selectedClip else { return [GameJointRotation](repeating: GameJointRotation(), count: rig.joints.count) }
        // Playback wraps looped clips, but a paused end marker must expose its
        // authored end key rather than silently showing the first pose.
        if timer == nil, abs(time-clip.duration) < 0.000001 { clip.loop = false }
        return clip.sample(time: time, jointCount: rig.joints.count)
    }

    private func addKey() {
        stopPreview()
        guard let clip = rig.selectedClip else { return }
        guard clip.keyframes.count < 4096 || clip.keyframes.contains(where: { $0.joint == selectedJoint && abs($0.time-time) < 0.001 }) else { status.stringValue = "This clip has reached its keyframe limit."; return }
        let pose = draftRotation, joint = selectedJoint, keyTime = time
        editClip { $0.setKeyframe(joint: joint, time: keyTime, rotation: pose) }
        rebuildRenderer(); seek(time)
        status.stringValue = String(format: "Saved %@ pose at %.2f s.", rig.joints[selectedJoint].name, time)
    }

    private func removeKey() {
        stopPreview()
        let joint = selectedJoint, keyTime = time
        editClip { $0.removeKeyframe(joint: joint, time: keyTime) }
        rebuildRenderer(); seek(time)
        status.stringValue = "Removed this joint’s key at the playhead, if present."
    }

    private func adjacentKey(_ direction: Int) {
        guard let clip = rig.selectedClip else { return }
        let keys = clip.keyframes.filter { $0.joint == selectedJoint }.map(\.time).sorted()
        let next = direction < 0 ? keys.last(where: { $0 < time-0.001 }) : keys.first(where: { $0 > time+0.001 })
        if let next { stopPreview(); seek(next) }
    }

    private func togglePreview() {
        guard page == .animate, let clip = rig.selectedClip else { return }
        if timer != nil { stopPreview(); return }
        view.window?.makeFirstResponder(nil)
        if time >= clip.duration { seek(0) }
        lastTick = ProcessInfo.processInfo.systemUptime
        let timer = Timer(timeInterval: 1.0/60, repeats: true) { [weak self] _ in self?.tick() }
        self.timer = timer; RunLoop.main.add(timer, forMode: .common)
        playButton.title = "Ⅱ Pause"
        status.stringValue = "Previewing locally. Pause or scrub to edit a pose."
    }

    private func tick() {
        guard let clip = rig.selectedClip else { stopPreview(); return }
        let now = ProcessInfo.processInfo.systemUptime
        let dt = min(0.1, max(0, now-lastTick)); lastTick = now
        var next = time+dt
        if next >= clip.duration {
            if clip.loop { next = next.truncatingRemainder(dividingBy: clip.duration) }
            else { next = clip.duration; stopPreview() }
        }
        seek(next)
    }

    private func stopPreview() { timer?.invalidate(); timer = nil; if isViewLoaded { playButton?.title = "▶ Play" } }

    private func updateTimeline() {
        guard isViewLoaded else { return }
        let clip = rig.selectedClip
        timeline.duration = clip?.duration ?? 1
        timeline.keys = clip?.keyframes ?? []
        timeline.selectedJoint = selectedJoint
        timeline.jointName = rig.joints.indices.contains(selectedJoint) ? rig.joints[selectedJoint].name : "Joint"
        timeline.time = time; timeline.needsDisplay = true
        scrubber.maxValue = clip?.duration ?? 1; scrubber.doubleValue = time
        timeLabel.stringValue = String(format: "%.2f s", time)
        let count = clip?.keyframes.filter { $0.joint == selectedJoint }.count ?? 0
        keySummary?.stringValue = "\(count) keys on this joint · \(clip?.keyframes.count ?? 0) in clip\n" + (clip?.keyframes.contains { $0.joint == selectedJoint && abs($0.time-time) < 0.001 } == true ? "◆ A pose key is saved at this time." : "◇ No key here yet. Add one to save the pose.")
    }

    private func applyDraft() {
        view.window?.makeFirstResponder(nil); stopPreview(); rebuildTask?.cancel()
        if personNeedsRebuild { rebuildPerson() }
        do {
            try settings?.validate(); try rig.validate()
            guard !mesh.positions.isEmpty else { throw GameProjectError.invalid("The character has no geometry.") }
            try commit(mesh, rig, settings, texture); dismiss()
        } catch { status.stringValue = error.localizedDescription }
    }

    private func dismiss() {
        stopPreview(); rebuildTask?.cancel()
        guard let window = view.window else { return }
        if let parent = window.sheetParent { parent.endSheet(window); window.orderOut(nil) }
        else { window.close() }
    }

    #if GAME_EDITOR_CHECKS
    func checkStudioWorkflow() throws {
        _ = view
        precondition(creating && settings != nil && mesh.positions.count > 900 && rig.joints.count == 16)
        precondition(texture != nil && rig.clips?.count == 4)
        let geometry = mesh.positions
        pages.selectedSegment = Page.animate.rawValue; changePage()
        addPreset(.run)
        precondition(rig.selectedClip?.name == "Run" && timeline.keys.count == rig.selectedClip?.keyframes.count)
        precondition(timeline.keys.count > 100, "Preset keys must really appear on the track")
        newClip(); selectedJoint = 5; seek(0.5)
        let before = rig.selectedClip!.keyframes.count
        poseFields[0].checkInput("42")
        precondition(draftRotation.x == 42)
        precondition(rig.selectedClip!.keyframes.count == before, "A preview must not secretly save a pose")
        precondition(abs(Double(renderer!.root.childNode(withName: rig.joints[5].name, recursively: true)!.eulerAngles.x)-42 * .pi/180) < 0.00001)
        addKey(); precondition(rig.selectedClip!.keyframes.count == before+1)
        precondition(timeline.keys.contains { $0.joint == 5 && $0.time == 0.5 && $0.x == 42 })
        poseFields[0].checkInput("58"); addKey()
        precondition(rig.selectedClip!.keyframes.count == before+1, "Updating must not duplicate keys")
        poseFields[0].checkInput("not a number")
        precondition(draftRotation.x == 58, "Invalid numeric drafts must keep the last pose")
        adjacentKey(-1); precondition(time == 0)
        adjacentKey(1); precondition(time == 0.5)
        changeDuration(2); precondition(rig.selectedClip!.duration == 2)
        precondition(rig.selectedClip!.keyframes.contains { $0.joint == 5 && $0.time == 1 && $0.x == 58 })
        seek(1); removeKey(); precondition(rig.selectedClip!.keyframes.count == before)
        seek(2); poseFields[2].checkInput("75"); addKey()
        precondition(abs(draftRotation.z-75) < 0.001, "Scrubbing a looping clip's endpoint must expose its end key")
        let authored = rig.clips
        settings!.build = 1.3; personNeedsRebuild = true; rebuildPerson()
        precondition(mesh.positions != geometry && rig.clips == authored, "Proportion changes must retain authored animations")
        pages.selectedSegment = Page.rig.rawValue; changePage()
        let bind = rig.joints[5].x
        // Use the actual joint numeric control rather than mutating a saved rig.
        let jointField = properties.stack.arrangedSubviews.compactMap { $0 as? NSStackView }.flatMap(\.arrangedSubviews).compactMap { $0 as? GameNumber }.first!
        jointField.stringValue = String(bind+0.02)
        jointField.controlTextDidEndEditing(Notification(name: NSControl.textDidEndEditingNotification, object: jointField))
        precondition(abs(rig.joints[5].x-bind-0.02) < 0.00001)
        pages.selectedSegment = Page.person.rawValue; changePage()
        let fitted = rig.joints
        let well = properties.stack.arrangedSubviews.compactMap { $0 as? NSStackView }.flatMap(\.arrangedSubviews).compactMap { $0 as? GameColourWell }.first!
        well.color = .red
        if let action = well.action { NSApp.sendAction(action, to: well.target, from: well) }
        precondition(settings!.skinColour == "#FF0000" && rig.joints == fitted, "Colour changes must never reset fitted joints")
        pages.selectedSegment = Page.animate.rawValue; changePage()
        togglePreview(); precondition(timer != nil)
        poseFields[0].checkBeginEditing(); precondition(timer == nil, "Numeric editing must pause the player before it overwrites the field")
        let checkpoint = rig
        duplicateClip(); precondition(rig.clips!.count == checkpoint.clips!.count+1 && rig.selectedClip!.id != checkpoint.activeClipID)
        try rig.validate(); try settings!.validate()
        print("PASS: Character Studio presets, numeric pose draft, keys/dots/update/remove, end pose, duration scaling, body edits, rig fitting, palette and playback pause")
    }

    func checkImportedDraft() {
        _ = view
        precondition(!creating && settings == nil && !pages.isEnabled(forSegment: 0))
        let original = mesh.positions
        pages.selectedSegment = Page.animate.rawValue; changePage(); addPreset(.wave)
        precondition(mesh.positions == original && rig.selectedClip?.name == "Wave")
        dismiss()
    }

    func checkCommitDraft() { applyDraft() }
    func checkCancelDraft() { dismiss() }
    var checkErrorMessage: String { status.stringValue }

    func checkLayoutAndSnapshot(pageIndex: Int, width: Int, height: Int, directory: URL) throws {
        pages.selectedSegment = pageIndex; changePage()
        if page == .animate { selectedJoint = 5; seek((rig.selectedClip?.duration ?? 1)/4) }
        view.window!.setContentSize(NSSize(width: width, height: height))
        view.window!.layoutIfNeeded(); view.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        precondition(sceneView.bounds.width >= 500 && sceneView.bounds.height >= 175, "Preview must remain usable at the minimum size")
        precondition(view.bounds.contains(commitButton.convert(commitButton.bounds, to: view)), "Apply must remain visible")
        precondition(view.bounds.contains(properties.convert(properties.bounds, to: view)), "Inspector must fit the window")
        for child in properties.stack.arrangedSubviews {
            let rectangle = child.convert(child.bounds, to: properties.stack)
            // NSTextField's alignment rectangle excludes two pixels of its
            // backing frame on each side; that is not overflowing label text.
            let allowance: CGFloat = child is NSTextField ? 3 : 1
            if rectangle.minX < -allowance || rectangle.maxX > properties.stack.bounds.width+allowance { print("OVERFLOW", pageIndex, width, child, rectangle, "stack", properties.stack.bounds) }
            precondition(rectangle.minX >= -allowance && rectangle.maxX <= properties.stack.bounds.width+allowance, "An inspector row overflows horizontally")
        }
        if let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
            view.cacheDisplay(in: view.bounds, to: bitmap)
            try bitmap.representation(using: .png, properties: [:])!.write(to: directory.appendingPathComponent("studio-\(pageIndex)-\(width).png"))
        }
        let image = sceneView.snapshot()
        if let data = image.tiffRepresentation, let bitmap = NSBitmapImageRep(data: data) {
            precondition(bitmap.pixelsWide > 100 && bitmap.pixelsHigh > 100)
            try bitmap.representation(using: .png, properties: [:])!.write(to: directory.appendingPathComponent("person-\(pageIndex)-\(width).png"))
        }
    }
    #endif
}

private final class CharacterPreviewView: SCNView {
    var pickingJoints = false
    var pickJoint: ((Int) -> Void)?
    private var pickedJoint = false
    override func mouseDown(with event: NSEvent) {
        pickedJoint = false
        if pickingJoints, !event.modifierFlags.contains(.option) {
            let point = convert(event.locationInWindow, from: nil)
            for hit in hitTest(point, options: [.searchMode: SCNHitTestSearchMode.all.rawValue]) {
                if let name = hit.node.name, name.hasPrefix("rig-joint-"), let index = Int(name.dropFirst(10)) {
                    pickedJoint = true; pickJoint?(index); return
                }
            }
        }
        super.mouseDown(with: event)
    }
    override func mouseDragged(with event: NSEvent) { if !pickedJoint { super.mouseDragged(with: event) } }
    override func mouseUp(with event: NSEvent) { if !pickedJoint { super.mouseUp(with: event) }; pickedJoint = false }
}

/// One control synchronises its slider and numeric entry without rebuilding the
/// inspector during a gesture. Programmatic playhead changes never call changed.
private final class CharacterValueControl: NSStackView, NSTextFieldDelegate {
    var willEdit: (() -> Void)?
    private let slider = NSSlider()
    private let number = NSTextField()
    private let range: ClosedRange<Double>
    private var acceptedValue: Double
    private let changed: (Double) -> Void
    init(_ caption: String, value: Double, range: ClosedRange<Double>, changed: @escaping (Double) -> Void) {
        self.range = range; self.changed = changed; acceptedValue = value
        super.init(frame: .zero)
        orientation = .vertical; alignment = .leading; spacing = 5
        let label = gameLabel(caption, strong: true)
        number.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular); number.alignment = .right
        number.delegate = self; number.widthAnchor.constraint(equalToConstant: 66).isActive = true
        number.setAccessibilityLabel(caption)
        slider.minValue = range.lowerBound; slider.maxValue = range.upperBound; slider.isContinuous = true
        slider.target = self; slider.action = #selector(sliderChanged); slider.setAccessibilityLabel(caption)
        let row = gameRow([slider, number]); addArrangedSubview(label); addArrangedSubview(row)
        row.widthAnchor.constraint(equalTo: widthAnchor).isActive = true
        setValue(value)
    }
    required init?(coder: NSCoder) { fatalError() }
    func setValue(_ value: Double) { acceptedValue = value; slider.doubleValue = value; number.stringValue = String(format: "%.2f", value) }
    @objc private func sliderChanged() { willEdit?(); setValue(slider.doubleValue); changed(acceptedValue) }
    func controlTextDidBeginEditing(_ obj: Notification) { willEdit?() }
    func controlTextDidEndEditing(_ obj: Notification) {
        guard let value = Double(number.stringValue), value.isFinite, range.contains(value) else { setValue(acceptedValue); NSSound.beep(); return }
        setValue(value); changed(value)
    }
    #if GAME_EDITOR_CHECKS
    func checkInput(_ text: String) {
        number.stringValue = text
        controlTextDidEndEditing(Notification(name: NSControl.textDidEndEditingNotification, object: number))
    }
    func checkBeginEditing() { controlTextDidBeginEditing(Notification(name: NSControl.textDidBeginEditingNotification, object: number)) }
    #endif
}

private final class CharacterTextField: NSTextField, NSTextFieldDelegate {
    private var previous: String
    private let changed: (String) -> Void
    init(_ text: String, changed: @escaping (String) -> Void) {
        previous = text; self.changed = changed; super.init(frame: .zero); stringValue = text; delegate = self
    }
    required init?(coder: NSCoder) { fatalError() }
    func controlTextDidEndEditing(_ obj: Notification) {
        let value = stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { stringValue = previous; return }
        stringValue = String(value.prefix(80)); previous = stringValue; changed(stringValue)
    }
}

/// A compact, real keyframe track: all-joint markers above the selected joint,
/// clickable keys, and an always-visible playhead. It is not a decorative graph.
private final class CharacterTimelineView: NSView {
    override var isFlipped: Bool { true }
    var duration: Double = 1
    var time: Double = 0
    var selectedJoint = 0
    var jointName = "Joint"
    var keys: [GameJointKeyframe] = []
    var changed: ((Double) -> Void)?
    private let gutter: CGFloat = 112
    private var trackWidth: CGFloat { max(1, bounds.width-gutter-14) }
    private func x(_ value: Double) -> CGFloat { gutter + CGFloat(value/max(0.1, duration))*trackWidth }
    override func draw(_ dirtyRect: NSRect) {
        NSColor(calibratedWhite: 0.105, alpha: 1).setFill(); bounds.fill()
        NSColor(calibratedWhite: 0.14, alpha: 1).setFill(); NSRect(x: 0, y: 36, width: bounds.width, height: 37).fill()
        let text: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .regular), .foregroundColor: NSColor.secondaryLabelColor]
        let labelText: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 11, weight: .medium), .foregroundColor: NSColor.labelColor]
        ("All joints" as NSString).draw(in: NSRect(x: 10, y: 48, width: 96, height: 16), withAttributes: labelText)
        (jointName as NSString).draw(in: NSRect(x: 10, y: 87, width: 96, height: 16), withAttributes: labelText)
        for index in 0...4 {
            let value = duration*Double(index)/4, coordinate = x(value)
            NSColor(calibratedWhite: 0.22, alpha: 1).setStroke()
            let line = NSBezierPath(); line.move(to: NSPoint(x: coordinate, y: 29)); line.line(to: NSPoint(x: coordinate, y: bounds.height)); line.stroke()
            (String(format: "%.2fs", value) as NSString).draw(at: NSPoint(x: coordinate-(index == 4 ? 35 : 0), y: 9), withAttributes: text)
        }
        let unique = Set(keys.map { Int(($0.time*10000).rounded()) }).sorted()
        for value in unique { diamond(at: NSPoint(x: x(Double(value)/10000), y: 55), colour: .secondaryLabelColor, size: 4) }
        for key in keys where key.joint == selectedJoint {
            diamond(at: NSPoint(x: x(key.time), y: 93), colour: abs(key.time-time) < 0.001 ? .white : .systemTeal, size: 6)
        }
        NSColor.systemRed.setStroke(); let playhead = NSBezierPath(); playhead.lineWidth = 1.5
        playhead.move(to: NSPoint(x: x(time), y: 28)); playhead.line(to: NSPoint(x: x(time), y: bounds.height)); playhead.stroke()
        diamond(at: NSPoint(x: x(time), y: 29), colour: .systemRed, size: 5)
    }
    private func diamond(at point: NSPoint, colour: NSColor, size: CGFloat) {
        colour.setFill(); let path = NSBezierPath()
        path.move(to: NSPoint(x: point.x, y: point.y-size)); path.line(to: NSPoint(x: point.x+size, y: point.y))
        path.line(to: NSPoint(x: point.x, y: point.y+size)); path.line(to: NSPoint(x: point.x-size, y: point.y)); path.close(); path.fill()
    }
    override func mouseDown(with event: NSEvent) { seek(event, snap: true) }
    override func mouseDragged(with event: NSEvent) { seek(event, snap: false) }
    private func seek(_ event: NSEvent, snap: Bool) {
        let point = convert(event.locationInWindow, from: nil)
        guard point.x >= gutter else { return }
        var value = max(0, min(duration, Double((point.x-gutter)/trackWidth)*duration))
        let candidates = point.y >= 73 ? keys.filter { $0.joint == selectedJoint } : keys
        if snap, let key = candidates.min(by: { abs(x($0.time)-point.x) < abs(x($1.time)-point.x) }), abs(x(key.time)-point.x) <= 8 { value = key.time }
        changed?(value)
    }
}
