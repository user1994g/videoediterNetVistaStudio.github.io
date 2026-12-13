import Cocoa
import AVKit
import AVFoundation
import UniformTypeIdentifiers
import CoreImage

/// The Program Monitor is a picture surface, not a playback button. All
/// playback and inspection actions live in the dedicated bar below it.
private final class PassiveProgramPlayerView: AVPlayerView {
    override var acceptsFirstResponder: Bool { false }
    override func hitTest(_ point: NSPoint) -> NSView? { bounds.contains(point) ? self : nil }
    override func mouseDown(with event: NSEvent) {}
    override func mouseDragged(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) {}
    override func rightMouseDown(with event: NSEvent) {}
}

extension NSPasteboard.PasteboardType {
    static let netVistaAsset = NSPasteboard.PasteboardType("local.netvista-studio.media-asset")
}

enum MediaKind: String, Codable { case video, audio }

enum KeyframeInterpolation: String, Codable, CaseIterable {
    case hold, linear, easeIn, easeOut, easeInOut

    static let editorChoices: [KeyframeInterpolation] = [.easeInOut, .easeIn, .easeOut, .linear, .hold]
    var title: String {
        switch self {
        case .hold: return "Hold"
        case .linear: return "Linear"
        case .easeIn: return "Ease In"
        case .easeOut: return "Ease Out"
        case .easeInOut: return "Ease In / Out"
        }
    }
}

enum AnimatableProperty: String, Codable, CaseIterable {
    case positionX, positionY, scale, rotation, opacity
    case brightness, contrast, saturation, gamma, temperature, tint, exposure, highlights, shadows, vibrance, hue
    case blurRadius, sharpenAmount, vignetteIntensity, monochromeAmount, sepiaAmount
    case cropLeft, cropRight, cropTop, cropBottom
    case ultraKeyTolerance, ultraKeySoftness, ultraKeyChoke, ultraKeySpill
    case volume

    var title: String {
        switch self {
        case .positionX: return "Position X"
        case .positionY: return "Position Y"
        case .scale: return "Scale"
        case .rotation: return "Rotation"
        case .opacity: return "Opacity"
        case .brightness: return "Brightness"
        case .contrast: return "Contrast"
        case .saturation: return "Saturation"
        case .gamma: return "Gamma"
        case .temperature: return "Temperature"
        case .tint: return "Tint"
        case .exposure: return "Exposure"
        case .highlights: return "Highlights"
        case .shadows: return "Shadows"
        case .vibrance: return "Vibrance"
        case .hue: return "Hue"
        case .blurRadius: return "Blur"
        case .sharpenAmount: return "Sharpen"
        case .vignetteIntensity: return "Vignette"
        case .monochromeAmount: return "Monochrome"
        case .sepiaAmount: return "Sepia"
        case .cropLeft: return "Crop Left"
        case .cropRight: return "Crop Right"
        case .cropTop: return "Crop Top"
        case .cropBottom: return "Crop Bottom"
        case .ultraKeyTolerance: return "Ultra Key Tolerance"
        case .ultraKeySoftness: return "Ultra Key Soften"
        case .ultraKeyChoke: return "Ultra Key Choke"
        case .ultraKeySpill: return "Ultra Key Spill"
        case .volume: return "Volume"
        }
    }
}

struct ScalarKeyframe: Codable, Equatable, Identifiable {
    var id: UUID = UUID()
    var time: Double
    var value: Double
    var interpolation: KeyframeInterpolation = .linear
}

struct AnimationChannel: Codable, Equatable {
    var property: AnimatableProperty
    var keyframes: [ScalarKeyframe] = []
}

struct ClipAnimation: Codable, Equatable {
    var channels: [AnimationChannel] = []

    func value(for property: AnimatableProperty, at localTime: Double, fallback: Double) -> Double {
        guard let channel = channels.first(where: { $0.property == property }) else { return fallback }
        let frames = channel.keyframes.sorted { $0.time < $1.time }
        guard let previous = frames.last(where: { $0.time <= localTime + (1.0 / 60.0) }) else { return frames.first?.value ?? fallback }
        guard let following = frames.first(where: { $0.time > previous.time + (1.0 / 60.0) }) else { return previous.value }
        let span = following.time - previous.time
        guard span > 0 else { return following.value }
        let linear = min(1, max(0, (localTime - previous.time) / span))
        switch previous.interpolation {
        case .hold: return previous.value
        case .linear: return previous.value + (following.value - previous.value) * linear
        case .easeIn:
            let eased = linear * linear * linear
            return previous.value + (following.value - previous.value) * eased
        case .easeOut:
            let inverse = 1 - linear
            let eased = 1 - inverse * inverse * inverse
            return previous.value + (following.value - previous.value) * eased
        case .easeInOut:
            let eased = linear * linear * (3 - 2 * linear)
            return previous.value + (following.value - previous.value) * eased
        }
    }

    mutating func setKeyframe(property: AnimatableProperty, time: Double, value: Double, interpolation: KeyframeInterpolation = .linear) {
        let snappedTime = max(0, (time * 30).rounded() / 30)
        if let index = channels.firstIndex(where: { $0.property == property }) {
            if let frame = channels[index].keyframes.firstIndex(where: { abs($0.time - snappedTime) < (1.0 / 60.0) }) {
                channels[index].keyframes[frame].value = value
                channels[index].keyframes[frame].interpolation = interpolation
            } else {
                channels[index].keyframes.append(ScalarKeyframe(time: snappedTime, value: value, interpolation: interpolation))
                channels[index].keyframes.sort { $0.time < $1.time }
            }
        } else {
            channels.append(AnimationChannel(property: property, keyframes: [ScalarKeyframe(time: snappedTime, value: value, interpolation: interpolation)]))
        }
    }

    mutating func removeKeyframe(property: AnimatableProperty, near time: Double) {
        guard let index = channels.firstIndex(where: { $0.property == property }) else { return }
        channels[index].keyframes.removeAll { abs($0.time - time) < (1.0 / 60.0) }
        if channels[index].keyframes.isEmpty { channels.remove(at: index) }
    }
}

struct ClipTransform: Codable, Equatable {
    var positionX: Double = 0
    var positionY: Double = 0
    var scale: Double = 1
    var rotation: Double = 0
    var opacity: Double = 1
}

struct ColorExtras: Codable, Equatable {
    var exposure: Double = 0
    var tint: Double = 0
    var highlights: Double = 0
    var shadows: Double = 0
    var vibrance: Double = 0
    var hue: Double = 0
    var lift: ColorWheelAdjustment = .init()
    var midtones: ColorWheelAdjustment = .init()
    var gain: ColorWheelAdjustment = .init()
    var cubeLUT: ClipLUTSettings?
    /// Non-destructive Resolve-style grade nodes. An empty list preserves the
    /// legacy Beta project behaviour and keeps older project files readable.
    var gradeNodes: [GradeNode] = []

    init(exposure: Double = 0, tint: Double = 0, highlights: Double = 0, shadows: Double = 0, vibrance: Double = 0, hue: Double = 0, lift: ColorWheelAdjustment = .init(), midtones: ColorWheelAdjustment = .init(), gain: ColorWheelAdjustment = .init(), cubeLUT: ClipLUTSettings? = nil, gradeNodes: [GradeNode] = []) {
        self.exposure = exposure; self.tint = tint; self.highlights = highlights; self.shadows = shadows; self.vibrance = vibrance; self.hue = hue
        self.lift = lift; self.midtones = midtones; self.gain = gain
        self.cubeLUT = cubeLUT
        self.gradeNodes = gradeNodes
    }

    private enum CodingKeys: String, CodingKey { case exposure, tint, highlights, shadows, vibrance, hue, lift, midtones, gain, cubeLUT, gradeNodes }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        exposure = try c.decodeIfPresent(Double.self, forKey: .exposure) ?? 0
        tint = try c.decodeIfPresent(Double.self, forKey: .tint) ?? 0
        highlights = try c.decodeIfPresent(Double.self, forKey: .highlights) ?? 0
        shadows = try c.decodeIfPresent(Double.self, forKey: .shadows) ?? 0
        vibrance = try c.decodeIfPresent(Double.self, forKey: .vibrance) ?? 0
        hue = try c.decodeIfPresent(Double.self, forKey: .hue) ?? 0
        lift = try c.decodeIfPresent(ColorWheelAdjustment.self, forKey: .lift) ?? .init()
        midtones = try c.decodeIfPresent(ColorWheelAdjustment.self, forKey: .midtones) ?? .init()
        gain = try c.decodeIfPresent(ColorWheelAdjustment.self, forKey: .gain) ?? .init()
        cubeLUT = try c.decodeIfPresent(ClipLUTSettings.self, forKey: .cubeLUT)
        gradeNodes = try c.decodeIfPresent([GradeNode].self, forKey: .gradeNodes) ?? []
    }
}

struct ClipCrop: Codable, Equatable {
    var left = 0.0
    var right = 0.0
    var top = 0.0
    var bottom = 0.0
}

enum ClipBlendMode: String, Codable, CaseIterable {
    case normal, multiply, screen, overlay, softLight, add
    var title: String {
        switch self {
        case .normal: return "Normal"
        case .multiply: return "Multiply"
        case .screen: return "Screen"
        case .overlay: return "Overlay"
        case .softLight: return "Soft Light"
        case .add: return "Linear Dodge (Add)"
        }
    }
}

/// The reorderable image-processing effects in a clip's visual pipeline.
/// Motion, opacity, crop and Ultra Key remain fixed pipeline stages because
/// they control geometry/compositing rather than a Core Image look.
enum VideoEffectKind: String, Codable, CaseIterable, Hashable {
    case monochrome, sepia, blur, sharpen, vignette

    static let defaultOrder: [VideoEffectKind] = [.monochrome, .sepia, .blur, .sharpen, .vignette]

    var title: String {
        switch self {
        case .monochrome: return "Monochrome"
        case .sepia: return "Sepia"
        case .blur: return "Gaussian Blur"
        case .sharpen: return "Sharpen"
        case .vignette: return "Vignette"
        }
    }
}

struct ClipEffects: Codable, Equatable {
    var blurRadius: Double = 0
    var sharpenAmount: Double = 0
    var vignetteIntensity: Double = 0
    var monochromeAmount: Double = 0
    var sepiaAmount: Double = 0
    var crop = ClipCrop()
    var ultraKey = UltraKeySettings()
    var blendMode: ClipBlendMode = .normal
    var effectOrder: [VideoEffectKind] = VideoEffectKind.defaultOrder

    private enum CodingKeys: String, CodingKey {
        case blurRadius, sharpenAmount, vignetteIntensity, monochromeAmount, sepiaAmount, crop, ultraKey, blendMode, effectOrder
    }

    init() {}
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        blurRadius = try c.decodeIfPresent(Double.self, forKey: .blurRadius) ?? 0
        sharpenAmount = try c.decodeIfPresent(Double.self, forKey: .sharpenAmount) ?? 0
        vignetteIntensity = try c.decodeIfPresent(Double.self, forKey: .vignetteIntensity) ?? 0
        monochromeAmount = try c.decodeIfPresent(Double.self, forKey: .monochromeAmount) ?? 0
        sepiaAmount = try c.decodeIfPresent(Double.self, forKey: .sepiaAmount) ?? 0
        crop = try c.decodeIfPresent(ClipCrop.self, forKey: .crop) ?? .init()
        ultraKey = try c.decodeIfPresent(UltraKeySettings.self, forKey: .ultraKey) ?? .init()
        blendMode = try c.decodeIfPresent(ClipBlendMode.self, forKey: .blendMode) ?? .normal
        let savedOrder = try c.decodeIfPresent([VideoEffectKind].self, forKey: .effectOrder) ?? []
        effectOrder = ClipEffects.normalizedOrder(savedOrder)
    }

    static func normalizedOrder(_ order: [VideoEffectKind]) -> [VideoEffectKind] {
        var seen = Set<VideoEffectKind>()
        let unique = order.filter { seen.insert($0).inserted }
        return unique + VideoEffectKind.defaultOrder.filter { !seen.contains($0) }
    }
}

/// Transient values used by the floating Color Studio window.  They deliberately
/// stay separate from the saved model until the user presses Apply.
struct ColorControlValues: Equatable {
    var brightness = 0.0
    var contrast = 1.0
    var saturation = 1.0
    var gamma = 1.0
    var temperature = 6500.0
    var exposure = 0.0
    var tint = 0.0
    var highlights = 0.0
    var shadows = 0.0
    var vibrance = 0.0
    var hue = 0.0
    var lift = ColorWheelAdjustment()
    var midtones = ColorWheelAdjustment()
    var gain = ColorWheelAdjustment()
    var cubeLUT: ClipLUTSettings?
    var gradeNodes: [GradeNode] = []

    init() {}
    init(_ clip: TimelineClip) {
        brightness = clip.brightness; contrast = clip.contrast; saturation = clip.saturation; gamma = clip.gamma; temperature = clip.temperature
        exposure = clip.colorExtras.exposure; tint = clip.colorExtras.tint; highlights = clip.colorExtras.highlights; shadows = clip.colorExtras.shadows; vibrance = clip.colorExtras.vibrance; hue = clip.colorExtras.hue
        lift = clip.colorExtras.lift; midtones = clip.colorExtras.midtones; gain = clip.colorExtras.gain
        cubeLUT = clip.colorExtras.cubeLUT; gradeNodes = clip.colorExtras.gradeNodes
    }
}

/// Builds a smooth three-way tonal curve. Lift has its strongest influence at
/// black, midtones peak around 50%, and gain has its strongest influence near
/// white. The polynomial form is fast enough for the live Core Image preview.
func applyingThreeWayColorWheels(to image: CIImage, extras: ColorExtras) -> CIImage {
    let wheels = [extras.lift, extras.midtones, extras.gain]
    guard wheels.contains(where: { abs($0.red) > 0.000_01 || abs($0.green) > 0.000_01 || abs($0.blue) > 0.000_01 || abs($0.master) > 0.000_01 }) else { return image }

    func coefficients(_ channel: KeyPath<ColorWheelAdjustment, Double>) -> CIVector {
        let lift = extras.lift[keyPath: channel] + extras.lift.master
        let middle = extras.midtones[keyPath: channel] + extras.midtones.master
        let gain = extras.gain[keyPath: channel] + extras.gain.master
        // x + lift(1-x)^2 + middle(4x(1-x)) + gain(x^2)
        return CIVector(x: lift, y: 1 - 2 * lift + 4 * middle, z: lift - 4 * middle + gain, w: 0)
    }

    return image.applyingFilter("CIColorPolynomial", parameters: [
        "inputRedCoefficients": coefficients(\.red),
        "inputGreenCoefficients": coefficients(\.green),
        "inputBlueCoefficients": coefficients(\.blue),
        "inputAlphaCoefficients": CIVector(x: 0, y: 1, z: 0, w: 0)
    ])
}

/// A lock-protected grade snapshot read by AVFoundation's render queue. Wheel
/// drags update this value in place, avoiding an expensive AVPlayerItem rebuild
/// for every mouse event while keeping Core Image rendering thread-safe.
private final class LiveGradePreviewState: @unchecked Sendable {
    let sourceURL: URL
    let clipID: UUID
    private let lock = NSLock()
    private var storedClip: TimelineClip

    init(sourceURL: URL, clip: TimelineClip) {
        self.sourceURL = sourceURL.standardizedFileURL
        clipID = clip.id
        storedClip = clip
    }

    func update(_ clip: TimelineClip) {
        lock.lock(); storedClip = clip; lock.unlock()
    }

    func clip() -> TimelineClip {
        lock.lock(); defer { lock.unlock() }; return storedClip
    }
}

/// Transient transform/effect values for the floating Effects Studio window.
struct EffectControlValues: Equatable {
    var transform = ClipTransform()
    var effects = ClipEffects()

    init() {}
    init(_ clip: TimelineClip) { transform = clip.transform; effects = clip.effects }
}

struct MediaAsset: Codable, Equatable {
    let id: UUID
    var name: String
    var url: URL
    var kind: MediaKind
    var duration: Double
    var hasAudio: Bool
    init(id: UUID = UUID(), name: String, url: URL, kind: MediaKind = .video, duration: Double = 6, hasAudio: Bool = true) { self.id = id; self.name = name; self.url = url; self.kind = kind; self.duration = duration; self.hasAudio = hasAudio }
    enum CodingKeys: String, CodingKey { case id, name, url, kind, duration, hasAudio }
    init(from decoder: Decoder) throws { let c = try decoder.container(keyedBy: CodingKeys.self); id = try c.decode(UUID.self, forKey: .id); name = try c.decode(String.self, forKey: .name); url = try c.decode(URL.self, forKey: .url); kind = try c.decodeIfPresent(MediaKind.self, forKey: .kind) ?? .video; duration = try c.decodeIfPresent(Double.self, forKey: .duration) ?? 6; hasAudio = try c.decodeIfPresent(Bool.self, forKey: .hasAudio) ?? true }
}

struct TimelineClip: Codable, Equatable {
    var id: UUID
    let assetID: UUID
    var name: String
    var url: URL
    var inPoint: Double
    var outPoint: Double
    var timelineStart: Double
    var track: Int
    var brightness: Double
    var contrast: Double
    var saturation: Double
    var gamma: Double
    var temperature: Double
    var volume: Double
    var transform: ClipTransform
    var colorExtras: ColorExtras
    var effects: ClipEffects
    var animation: ClipAnimation
    var kind: MediaKind
    var groupID: UUID?
    /// Links a rendered proxy clip back to its fully editable native 3D scene.
    var sceneID: UUID?

    init(id: UUID = UUID(), assetID: UUID, name: String, url: URL, inPoint: Double = 0, outPoint: Double = 0, timelineStart: Double = 0, track: Int = 0, brightness: Double = 0, contrast: Double = 1, saturation: Double = 1, gamma: Double = 1, temperature: Double = 6500, volume: Double = 1, transform: ClipTransform = .init(), colorExtras: ColorExtras = .init(), effects: ClipEffects = .init(), animation: ClipAnimation = .init(), kind: MediaKind = .video, groupID: UUID? = nil, sceneID: UUID? = nil) {
        self.id = id; self.assetID = assetID; self.name = name; self.url = url; self.inPoint = inPoint; self.outPoint = outPoint; self.timelineStart = timelineStart; self.track = track; self.brightness = brightness; self.contrast = contrast; self.saturation = saturation; self.gamma = gamma; self.temperature = temperature; self.volume = volume; self.transform = transform; self.colorExtras = colorExtras; self.effects = effects; self.animation = animation; self.kind = kind; self.groupID = groupID; self.sceneID = sceneID
    }
    enum CodingKeys: String, CodingKey { case id, assetID, name, url, inPoint, outPoint, timelineStart, track, brightness, contrast, saturation, gamma, temperature, volume, transform, colorExtras, effects, animation, kind, groupID, sceneID }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id); assetID = try c.decode(UUID.self, forKey: .assetID); name = try c.decode(String.self, forKey: .name); url = try c.decode(URL.self, forKey: .url)
        inPoint = try c.decodeIfPresent(Double.self, forKey: .inPoint) ?? 0; outPoint = try c.decodeIfPresent(Double.self, forKey: .outPoint) ?? 0; timelineStart = try c.decodeIfPresent(Double.self, forKey: .timelineStart) ?? 0; track = try c.decodeIfPresent(Int.self, forKey: .track) ?? 0; brightness = try c.decodeIfPresent(Double.self, forKey: .brightness) ?? 0; contrast = try c.decodeIfPresent(Double.self, forKey: .contrast) ?? 1; saturation = try c.decodeIfPresent(Double.self, forKey: .saturation) ?? 1; gamma = try c.decodeIfPresent(Double.self, forKey: .gamma) ?? 1; temperature = try c.decodeIfPresent(Double.self, forKey: .temperature) ?? 6500; volume = try c.decodeIfPresent(Double.self, forKey: .volume) ?? 1; transform = try c.decodeIfPresent(ClipTransform.self, forKey: .transform) ?? .init(); colorExtras = try c.decodeIfPresent(ColorExtras.self, forKey: .colorExtras) ?? .init(); effects = try c.decodeIfPresent(ClipEffects.self, forKey: .effects) ?? .init(); animation = try c.decodeIfPresent(ClipAnimation.self, forKey: .animation) ?? .init(); kind = try c.decodeIfPresent(MediaKind.self, forKey: .kind) ?? .video; groupID = try c.decodeIfPresent(UUID.self, forKey: .groupID); sceneID = try c.decodeIfPresent(UUID.self, forKey: .sceneID)
    }
}

extension TimelineClip {
    func localTime(at timelineTime: Double) -> Double {
        min(max(0, outPoint - inPoint), max(0, timelineTime - timelineStart))
    }

    func baseValue(for property: AnimatableProperty) -> Double {
        switch property {
        case .positionX: return transform.positionX
        case .positionY: return transform.positionY
        case .scale: return transform.scale
        case .rotation: return transform.rotation
        case .opacity: return transform.opacity
        case .brightness: return brightness
        case .contrast: return contrast
        case .saturation: return saturation
        case .gamma: return gamma
        case .temperature: return temperature
        case .tint: return colorExtras.tint
        case .exposure: return colorExtras.exposure
        case .highlights: return colorExtras.highlights
        case .shadows: return colorExtras.shadows
        case .vibrance: return colorExtras.vibrance
        case .hue: return colorExtras.hue
        case .blurRadius: return effects.blurRadius
        case .sharpenAmount: return effects.sharpenAmount
        case .vignetteIntensity: return effects.vignetteIntensity
        case .monochromeAmount: return effects.monochromeAmount
        case .sepiaAmount: return effects.sepiaAmount
        case .cropLeft: return effects.crop.left
        case .cropRight: return effects.crop.right
        case .cropTop: return effects.crop.top
        case .cropBottom: return effects.crop.bottom
        case .ultraKeyTolerance: return effects.ultraKey.tolerance
        case .ultraKeySoftness: return effects.ultraKey.soften
        case .ultraKeyChoke: return effects.ultraKey.choke
        case .ultraKeySpill: return effects.ultraKey.spill
        case .volume: return volume
        }
    }

    mutating func setBaseValue(_ value: Double, for property: AnimatableProperty) {
        switch property {
        case .positionX: transform.positionX = value
        case .positionY: transform.positionY = value
        case .scale: transform.scale = value
        case .rotation: transform.rotation = value
        case .opacity: transform.opacity = value
        case .brightness: brightness = value
        case .contrast: contrast = value
        case .saturation: saturation = value
        case .gamma: gamma = value
        case .temperature: temperature = value
        case .tint: colorExtras.tint = value
        case .exposure: colorExtras.exposure = value
        case .highlights: colorExtras.highlights = value
        case .shadows: colorExtras.shadows = value
        case .vibrance: colorExtras.vibrance = value
        case .hue: colorExtras.hue = value
        case .blurRadius: effects.blurRadius = value
        case .sharpenAmount: effects.sharpenAmount = value
        case .vignetteIntensity: effects.vignetteIntensity = value
        case .monochromeAmount: effects.monochromeAmount = value
        case .sepiaAmount: effects.sepiaAmount = value
        case .cropLeft: effects.crop.left = value
        case .cropRight: effects.crop.right = value
        case .cropTop: effects.crop.top = value
        case .cropBottom: effects.crop.bottom = value
        case .ultraKeyTolerance: effects.ultraKey.tolerance = value
        case .ultraKeySoftness: effects.ultraKey.soften = value
        case .ultraKeyChoke: effects.ultraKey.choke = value
        case .ultraKeySpill: effects.ultraKey.spill = value
        case .volume: volume = value
        }
    }

    func value(for property: AnimatableProperty, at timelineTime: Double) -> Double {
        animation.value(for: property, at: localTime(at: timelineTime), fallback: baseValue(for: property))
    }

    /// Keeps animation attached to the visible picture when a clip is cut.  Keyframes
    /// are clip-local, so the right hand side is rebased to zero seconds.
    func splitAnimation(at localCut: Double) -> (left: ClipAnimation, right: ClipAnimation) {
        var left = ClipAnimation()
        var right = ClipAnimation()
        let cut = max(0, localCut)
        for channel in animation.channels {
            let valueAtCut = animation.value(for: channel.property, at: cut, fallback: baseValue(for: channel.property))
            var leftFrames = channel.keyframes.filter { $0.time < cut - (1.0 / 60.0) }
            leftFrames.append(ScalarKeyframe(time: cut, value: valueAtCut, interpolation: .linear))
            leftFrames.sort { $0.time < $1.time }

            var rightFrames = channel.keyframes
                .filter { $0.time > cut + (1.0 / 60.0) }
                .map { frame -> ScalarKeyframe in
                    var rebased = frame
                    rebased.id = UUID()
                    rebased.time -= cut
                    return rebased
                }
            rightFrames.insert(ScalarKeyframe(time: 0, value: valueAtCut, interpolation: .linear), at: 0)
            left.channels.append(AnimationChannel(property: channel.property, keyframes: leftFrames))
            right.channels.append(AnimationChannel(property: channel.property, keyframes: rightFrames))
        }
        return (left, right)
    }
}

struct StoredScene: Codable, Equatable, Identifiable {
    var id: UUID
    var document: NetVistaSceneDocument
    /// A rendered movie is optional. Editable scenes can live in a project
    /// before (or without ever) becoming timeline clips.
    var renderedURL: URL?
    var mediaAssetID: UUID

    init(id: UUID = UUID(), document: NetVistaSceneDocument, renderedURL: URL? = nil, mediaAssetID: UUID = UUID()) {
        self.id = id
        self.document = document
        self.renderedURL = renderedURL
        self.mediaAssetID = mediaAssetID
    }
}

struct ProjectFile: Codable {
    var schemaVersion: Int
    var title: String
    var media: [MediaAsset]
    var timeline: [TimelineClip]
    var scenes: [StoredScene]

    init(title: String, media: [MediaAsset], timeline: [TimelineClip], scenes: [StoredScene]) {
        // Schema 5 adds crop and native Ultra Key settings. Custom decoders
        // preserve projects made before those effects existed.
        schemaVersion = 5
        self.title = title
        self.media = media
        self.timeline = timeline
        self.scenes = scenes
    }

    enum CodingKeys: String, CodingKey { case schemaVersion, title, media, timeline, scenes }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        title = try c.decode(String.self, forKey: .title)
        media = try c.decodeIfPresent([MediaAsset].self, forKey: .media) ?? []
        timeline = try c.decodeIfPresent([TimelineClip].self, forKey: .timeline) ?? []
        scenes = try c.decodeIfPresent([StoredScene].self, forKey: .scenes) ?? []
        if schemaVersion < 4 {
            // Earlier projects encoded A1/A2 as tracks 2/3. In schema 4 each
            // media type has its own zero-based track namespace.
            for index in timeline.indices where timeline[index].kind == .audio {
                timeline[index].track = max(0, timeline[index].track - 2)
            }
        }
    }
}

private final class FlippedWorkspaceDocumentView: NSView {
    override var isFlipped: Bool { true }
}

final class EditorController: NSViewController, NSWindowDelegate {
    var onShowStudioHome: (() -> Void)?
    var onCheckForUpdates: (() -> Void)?
    private var media: [MediaAsset] = []
    private var timelineClips: [TimelineClip] = []
    private var storedScenes: [StoredScene] = []
    private var selectedAssetID: UUID?
    private var selectedClipID: UUID?
    private var selectedClipIDs = Set<UUID>()
    private let player = AVPlayer()
    private let mediaList = NSStackView()
    private let timelineView = ProfessionalTimelineView()
    private let workspaceStack = NSStackView()
    private let previewView = PassiveProgramPlayerView()
    private let programGuideOverlay = ProgramGuideOverlayView()
    private let viewerContainer = NSView()
    private let emptyPreviewLabel = NSTextField(labelWithString: "Import a video to start editing")
    private let statusLabel = NSTextField(labelWithString: "Import media or drag files from Finder onto Video 1.")
    private let pageLabel = NSTextField(labelWithString: "EDIT WORKSPACE")
    private let selectionLabel = NSTextField(labelWithString: "No timeline clip selected")
    private let inField = NSTextField(string: "0")
    private let outField = NSTextField(string: "0")
    private let brightnessSlider = NSSlider(value: 0, minValue: -1, maxValue: 1, target: nil, action: nil)
    private let contrastSlider = NSSlider(value: 1, minValue: 0.25, maxValue: 2, target: nil, action: nil)
    private let saturationSlider = NSSlider(value: 1, minValue: 0, maxValue: 2, target: nil, action: nil)
    private let gammaSlider = NSSlider(value: 1, minValue: 0.4, maxValue: 2.5, target: nil, action: nil)
    private let temperatureSlider = NSSlider(value: 6500, minValue: 2000, maxValue: 10000, target: nil, action: nil)
    private let exposureSlider = NSSlider(value: 0, minValue: -3, maxValue: 3, target: nil, action: nil)
    private let tintSlider = NSSlider(value: 0, minValue: -100, maxValue: 100, target: nil, action: nil)
    private let highlightsSlider = NSSlider(value: 0, minValue: 0, maxValue: 1, target: nil, action: nil)
    private let shadowsSlider = NSSlider(value: 0, minValue: 0, maxValue: 1, target: nil, action: nil)
    private let vibranceSlider = NSSlider(value: 0, minValue: -1, maxValue: 1, target: nil, action: nil)
    private let hueSlider = NSSlider(value: 0, minValue: -180, maxValue: 180, target: nil, action: nil)
    private let blurSlider = NSSlider(value: 0, minValue: 0, maxValue: 20, target: nil, action: nil)
    private let sharpenSlider = NSSlider(value: 0, minValue: 0, maxValue: 4, target: nil, action: nil)
    private let vignetteSlider = NSSlider(value: 0, minValue: 0, maxValue: 1.5, target: nil, action: nil)
    private let monochromeSlider = NSSlider(value: 0, minValue: 0, maxValue: 1, target: nil, action: nil)
    private let sepiaSlider = NSSlider(value: 0, minValue: 0, maxValue: 1, target: nil, action: nil)
    private let positionXSlider = NSSlider(value: 0, minValue: -1, maxValue: 1, target: nil, action: nil)
    private let positionYSlider = NSSlider(value: 0, minValue: -1, maxValue: 1, target: nil, action: nil)
    private let scaleSlider = NSSlider(value: 1, minValue: 0.25, maxValue: 3, target: nil, action: nil)
    private let rotationSlider = NSSlider(value: 0, minValue: -180, maxValue: 180, target: nil, action: nil)
    private let opacitySlider = NSSlider(value: 1, minValue: 0, maxValue: 1, target: nil, action: nil)
    private let audioVolumeSlider = NSSlider(value: 1, minValue: 0, maxValue: 2, target: nil, action: nil)
    private let dynamicInspector = NSStackView()
    private let projectTitle = NSTextField(string: "Untitled Project")
    private let playheadLabel = NSTextField(labelWithString: "00:00:00:00")
    private let monitorZoomLabel = NSTextField(labelWithString: "Fit")
    private var monitorZoomScale: CGFloat = 1
    private let projectUndoManager = UndoManager()
    private var pageButtons: [StudioPage: NSButton] = [:]
    private var currentPage: StudioPage = .edit
    private var bladeToolActive = false
    private var selectLinkedPairs = true
    private weak var timelineModeLabel: NSTextField?
    private weak var timelineLinkedButton: NSButton?
    private weak var timelineSnapButton: NSButton?
    private var timelinePreviewComposition: AVComposition?
    private var timelinePreviewVideoComposition: AVMutableVideoComposition?
    private var timelinePreviewAudioMix: AVMutableAudioMix?
    private var timelinePreviewItem: AVPlayerItem?
    private var timelinePreviewDuration: Double = 0
    private var timelinePreviewNeedsRebuild = true
    private var timelinePreviewSkippedNames: [String] = []
    private struct TimelinePreviewVideoRange {
        let clipID: UUID
        let logicalStart: Double
        let resolvedStart: Double
        let end: Double
        let track: Int
    }
    private var timelinePreviewVideoRanges: [TimelinePreviewVideoRange] = []
    private var timelineSeekGeneration = 0
    private struct PendingTimelineSeek {
        let item: AVPlayerItem
        let requestedTime: Double
        let renderTime: Double
        let playWhenReady: Bool
        let generation: Int
        let showsPreparingOverlay: Bool
    }
    private var pendingTimelineSeek: PendingTimelineSeek?
    private var timelineItemStatusObservation: NSKeyValueObservation?
    private var playerFailureObserver: NSObjectProtocol?
    private var previewingTimeline = false
    private var liveGradePreviewState: LiveGradePreviewState?
    private var playerTimeObserver: Any?
    private var playerEndObserver: NSObjectProtocol?
    private var activeKeyframeProperty: AnimatableProperty = .opacity
    private var colorStudioWindow: NSWindow?
    private var colorStudioController: AdvancedColorStudioViewController?
    private let colourScopeLoader = ColourScopeFrameLoader()
    private var colourScopeClip: TimelineClip?
    private var colourScopeTime: Double = -1
    private var colourScopeImage: CIImage?
    private var liftColorControl = ColorWheelAdjustment()
    private var midtoneColorControl = ColorWheelAdjustment()
    private var gainColorControl = ColorWheelAdjustment()
    private var cubeLUTColorControl: ClipLUTSettings?
    private var advancedGradeNodes: [GradeNode] = []
    private var advancedEffectControl = ClipEffects()
    private var effectsStudioWindow: NSWindow?
    private var effectsStudioController: EffectsStudioViewController?
    // Colour and Effects are separate floating workspaces. Keep their preview
    // values separate, then compose them into one renderer snapshot so closing
    // or applying one studio never silently discards the other studio's work.
    private var liveColourPreviewValues: [UUID: ColorControlValues] = [:]
    private var liveEffectsPreviewValues: [UUID: EffectControlValues] = [:]
    private var shareWindow: NSWindow?
    private var sharePanelController: SharePanelViewController?
    private var shareServer: LocalShareServer?
    private var shareProjectID = UUID()
    private let sharePreviewRenderer = SharePreviewRenderer()
    private lazy var collaborationHost = ShareCollaborationHost(
        provider: { [weak self] in self?.collaborationProject() },
        applyColour: { [weak self] id, values in self?.applySharedColour(id, values: values) ?? false },
        applyTransform: { [weak self] scene, object, values in self?.applySharedTransform(scene, objectID: object, values: values) ?? false },
        applyAddObject: { [weak self] scene, object, kind in self?.addSharedObject(scene, objectID: object, kind: kind) ?? false },
        applyDeleteObject: { [weak self] scene, object in self?.deleteSharedObject(scene, objectID: object) ?? false }
    )
    private weak var updateButton: NSButton?
    private var exportWorkspaceController: ExportWorkspaceViewController?
    private var activeExportJob: TimelineExportJob?
    private var sceneEditorWindow: SceneEditorWindowController?
    private var activeSceneID: UUID?
    private var modsStudioController: ModsStudioViewController?
    private var modsChangeObserver: NSObjectProtocol?

    override func loadView() {
        view = NSView()
        view.wantsLayer = true
        view.layer?.backgroundColor = NSColor(hex: "17191E").cgColor
        StudioTheme.shared.register(view, as: .window)
        buildInterface()
        timelineView.controller = self
        player.actionAtItemEnd = .pause
        player.automaticallyWaitsToMinimizeStalling = true
        installPlayerTimeObserver()
        modsChangeObserver = NotificationCenter.default.addObserver(forName: .netVistaModsDidChange, object: ModManager.shared, queue: .main) { [weak self] _ in
            guard let self, self.currentPage == .mods else { return }
            self.rebuildInspector()
            self.rebuildWorkspace()
        }
    }

    deinit {
        shareServer?.stop()
        timelineItemStatusObservation?.invalidate()
        if let playerTimeObserver { player.removeTimeObserver(playerTimeObserver) }
        if let playerEndObserver { NotificationCenter.default.removeObserver(playerEndObserver) }
        if let playerFailureObserver { NotificationCenter.default.removeObserver(playerFailureObserver) }
        if let modsChangeObserver { NotificationCenter.default.removeObserver(modsChangeObserver) }
    }

    private func buildInterface() {
        let root = NSStackView()
        root.orientation = .vertical; root.spacing = 0; root.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(root)
        NSLayoutConstraint.activate([root.leadingAnchor.constraint(equalTo: view.leadingAnchor), root.trailingAnchor.constraint(equalTo: view.trailingAnchor), root.topAnchor.constraint(equalTo: view.topAnchor), root.bottomAnchor.constraint(equalTo: view.bottomAnchor)])
        root.addArrangedSubview(header())

        let body = NSStackView(); body.orientation = .horizontal; body.spacing = 0
        body.addArrangedSubview(mediaPool())
        body.addArrangedSubview(divider())
        body.addArrangedSubview(centerWorkspace())
        body.addArrangedSubview(divider())
        body.addArrangedSubview(inspector())
        root.addArrangedSubview(body)
        root.addArrangedSubview(pageDock())
        root.addArrangedSubview(statusBar())
        body.setHuggingPriority(.defaultLow, for: .horizontal)
    }

    private func header() -> NSView {
        let bar = NSStackView(); bar.orientation = .horizontal; bar.alignment = .centerY; bar.spacing = 10
        bar.translatesAutoresizingMaskIntoConstraints = false; bar.wantsLayer = true; bar.layer?.backgroundColor = NSColor(hex: "111317").cgColor
        bar.heightAnchor.constraint(equalToConstant: 38).isActive = true
        let brand = NSTextField(labelWithString: "NetVista")
        brand.font = .systemFont(ofSize: 17, weight: .bold); brand.textColor = .white
        let accent = NSTextField(labelWithString: "STUDIO")
        accent.font = .systemFont(ofSize: 10, weight: .bold); accent.textColor = NSColor(hex: "F05B5E")
        projectTitle.placeholderString = "Project title"; projectTitle.font = .systemFont(ofSize: 12); projectTitle.textColor = .white; projectTitle.backgroundColor = NSColor(hex: "242A33"); projectTitle.isBordered = false; projectTitle.focusRingType = .none; projectTitle.widthAnchor.constraint(equalToConstant: 220).isActive = true
        bar.addArrangedSubview(brand); bar.addArrangedSubview(accent)
        StudioTheme.shared.register(bar, as: .topBar)
        StudioTheme.shared.register(brand, as: .primaryText)
        StudioTheme.shared.register(accent, as: .accentText)
        StudioTheme.shared.register(projectTitle, as: .control)
        let home = button("Studio Home", #selector(showStudioHome))
        home.toolTip = "Return to the NetVista Studio editor chooser"
        bar.addArrangedSubview(home)
        bar.addArrangedSubview(spacer()); bar.addArrangedSubview(projectTitle)
        bar.addArrangedSubview(button("↶", #selector(undoEdit)))
        bar.addArrangedSubview(button("↷", #selector(redoEdit)))
        bar.addArrangedSubview(button("Open", #selector(openProjectPicker)))
        let share = button("Share", #selector(openShareStudio)); share.contentTintColor = NSColor(hex: "43D7C2"); bar.addArrangedSubview(share)
        let update = button("Update", #selector(checkForUpdates)); update.toolTip = "Check GitHub for a newer NetVista Studio beta"; bar.addArrangedSubview(update); updateButton = update
        let save = button("Save your work", #selector(saveProject)); save.contentTintColor = .systemBlue; bar.addArrangedSubview(save)
        bar.edgeInsets = NSEdgeInsets(top: 0, left: 16, bottom: 0, right: 16)
        return bar
    }

    @objc private func showStudioHome() { onShowStudioHome?() }

    private func pageDock() -> NSView {
        let rail = NSStackView(); rail.orientation = .horizontal; rail.alignment = .centerY; rail.spacing = 14; rail.wantsLayer = true; rail.layer?.backgroundColor = NSColor(hex: "111317").cgColor
        rail.heightAnchor.constraint(equalToConstant: 42).isActive = true
        rail.addArrangedSubview(spacer())
        for page in StudioPage.allCases {
            let item = NSButton(title: "\(page.icon)  \(page.rawValue)", target: self, action: #selector(changePage(_:)))
            item.identifier = NSUserInterfaceItemIdentifier(page.rawValue); item.bezelStyle = .texturedRounded; item.alignment = .center; item.font = .systemFont(ofSize: 11, weight: .medium); item.widthAnchor.constraint(equalToConstant: page == .mods ? 70 : 78).isActive = true
            rail.addArrangedSubview(item); pageButtons[page] = item
        }
        StudioTheme.shared.register(rail, as: .topBar)
        rail.addArrangedSubview(spacer())
        rail.edgeInsets = NSEdgeInsets(top: 2, left: 10, bottom: 2, right: 10)
        selectPage(.edit)
        return rail
    }

    private func mediaPool() -> NSView {
        let panel = NSStackView(); panel.orientation = .vertical; panel.spacing = 0; panel.wantsLayer = true; panel.layer?.backgroundColor = NSColor(hex: "20232A").cgColor; panel.widthAnchor.constraint(equalToConstant: 250).isActive = true
        StudioTheme.shared.register(panel, as: .panel)
        let title = NSStackView(); title.orientation = .horizontal; title.alignment = .centerY; title.edgeInsets = NSEdgeInsets(top: 0, left: 10, bottom: 0, right: 10); title.heightAnchor.constraint(equalToConstant: 38).isActive = true
        let label = NSTextField(labelWithString: "MEDIA POOL"); label.font = .systemFont(ofSize: 11, weight: .bold); title.addArrangedSubview(label); title.addArrangedSubview(spacer()); title.addArrangedSubview(button("Add all", #selector(addAllMediaToTimeline))); title.addArrangedSubview(button("Import", #selector(importMedia)))
        panel.addArrangedSubview(title); panel.addArrangedSubview(divider())
        mediaList.orientation = .vertical; mediaList.spacing = 5; mediaList.alignment = .width; mediaList.translatesAutoresizingMaskIntoConstraints = false
        let scroll = NSScrollView(); scroll.drawsBackground = false; scroll.hasVerticalScroller = true; scroll.autohidesScrollers = true; scroll.documentView = mediaList
        NSLayoutConstraint.activate([
            mediaList.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            mediaList.trailingAnchor.constraint(equalTo: scroll.contentView.trailingAnchor),
            mediaList.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            mediaList.bottomAnchor.constraint(greaterThanOrEqualTo: scroll.contentView.bottomAnchor),
            mediaList.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor)
        ])
        panel.addArrangedSubview(scroll)
        panel.addArrangedSubview(divider())
        let footer = NSStackView(); footer.orientation = .horizontal; footer.alignment = .centerY; footer.spacing = 7; footer.edgeInsets = NSEdgeInsets(top: 6, left: 8, bottom: 6, right: 8); footer.heightAnchor.constraint(equalToConstant: 36).isActive = true
        let remove = button("Remove selected media", #selector(removeSelectedMedia)); remove.contentTintColor = .systemRed
        footer.addArrangedSubview(remove)
        panel.addArrangedSubview(footer)
        return panel
    }

    private func centerWorkspace() -> NSView {
        let center = NSStackView(); center.orientation = .vertical; center.spacing = 0; center.wantsLayer = true; center.layer?.backgroundColor = NSColor(hex: "181B21").cgColor
        StudioTheme.shared.register(center, as: .workspace)
        let info = NSStackView(); info.orientation = .horizontal; info.alignment = .centerY; info.edgeInsets = NSEdgeInsets(top: 0, left: 12, bottom: 0, right: 12); info.heightAnchor.constraint(equalToConstant: 36).isActive = true
        pageLabel.font = .systemFont(ofSize: 11, weight: .bold); pageLabel.textColor = .secondaryLabelColor; info.addArrangedSubview(pageLabel); info.addArrangedSubview(spacer())
        center.addArrangedSubview(info)
        workspaceStack.orientation = .vertical; workspaceStack.spacing = 0
        timelineView.translatesAutoresizingMaskIntoConstraints = false
        timelineView.setContentHuggingPriority(.defaultLow, for: .vertical)
        timelineView.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        let timelineMinimum = timelineView.heightAnchor.constraint(greaterThanOrEqualToConstant: 160)
        timelineMinimum.priority = .init(999)
        let timelineIdeal = timelineView.heightAnchor.constraint(equalToConstant: 300)
        timelineIdeal.priority = .init(750)
        NSLayoutConstraint.activate([timelineMinimum, timelineIdeal])
        center.addArrangedSubview(workspaceStack)
        rebuildWorkspace()
        return center
    }
    private func rebuildWorkspace() {
        workspaceStack.arrangedSubviews.forEach { workspaceStack.removeArrangedSubview($0); $0.removeFromSuperview() }
        timelineView.bladeMode = bladeToolActive
        timelineView.selectsLinkedPairs = selectLinkedPairs
        // Keep the program monitor visible on every workspace so an edit is
        // never hidden just because the user changes tools.
        workspaceStack.addArrangedSubview(configuredViewer())
        workspaceStack.addArrangedSubview(transportBar())
        if currentPage == .export { workspaceStack.addArrangedSubview(scrollableWorkspacePanel(configuredExportWorkspace())) }
        else if currentPage == .scene3D { workspaceStack.addArrangedSubview(scrollableWorkspacePanel(sceneLaunchWorkspace())) }
        else if currentPage == .mods { workspaceStack.addArrangedSubview(configuredModsWorkspace()) }
        if currentPage != .mods {
            workspaceStack.addArrangedSubview(timelineBar())
            workspaceStack.addArrangedSubview(timelineView)
        }
    }
    private func configuredModsWorkspace() -> NSView {
        if modsStudioController == nil {
            let controller = ModsStudioViewController(manager: .shared)
            controller.onStatus = { [weak self] in self?.status($0) }
            controller.onAction = { [weak self] action in self?.handleModStudioAction(action) }
            modsStudioController = controller
        }
        guard let controller = modsStudioController else { return NSView() }
        _ = controller.view
        controller.view.setContentHuggingPriority(.defaultLow, for: .vertical)
        controller.view.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        return controller.view
    }
    private func handleModStudioAction(_ action: ModStudioAction) {
        switch action {
        case .importMedia: importMedia()
        case .open3DScene: open3DSceneEditor()
        case .openModsFolder:
            do {
                try FileManager.default.createDirectory(at: ModManager.shared.modsDirectory, withIntermediateDirectories: true)
                NSWorkspace.shared.activateFileViewerSelecting([ModManager.shared.modsDirectory])
            } catch { status("Could not open Mods folder: \(error.localizedDescription)") }
        case .showCatalog(let detail):
            let alert = NSAlert(); alert.messageText = "Mod Catalog Item"; alert.informativeText = detail; alert.runModal()
        case .openURL(let url): NSWorkspace.shared.open(url)
        }
    }
    /// Page-specific controls can be much taller than a laptop window. Keeping
    /// them in one compact native scroller leaves both the real-time viewer and
    /// timeline usable on every page without breaking AppKit constraints.
    private func scrollableWorkspacePanel(_ content: NSView) -> NSView {
        let scroll = NSScrollView()
        scroll.drawsBackground = true
        scroll.backgroundColor = NSColor(hex: "171B22")
        scroll.borderType = .noBorder
        scroll.hasHorizontalScroller = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true

        let document = FlippedWorkspaceDocumentView()
        document.translatesAutoresizingMaskIntoConstraints = false
        content.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(content)
        scroll.documentView = document

        let minimum = scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 72)
        minimum.priority = .init(999)
        let ideal = scroll.heightAnchor.constraint(equalToConstant: 96)
        ideal.priority = .init(750)
        NSLayoutConstraint.activate([
            minimum, ideal,
            document.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            document.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            document.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
            document.heightAnchor.constraint(greaterThanOrEqualTo: scroll.contentView.heightAnchor),
            content.leadingAnchor.constraint(equalTo: document.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: document.trailingAnchor),
            content.topAnchor.constraint(equalTo: document.topAnchor),
            content.bottomAnchor.constraint(equalTo: document.bottomAnchor)
        ])
        return scroll
    }
    private func configuredExportWorkspace() -> NSView {
        if exportWorkspaceController == nil {
            let controller = ExportWorkspaceViewController()
            controller.onStartExport = { [weak self] options in self?.beginNativeExport(options: options) }
            controller.onCancelExport = { [weak self] in self?.cancelNativeExport() }
            addChild(controller)
            exportWorkspaceController = controller
        }
        return exportWorkspaceController!.view
    }
    private func sceneLaunchWorkspace() -> NSView {
        let card = NSStackView()
        card.orientation = .vertical
        card.alignment = .centerX
        card.spacing = 10
        card.edgeInsets = NSEdgeInsets(top: 22, left: 24, bottom: 20, right: 24)
        card.wantsLayer = true
        card.layer?.backgroundColor = NSColor(hex: "171B22").cgColor
        let icon = NSTextField(labelWithString: "◇")
        icon.font = .systemFont(ofSize: 31, weight: .light)
        icon.textColor = .systemTeal
        let title = NSTextField(labelWithString: "Native 3D Scene Workspace")
        title.font = .systemFont(ofSize: 19, weight: .bold)
        title.textColor = .white
        let detail = NSTextField(wrappingLabelWithString: "Build with imported 3D models, video planes, cameras, lighting, shadows and green-screen removal. Save editable scenes inside your project at any time. Rendering a timeline clip is optional.")
        detail.font = .systemFont(ofSize: 12)
        detail.textColor = .secondaryLabelColor
        detail.alignment = .center
        detail.maximumNumberOfLines = 3
        let actions = NSStackView()
        actions.orientation = .horizontal
        actions.spacing = 8
        let open = button("Continue Current Scene", #selector(open3DSceneEditor))
        open.contentTintColor = .systemTeal
        actions.addArrangedSubview(open)
        let newScene = button("New 3D Scene", #selector(startNew3DScene))
        newScene.contentTintColor = .systemBlue
        actions.addArrangedSubview(newScene)
        let saveScene = button("Save Scene in Project…", #selector(saveProject))
        saveScene.contentTintColor = .systemGreen
        actions.addArrangedSubview(saveScene)
        let selected = button("Edit selected 3D clip", #selector(editSelected3DScene))
        selected.isEnabled = selectedSceneID() != nil
        actions.addArrangedSubview(selected)
        card.addArrangedSubview(icon)
        card.addArrangedSubview(title)
        card.addArrangedSubview(detail)
        card.addArrangedSubview(actions)
        if storedScenes.isEmpty {
            let empty = NSTextField(labelWithString: "No editable scenes saved in this project yet.")
            empty.font = .systemFont(ofSize: 11)
            empty.textColor = .tertiaryLabelColor
            card.addArrangedSubview(empty)
        } else {
            let savedTitle = NSTextField(labelWithString: "SAVED EDITABLE SCENES")
            savedTitle.font = .systemFont(ofSize: 10, weight: .bold)
            savedTitle.textColor = .secondaryLabelColor
            card.addArrangedSubview(savedTitle)
            card.addArrangedSubview(savedSceneListView())
        }
        return card
    }

    /// Compact, scrollable project-scene list used by the 3D workspace. The
    /// list is independent of timeline clips, so unrendered scenes remain easy
    /// to find and reopen.
    private func savedSceneListView() -> NSView {
        let list = NSStackView()
        list.orientation = .vertical
        list.alignment = .width
        list.spacing = 5
        list.translatesAutoresizingMaskIntoConstraints = false
        for stored in storedScenes {
            let row = NSStackView()
            row.orientation = .horizontal
            row.alignment = .centerY
            row.spacing = 8
            row.edgeInsets = NSEdgeInsets(top: 4, left: 8, bottom: 4, right: 8)
            row.wantsLayer = true
            row.layer?.backgroundColor = NSColor(hex: "222832").cgColor
            row.layer?.cornerRadius = 6

            let name = NSTextField(labelWithString: stored.document.title)
            name.font = .systemFont(ofSize: 11, weight: .medium)
            name.textColor = .white
            name.lineBreakMode = .byTruncatingTail
            row.addArrangedSubview(name)
            row.addArrangedSubview(spacer())

            let state = NSTextField(labelWithString: stored.renderedURL == nil ? "EDITABLE" : "EDITABLE + CLIP")
            state.font = .systemFont(ofSize: 9, weight: .bold)
            state.textColor = stored.renderedURL == nil ? .systemTeal : .systemGreen
            row.addArrangedSubview(state)

            let open = button("Open", #selector(openSavedScene(_:)))
            open.identifier = NSUserInterfaceItemIdentifier(stored.id.uuidString)
            row.addArrangedSubview(open)
            list.addArrangedSubview(row)
        }

        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.documentView = list
        scroll.widthAnchor.constraint(equalToConstant: 540).isActive = true
        scroll.heightAnchor.constraint(equalToConstant: min(112, max(42, CGFloat(storedScenes.count) * 39))).isActive = true
        NSLayoutConstraint.activate([
            list.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            list.trailingAnchor.constraint(equalTo: scroll.contentView.trailingAnchor),
            list.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            list.bottomAnchor.constraint(greaterThanOrEqualTo: scroll.contentView.bottomAnchor),
            list.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor)
        ])
        return scroll
    }
    private func configuredViewer() -> NSView {
        if viewerContainer.subviews.isEmpty {
            viewerContainer.wantsLayer = true
            viewerContainer.layer?.backgroundColor = NSColor(hex: "07090D").cgColor
            viewerContainer.layer?.borderColor = NSColor(hex: "303744").cgColor
            viewerContainer.layer?.borderWidth = 1
            viewerContainer.layer?.masksToBounds = true
            viewerContainer.setContentHuggingPriority(.defaultLow, for: .vertical)
            viewerContainer.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
            let viewerMinimum = viewerContainer.heightAnchor.constraint(greaterThanOrEqualToConstant: 140)
            viewerMinimum.priority = .init(999)
            let viewerIdeal = viewerContainer.heightAnchor.constraint(equalToConstant: 280)
            viewerIdeal.priority = .init(500)
            NSLayoutConstraint.activate([viewerMinimum, viewerIdeal])
            previewView.translatesAutoresizingMaskIntoConstraints = false
            previewView.wantsLayer = true
            previewView.controlsStyle = .none
            previewView.videoGravity = .resizeAspect
            previewView.toolTip = "Use the playback and viewer controls below the picture."
            programGuideOverlay.translatesAutoresizingMaskIntoConstraints = false
            emptyPreviewLabel.translatesAutoresizingMaskIntoConstraints = false; emptyPreviewLabel.font = .systemFont(ofSize: 14, weight: .medium); emptyPreviewLabel.textColor = NSColor(hex: "9DA6B5"); emptyPreviewLabel.alignment = .center
            viewerContainer.addSubview(previewView); viewerContainer.addSubview(programGuideOverlay); viewerContainer.addSubview(emptyPreviewLabel)
            NSLayoutConstraint.activate([
                previewView.leadingAnchor.constraint(equalTo: viewerContainer.leadingAnchor), previewView.trailingAnchor.constraint(equalTo: viewerContainer.trailingAnchor), previewView.topAnchor.constraint(equalTo: viewerContainer.topAnchor), previewView.bottomAnchor.constraint(equalTo: viewerContainer.bottomAnchor),
                programGuideOverlay.leadingAnchor.constraint(equalTo: viewerContainer.leadingAnchor), programGuideOverlay.trailingAnchor.constraint(equalTo: viewerContainer.trailingAnchor), programGuideOverlay.topAnchor.constraint(equalTo: viewerContainer.topAnchor), programGuideOverlay.bottomAnchor.constraint(equalTo: viewerContainer.bottomAnchor),
                emptyPreviewLabel.centerXAnchor.constraint(equalTo: viewerContainer.centerXAnchor), emptyPreviewLabel.centerYAnchor.constraint(equalTo: viewerContainer.centerYAnchor)
            ])
        }
        previewView.player = player
        applyProgramMonitorZoom()
        return viewerContainer
    }
    private func installPlayerTimeObserver() {
        guard playerTimeObserver == nil else { return }
        let interval = CMTime(value: 1, timescale: 30)
        playerTimeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            guard let self, self.previewingTimeline else { return }
            let seconds = CMTimeGetSeconds(time)
            guard seconds.isFinite, seconds >= 0 else { return }
            self.timelineView.updatePlaybackPlayhead(seconds)
            self.timelinePlayheadMoved(to: seconds)
            self.keepPlayheadVisible()
        }
    }
    private func keepPlayheadVisible() {
        timelineView.keepPlayheadVisible()
    }
    private func clearTimelineItemObservers() {
        pendingTimelineSeek = nil
        if let playerEndObserver { NotificationCenter.default.removeObserver(playerEndObserver) }
        playerEndObserver = nil
        if let playerFailureObserver { NotificationCenter.default.removeObserver(playerFailureObserver) }
        playerFailureObserver = nil
        timelineItemStatusObservation?.invalidate()
        timelineItemStatusObservation = nil
    }
    private func observeTimelineItem(_ item: AVPlayerItem) {
        clearTimelineItemObservers()
        playerEndObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self, weak item] _ in
            guard let self, let item, self.player.currentItem === item, self.previewingTimeline else { return }
            self.player.pause()
            self.timelineView.updatePlaybackPlayhead(self.timelinePreviewDuration)
            self.timelinePlayheadMoved(to: self.timelinePreviewDuration)
            self.status("Reached the end of the timeline.")
        }
        playerFailureObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemFailedToPlayToEndTime, object: item, queue: .main) { [weak self, weak item] note in
            guard let self, let item, self.player.currentItem === item, self.previewingTimeline else { return }
            self.pendingTimelineSeek = nil
            let failure = (note.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error) ?? item.error
            self.player.pause()
            self.emptyPreviewLabel.stringValue = "Timeline preview failed\n\(failure?.localizedDescription ?? "The media decoder stopped.")"
            self.emptyPreviewLabel.isHidden = false
            self.status("Timeline preview failed: \(failure?.localizedDescription ?? "the media decoder stopped").")
        }
        timelineItemStatusObservation = item.observe(\.status, options: [.initial, .new]) { [weak self, weak item] _, _ in
            DispatchQueue.main.async {
                guard let self, let item, self.player.currentItem === item, self.previewingTimeline else { return }
                switch item.status {
                case .readyToPlay:
                    if self.pendingTimelineSeek?.item === item {
                        self.performPendingTimelineSeekIfReady(for: item)
                    } else {
                        self.emptyPreviewLabel.isHidden = true
                    }
                case .failed:
                    self.pendingTimelineSeek = nil
                    self.player.pause()
                    let reason = item.error?.localizedDescription ?? "The media could not be decoded."
                    self.emptyPreviewLabel.stringValue = "Timeline preview failed\n\(reason)"
                    self.emptyPreviewLabel.isHidden = false
                    self.status("Timeline preview failed: \(reason)")
                case .unknown:
                    self.emptyPreviewLabel.stringValue = "Preparing timeline preview…"
                    self.emptyPreviewLabel.isHidden = false
                @unknown default:
                    break
                }
            }
        }
    }
    private func transportBar() -> NSView {
        let bar = NSStackView(); bar.orientation = .horizontal; bar.alignment = .centerY; bar.spacing = 7; bar.wantsLayer = true; bar.layer?.backgroundColor = NSColor(hex: "15181D").cgColor; bar.heightAnchor.constraint(equalToConstant: 34).isActive = true
        let monitor = NSTextField(labelWithString: "PROGRAM MONITOR"); monitor.font = .systemFont(ofSize: 10, weight: .bold); monitor.textColor = .secondaryLabelColor
        playheadLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium); playheadLabel.textColor = .white
        monitorZoomLabel.font = .monospacedDigitSystemFont(ofSize: 9, weight: .semibold)
        monitorZoomLabel.textColor = NSColor(hex: "9AA6B8")
        monitorZoomLabel.alignment = .center
        monitorZoomLabel.widthAnchor.constraint(equalToConstant: 38).isActive = true
        let zoomOut = button("−", #selector(zoomProgramMonitorOut)); zoomOut.toolTip = "Zoom out in the Program Monitor"
        let zoomFit = button("Fit", #selector(fitProgramMonitor)); zoomFit.toolTip = "Fit the complete video frame in the Program Monitor"
        let zoomIn = button("+", #selector(zoomProgramMonitorIn)); zoomIn.toolTip = "Zoom in for detailed effect work"
        bar.addArrangedSubview(monitor)
        bar.addArrangedSubview(divider())
        bar.addArrangedSubview(zoomOut)
        bar.addArrangedSubview(monitorZoomLabel)
        bar.addArrangedSubview(zoomIn)
        bar.addArrangedSubview(zoomFit)
        bar.addArrangedSubview(spacer())
        bar.addArrangedSubview(button("‹", #selector(stepBackward)))
        let play = button("Play", #selector(togglePlayback)); play.contentTintColor = .systemBlue; bar.addArrangedSubview(play)
        bar.addArrangedSubview(button("Stop", #selector(stopPlayback)))
        bar.addArrangedSubview(button("›", #selector(stepForward)))
        bar.addArrangedSubview(spacer()); bar.addArrangedSubview(playheadLabel)
        bar.edgeInsets = NSEdgeInsets(top: 0, left: 12, bottom: 0, right: 12)
        return bar
    }
    @objc private func zoomProgramMonitorOut() {
        monitorZoomScale = max(0.25, monitorZoomScale / 1.25)
        applyProgramMonitorZoom()
    }
    @objc private func zoomProgramMonitorIn() {
        monitorZoomScale = min(4, monitorZoomScale * 1.25)
        applyProgramMonitorZoom()
    }
    @objc private func fitProgramMonitor() {
        monitorZoomScale = 1
        applyProgramMonitorZoom()
    }
    private func applyProgramMonitorZoom() {
        previewView.layer?.setAffineTransform(CGAffineTransform(scaleX: monitorZoomScale, y: monitorZoomScale))
        monitorZoomLabel.stringValue = "\(Int((monitorZoomScale * 100).rounded()))%"
    }
    private func timelineBar() -> NSView {
        let bar = NSStackView(); bar.orientation = .horizontal; bar.alignment = .centerY; bar.spacing = 6; bar.wantsLayer = true; bar.layer?.backgroundColor = NSColor(hex: "1C2027").cgColor; bar.heightAnchor.constraint(equalToConstant: 34).isActive = true
        func tool(_ title: String, _ action: Selector, _ help: String) -> NSButton {
            let item = button(title, action)
            item.toolTip = help
            return item
        }
        let name = NSTextField(labelWithString: "TIMELINE 1"); name.font = .systemFont(ofSize: 10, weight: .bold); name.textColor = .white
        let mode = NSTextField(labelWithString: bladeToolActive ? "C  BLADE" : "V  SELECT"); mode.font = .systemFont(ofSize: 9, weight: .bold); mode.textColor = bladeToolActive ? .systemOrange : .systemBlue
        timelineModeLabel = mode
        bar.addArrangedSubview(name); bar.addArrangedSubview(divider()); bar.addArrangedSubview(mode)
        bar.addArrangedSubview(tool("V", #selector(selectTool), "Selection Tool (V)"))
        bar.addArrangedSubview(tool("C", #selector(activateBladeTool), "Blade Tool (C)"))
        let linked = tool(selectLinkedPairs ? "Link" : "Solo", #selector(toggleSelectionMode), "Toggle linked video and audio selection"); linked.contentTintColor = selectLinkedPairs ? .systemBlue : .secondaryLabelColor; timelineLinkedButton = linked; bar.addArrangedSubview(linked)
        let snap = tool(timelineView.snappingEnabled ? "Snap" : "No Snap", #selector(toggleTimelineSnapping), "Toggle timeline snapping (S)"); snap.contentTintColor = timelineView.snappingEnabled ? .systemBlue : .secondaryLabelColor; timelineSnapButton = snap; bar.addArrangedSubview(snap)
        bar.addArrangedSubview(spacer())
        bar.addArrangedSubview(tool("−", #selector(zoomTimelineOut), "Zoom out around the playhead"))
        bar.addArrangedSubview(tool("Fit", #selector(fitTimeline), "Fit the whole edit; press again to restore the previous zoom"))
        bar.addArrangedSubview(tool("+", #selector(zoomTimelineIn), "Zoom in around the playhead"))
        bar.addArrangedSubview(tool("H−", #selector(decreaseTimelineTrackHeight), "Make video and audio tracks shorter"))
        bar.addArrangedSubview(tool("H+", #selector(increaseTimelineTrackHeight), "Make video and audio tracks taller"))
        let delete = tool("⌫", #selector(removeClip), "Delete selected timeline clips"); delete.contentTintColor = .systemRed; bar.addArrangedSubview(delete)
        switch currentPage {
        case .media:
            let importButton = tool("Import", #selector(importMedia), "Import media and add it to the timeline"); importButton.contentTintColor = .systemBlue; bar.addArrangedSubview(importButton)
        case .cut, .edit:
            let cut = tool("Cut", #selector(cutAtPlayhead), "Cut selected clips at the playhead"); cut.contentTintColor = .systemOrange; bar.addArrangedSubview(cut)
        case .effects:
            let studio = tool("Effects", #selector(openEffectsStudio), "Open Effect Controls"); studio.contentTintColor = .systemPurple; bar.addArrangedSubview(studio)
        case .color:
            let studio = tool("Colour", #selector(openColorStudio), "Open Colour Studio"); studio.contentTintColor = .systemOrange; bar.addArrangedSubview(studio)
        case .audio:
            let volume = tool("Volume", #selector(applyAudioVolume), "Apply the Inspector volume to selected audio"); volume.contentTintColor = .systemGreen; bar.addArrangedSubview(volume)
        case .scene3D:
            let scene = tool("3D", #selector(open3DSceneEditor), "Open the native 3D Scene Editor"); scene.contentTintColor = .systemTeal; bar.addArrangedSubview(scene)
        case .mods:
            break
        case .export:
            let render = tool("Export", #selector(exportFromCurrentSettings), "Choose all movie settings, then export the timeline"); render.contentTintColor = .systemBlue; bar.addArrangedSubview(render)
        }
        bar.edgeInsets = NSEdgeInsets(top: 0, left: 10, bottom: 0, right: 10)
        return bar
    }
    private func updateTimelineToolbarState() {
        timelineModeLabel?.stringValue = bladeToolActive ? "C  BLADE" : "V  SELECT"
        timelineModeLabel?.textColor = bladeToolActive ? .systemOrange : .systemBlue
        timelineLinkedButton?.title = selectLinkedPairs ? "Link" : "Solo"
        timelineLinkedButton?.contentTintColor = selectLinkedPairs ? .systemBlue : .secondaryLabelColor
        timelineSnapButton?.title = timelineView.snappingEnabled ? "Snap" : "No Snap"
        timelineSnapButton?.contentTintColor = timelineView.snappingEnabled ? .systemBlue : .secondaryLabelColor
    }
    private func workspaceCard(title: String, body: String) -> NSView {
        let card = NSStackView(); card.orientation = .vertical; card.alignment = .leading; card.spacing = 12; card.wantsLayer = true; card.layer?.backgroundColor = NSColor(hex: "202833").cgColor
        let heading = NSTextField(labelWithString: title); heading.font = .systemFont(ofSize: 15, weight: .bold); heading.textColor = .white
        let text = NSTextField(wrappingLabelWithString: body); text.font = .systemFont(ofSize: 12); text.textColor = .secondaryLabelColor
        card.addArrangedSubview(heading); card.addArrangedSubview(text); card.addArrangedSubview(spacer()); card.edgeInsets = NSEdgeInsets(top: 30, left: 30, bottom: 30, right: 30)
        return card
    }

    private func inspector() -> NSView {
        let panel = NSStackView(); panel.orientation = .vertical; panel.alignment = .leading; panel.spacing = 8; panel.wantsLayer = true; panel.layer?.backgroundColor = NSColor(hex: "20232A").cgColor; panel.widthAnchor.constraint(equalToConstant: 270).isActive = true
        StudioTheme.shared.register(panel, as: .panel)
        let title = NSTextField(labelWithString: "INSPECTOR"); title.font = .systemFont(ofSize: 11, weight: .bold); panel.addArrangedSubview(title)
        panel.addArrangedSubview(divider())
        selectionLabel.font = .systemFont(ofSize: 12, weight: .semibold); selectionLabel.lineBreakMode = .byTruncatingMiddle; selectionLabel.maximumNumberOfLines = 2; panel.addArrangedSubview(selectionLabel)
        dynamicInspector.orientation = .vertical; dynamicInspector.alignment = .width; dynamicInspector.spacing = 8
        dynamicInspector.translatesAutoresizingMaskIntoConstraints = false
        let inspectorScroll = NSScrollView(); inspectorScroll.drawsBackground = false; inspectorScroll.hasVerticalScroller = true; inspectorScroll.autohidesScrollers = true; inspectorScroll.documentView = dynamicInspector
        panel.addArrangedSubview(inspectorScroll)
        NSLayoutConstraint.activate([
            dynamicInspector.leadingAnchor.constraint(equalTo: inspectorScroll.contentView.leadingAnchor),
            dynamicInspector.trailingAnchor.constraint(equalTo: inspectorScroll.contentView.trailingAnchor),
            dynamicInspector.topAnchor.constraint(equalTo: inspectorScroll.contentView.topAnchor),
            dynamicInspector.bottomAnchor.constraint(greaterThanOrEqualTo: inspectorScroll.contentView.bottomAnchor),
            dynamicInspector.widthAnchor.constraint(equalTo: inspectorScroll.contentView.widthAnchor)
        ])
        let note = NSTextField(wrappingLabelWithString: "Drop clips on the same track to place them side-by-side, or use V2/V3 for an overlay. ⌘-click selects more than one; Delete removes the visible selection."); note.font = .systemFont(ofSize: 10); note.textColor = .secondaryLabelColor; panel.addArrangedSubview(note)
        panel.edgeInsets = NSEdgeInsets(top: 14, left: 12, bottom: 14, right: 12)
        rebuildInspector()
        return panel
    }

    private func statusBar() -> NSView { let bar = NSStackView(); bar.orientation = .horizontal; bar.alignment = .centerY; bar.wantsLayer = true; bar.layer?.backgroundColor = NSColor(hex: "111317").cgColor; bar.heightAnchor.constraint(equalToConstant: 26).isActive = true; statusLabel.font = .systemFont(ofSize: 11); statusLabel.textColor = .secondaryLabelColor; bar.addArrangedSubview(statusLabel); bar.addArrangedSubview(spacer()); bar.edgeInsets = NSEdgeInsets(top: 0, left: 12, bottom: 0, right: 12); StudioTheme.shared.register(bar, as: .topBar); StudioTheme.shared.register(statusLabel, as: .secondaryText); return bar }
    private func divider() -> NSView { let line = NSView(); line.wantsLayer = true; line.layer?.backgroundColor = NSColor(hex: "363B46").cgColor; line.widthAnchor.constraint(equalToConstant: 1).isActive = true; StudioTheme.shared.register(line, as: .separator); return line }
    private func spacer() -> NSView { let v = NSView(); v.setContentHuggingPriority(.defaultLow, for: .horizontal); v.setContentHuggingPriority(.defaultLow, for: .vertical); return v }
    private func button(_ title: String, _ action: Selector) -> NSButton { let b = NSButton(title: title, target: self, action: action); b.bezelStyle = .rounded; b.font = .systemFont(ofSize: 11, weight: .medium); return b }
    private func fieldLabel(_ text: String) -> NSTextField { let l = NSTextField(labelWithString: text); l.font = .systemFont(ofSize: 9, weight: .bold); l.textColor = .secondaryLabelColor; return l }
    private func replaceTimeline(_ next: [TimelineClip], action: String, selection requestedSelection: Set<UUID>? = nil, primary requestedPrimary: UUID? = nil, playhead requestedPlayhead: Double? = nil, preservingColourDrafts: Bool = false, preservingEffectsDrafts: Bool = false) {
        let colourDrafts = preservingColourDrafts ? liveColourPreviewValues : [:]
        let effectsDrafts = preservingEffectsDrafts ? liveEffectsPreviewValues : [:]
        clearAllLivePreviews()
        let previous = timelineClips
        let previousSelection = selectedClipIDs
        let previousPrimary = selectedClipID
        let previousPlayhead = timelineView.currentPlayheadTime
        timelineClips = next
        let validIDs = Set(next.map(\.id))
        // Preserve the *other* open tool's draft before playhead callbacks or
        // player rebuilding can put saved values back into its controls.
        liveColourPreviewValues = colourDrafts.filter { validIDs.contains($0.key) }
        liveEffectsPreviewValues = effectsDrafts.filter { validIDs.contains($0.key) }
        rebuildLivePreviewStore()
        if let requestedSelection {
            selectedClipIDs = requestedSelection.intersection(validIDs)
            selectedClipID = requestedPrimary.flatMap { selectedClipIDs.contains($0) ? $0 : nil } ?? selectedClipIDs.first
            updateSelectionLabel()
        } else {
            selectedClipIDs.formIntersection(validIDs)
            if let selectedClipID, !selectedClipIDs.contains(selectedClipID) { self.selectedClipID = selectedClipIDs.first }
            if selectedClipIDs.isEmpty { selectedClipID = nil }
        }
        if let requestedPlayhead {
            timelineView.updatePlaybackPlayhead(max(0, requestedPlayhead))
            timelinePlayheadMoved(to: max(0, requestedPlayhead))
        }
        timelinePreviewNeedsRebuild = true
        timelinePreviewComposition = nil
        timelinePreviewVideoComposition = nil
        timelinePreviewAudioMix = nil
        timelinePreviewItem = nil
        timelinePreviewDuration = 0
        timelinePreviewSkippedNames = []
        timelinePreviewVideoRanges = []
        timelineSeekGeneration += 1
        clearTimelineItemObservers()
        if previewingTimeline { player.pause(); previewingTimeline = false }
        projectUndoManager.registerUndo(withTarget: self) { target in
            target.replaceTimeline(previous, action: action, selection: previousSelection, primary: previousPrimary, playhead: previousPlayhead)
        }
        projectUndoManager.setActionName(action)
        reloadTimeline()
        refreshVideoToolSelection()
        if !next.isEmpty {
            let end = next.map { $0.timelineStart + clipDuration($0) }.max() ?? 0
            previewTimeline(at: min(requestedPlayhead ?? previousPlayhead, end))
        } else {
            player.pause()
            player.replaceCurrentItem(with: nil)
            emptyPreviewLabel.stringValue = "Import media or drag a clip onto the timeline"
            emptyPreviewLabel.isHidden = false
        }
    }
    @objc private func undoEdit() {
        guard projectUndoManager.canUndo else { status("Nothing to undo."); return }
        projectUndoManager.undo(); refreshOpenStudiosAfterHistory(); rebuildInspector(); status("Undid last edit.")
    }
    @objc private func redoEdit() {
        guard projectUndoManager.canRedo else { status("Nothing to redo."); return }
        projectUndoManager.redo(); refreshOpenStudiosAfterHistory(); rebuildInspector(); status("Redid last edit.")
    }
    private func refreshOpenStudiosAfterHistory() {
        refreshVideoToolSelection()
    }
    private func refreshVideoToolSelection() {
        if let video = primarySelectedVideo() { loadEditingControls(from: video) }
        else {
            colorStudioController?.load(ColorControlValues(), selectionName: "No timeline video selected", isEnabled: false)
            effectsStudioController?.load(EffectControlValues(), selectionName: "No timeline video selected", property: activeKeyframeProperty, interpolation: activeKeyframeInterpolation, keyframeText: "Select a timeline video clip to edit effects.", clip: nil, timelineTime: 0)
            refreshColourScope()
        }
    }

    private func rebuildInspector() {
        dynamicInspector.arrangedSubviews.forEach { dynamicInspector.removeArrangedSubview($0); $0.removeFromSuperview() }
        switch currentPage {
        case .edit, .cut:
            dynamicInspector.addArrangedSubview(button("Select Tool", #selector(selectTool)))
            if currentPage == .cut { let blade = button("Blade Tool", #selector(activateBladeTool)); blade.contentTintColor = .systemOrange; dynamicInspector.addArrangedSubview(blade) }
            dynamicInspector.addArrangedSubview(fieldLabel("IN POINT (SECONDS)")); dynamicInspector.addArrangedSubview(inField)
            dynamicInspector.addArrangedSubview(fieldLabel("OUT POINT (0 = END)")); dynamicInspector.addArrangedSubview(outField)
            dynamicInspector.addArrangedSubview(button("Apply trim", #selector(applyTrim)))
            let cut = button("Cut at playhead", #selector(cutAtPlayhead)); cut.contentTintColor = .systemOrange; dynamicInspector.addArrangedSubview(cut)
            let remove = button("Remove selected clip", #selector(removeClip)); remove.contentTintColor = .systemRed; dynamicInspector.addArrangedSubview(remove)
        case .color:
            dynamicInspector.addArrangedSubview(NSTextField(wrappingLabelWithString: "Color controls now open in their own resizable native Color Studio window, so every setting stays on screen."))
            let studio = button("Open Color Studio", #selector(openColorStudio)); studio.contentTintColor = .systemOrange; dynamicInspector.addArrangedSubview(studio)
            dynamicInspector.addArrangedSubview(fieldLabel("The studio changes the selected video clip or every ⌘-selected video clip."))
            dynamicInspector.addArrangedSubview(button("Reset grade", #selector(resetColorGrade)))
        case .audio:
            dynamicInspector.addArrangedSubview(NSTextField(wrappingLabelWithString: "Use Selection: Single in the timeline bar (or ⌥-click) to move only sound. Use Linked to move video and sound together. Drag audio vertically to A1, A2, A3 or any new audio layer you need."))
            audioVolumeSlider.target = self; audioVolumeSlider.action = #selector(previewAudioVolume)
            dynamicInspector.addArrangedSubview(sliderRow("VOLUME", audioVolumeSlider))
            let apply = button("Apply volume", #selector(applyAudioVolume)); apply.contentTintColor = .systemGreen; dynamicInspector.addArrangedSubview(apply)
            dynamicInspector.addArrangedSubview(button("Mute selected audio", #selector(muteSelectedAudio)))
            let detach = button("Detach selected audio", #selector(detachSelectedAudio)); detach.contentTintColor = .systemOrange; dynamicInspector.addArrangedSubview(detach)
            dynamicInspector.addArrangedSubview(button("Select all timeline audio", #selector(selectAllTimeline)))
        case .effects:
            dynamicInspector.addArrangedSubview(NSTextField(wrappingLabelWithString: "Transforms, effects, and clip-local keyframes now open in their own resizable native Effects Studio window."))
            let studio = button("Open Effects Studio", #selector(openEffectsStudio)); studio.contentTintColor = .systemPurple; dynamicInspector.addArrangedSubview(studio)
            let keyStatus = NSTextField(wrappingLabelWithString: keyframeSummary()); keyStatus.font = .systemFont(ofSize: 10); keyStatus.textColor = .secondaryLabelColor; dynamicInspector.addArrangedSubview(keyStatus)
            dynamicInspector.addArrangedSubview(button("Reset selected effects", #selector(resetSelectedGrades)))
        case .media:
            dynamicInspector.addArrangedSubview(NSTextField(wrappingLabelWithString: "Import adds clips to the Media Pool and the timeline. Select any Media Pool clip and add another copy whenever you need it."))
            let add = button("Add selected to timeline", #selector(addSelectedAssetToTimeline)); add.contentTintColor = .systemBlue; dynamicInspector.addArrangedSubview(add)
            dynamicInspector.addArrangedSubview(button("Add all to timeline", #selector(addAllMediaToTimeline)))
        case .scene3D:
            dynamicInspector.addArrangedSubview(NSTextField(wrappingLabelWithString: "3D scenes are saved as editable data inside your NetVista Studio project. You can import your own models and keep working without rendering. Render Clip is only needed when you want the scene on the video timeline."))
            let open = button("Continue Current Scene", #selector(open3DSceneEditor)); open.contentTintColor = .systemTeal; dynamicInspector.addArrangedSubview(open)
            let newScene = button("New 3D Scene", #selector(startNew3DScene)); newScene.contentTintColor = .systemBlue; dynamicInspector.addArrangedSubview(newScene)
            let saveScene = button("Save Editable Scene in Project…", #selector(saveProject)); saveScene.contentTintColor = .systemGreen; dynamicInspector.addArrangedSubview(saveScene)
            let edit = button("Edit selected 3D scene", #selector(editSelected3DScene)); edit.isEnabled = selectedSceneID() != nil; dynamicInspector.addArrangedSubview(edit)
            dynamicInspector.addArrangedSubview(fieldLabel("SCENES IN THIS PROJECT: \(storedScenes.count)"))
            if storedScenes.isEmpty {
                let empty = NSTextField(wrappingLabelWithString: "Your first scene will appear here when you save the project. No video render is required.")
                empty.font = .systemFont(ofSize: 10)
                empty.textColor = .tertiaryLabelColor
                dynamicInspector.addArrangedSubview(empty)
            } else {
                for stored in storedScenes {
                    let suffix = stored.renderedURL == nil ? " — editable only" : " — timeline-ready"
                    let sceneButton = button("Open \(stored.document.title)\(suffix)", #selector(openSavedScene(_:)))
                    sceneButton.identifier = NSUserInterfaceItemIdentifier(stored.id.uuidString)
                    dynamicInspector.addArrangedSubview(sceneButton)
                }
            }
        case .mods:
            dynamicInspector.addArrangedSubview(NSTextField(wrappingLabelWithString: "Install .netvistamod packages, review their creator and capabilities, then choose whether to enable them. Installed mods start disabled."))
            dynamicInspector.addArrangedSubview(fieldLabel("ACTIVE THEME: \(StudioTheme.shared.activeThemeName)"))
            dynamicInspector.addArrangedSubview(fieldLabel("INSTALLED PACKAGES: \(ModManager.shared.installedMods.count)"))
            dynamicInspector.addArrangedSubview(button("Open Mods Folder", #selector(openModsFolder)))
            dynamicInspector.addArrangedSubview(button("Restore Default Theme", #selector(restoreDefaultTheme)))
        case .export:
            dynamicInspector.addArrangedSubview(NSTextField(wrappingLabelWithString: "The native renderer supports 1080p, 4K and 8K with MP4 or MOV. It includes timeline placement, trims, layers, transform keyframes and mixed audio without requiring FFmpeg."))
            let export = button("Export Movie…", #selector(exportFromCurrentSettings)); export.contentTintColor = .systemBlue; dynamicInspector.addArrangedSubview(export)
            let cancel = button("Cancel active export", #selector(cancelNativeExport)); cancel.isEnabled = activeExportJob != nil; dynamicInspector.addArrangedSubview(cancel)
        }
    }
    @objc private func openModsFolder() { handleModStudioAction(.openModsFolder) }
    @objc private func restoreDefaultTheme() {
        do { try ModManager.shared.resetTheme(); rebuildInspector(); status("Restored the NetVista default theme.") }
        catch { status("Could not restore theme: \(error.localizedDescription)") }
    }
    private let transformKeyframeProperties: [AnimatableProperty] = [.positionX, .positionY, .scale, .rotation, .opacity]
    private var activeKeyframeInterpolation: KeyframeInterpolation = .easeInOut
    private func inspectorHeading(_ text: String) -> NSTextField { let label = fieldLabel(text); label.textColor = NSColor(hex: "7FA9FF"); label.font = .systemFont(ofSize: 10, weight: .bold); return label }
    private func sliderRow(_ title: String, _ slider: NSSlider) -> NSStackView { let row = NSStackView(); row.orientation = .vertical; row.alignment = .width; row.spacing = 3; row.addArrangedSubview(fieldLabel(title)); row.addArrangedSubview(slider); return row }
    private func compactButtonRow(_ buttons: [NSButton]) -> NSStackView { let row = NSStackView(); row.orientation = .horizontal; row.alignment = .centerY; row.spacing = 5; buttons.forEach { row.addArrangedSubview($0) }; return row }

    @objc private func changePage(_ sender: NSButton) { if let name = sender.identifier?.rawValue, let page = StudioPage(rawValue: name) { selectPage(page) } }
    private func selectPage(_ page: StudioPage) {
        currentPage = page
        pageLabel.stringValue = "\(page.rawValue.uppercased()) WORKSPACE"
        bladeToolActive = page == .cut
        timelineView.bladeMode = bladeToolActive
        for (key, button) in pageButtons { button.contentTintColor = key == page ? .systemBlue : .secondaryLabelColor }
        rebuildInspector(); rebuildWorkspace(); status("\(page.rawValue) workspace opened.")
        if page == .color || page == .effects || page == .scene3D {
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                if page == .color { self.openColorStudio() }
                else if page == .effects { self.openEffectsStudio() }
                else { self.open3DSceneEditor() }
            }
        }
    }

    @objc private func importMedia() {
        let panel = NSOpenPanel(); panel.title = "Import media and add it to the timeline"; panel.allowsMultipleSelection = true; panel.canChooseFiles = true; panel.canChooseDirectories = false; panel.allowedContentTypes = [.movie, .audio, .mpeg4Movie, .quickTimeMovie]
        setDownloadsAsInitialDirectory(for: panel)
        guard panel.runModal() == .OK else { return }; addMedia(panel.urls, addToTimeline: true)
    }
    @objc private func addAllMediaToTimeline() {
        guard !media.isEmpty else { status("Import media first."); return }
        addAssetsToTimeline(media, at: nextTimelineStart(for: 0, kind: .video), track: 0, action: "Add All Clips")
    }
    @objc private func addSelectedAssetToTimeline() {
        guard let id = selectedAssetID, let asset = media.first(where: { $0.id == id }) else { status("Select a Media Pool clip first."); return }
        addAssetsToTimeline([asset], at: nil, track: 0, action: "Add Clip")
    }
    @objc private func selectTool() {
        bladeToolActive = false
        timelineView.bladeMode = false
        updateTimelineToolbarState()
        status("Select Tool active. Drag a clip to move it.")
    }
    private func changeTimelineZoom(to scale: CGFloat, fit: Bool = false) {
        if fit { timelineView.toggleFit() }
        else { timelineView.setZoom(scale, anchorTime: timelineView.currentPlayheadTime) }
        status(fit ? "Timeline fitted to the available width." : "Timeline zoom: \(Int((timelineView.zoomScale / 40 * 100).rounded()))%")
    }
    @objc private func zoomTimelineIn() { changeTimelineZoom(to: timelineView.zoomScale * 1.35) }
    @objc private func zoomTimelineOut() { changeTimelineZoom(to: timelineView.zoomScale / 1.35) }
    @objc private func fitTimeline() {
        changeTimelineZoom(to: timelineView.fittedZoom(for: timelineView.bounds.width), fit: true)
    }
    @objc private func toggleTimelineSnapping() {
        timelineView.snappingEnabled.toggle()
        updateTimelineToolbarState()
        status(timelineView.snappingEnabled ? "Timeline snapping is on." : "Timeline snapping is off; edits still stay frame-accurate.")
    }
    @objc private func decreaseTimelineTrackHeight() { timelineView.adjustTrackHeight(by: -8) }
    @objc private func increaseTimelineTrackHeight() { timelineView.adjustTrackHeight(by: 8) }
    func timelineSelectToolRequested() { selectTool() }
    func timelineBladeToolRequested() { activateBladeTool() }
    func timelineSnappingRequested() { toggleTimelineSnapping() }
    func timelinePlaybackRequested() { togglePlayback() }
    @objc private func toggleSelectionMode() {
        selectLinkedPairs.toggle()
        timelineView.selectsLinkedPairs = selectLinkedPairs
        updateTimelineToolbarState()
        status(selectLinkedPairs ? "Linked selection active. Clicking a video or its sound selects both." : "Single selection active. Clicking selects only that video or sound clip.")
    }
    @objc private func activateBladeTool() {
        bladeToolActive = true
        timelineView.bladeMode = true
        updateTimelineToolbarState()
        status("Blade Tool active. Click a clip to split it.")
    }
    func addMedia(_ urls: [URL], addToTimeline: Bool, at timelineStart: Double? = nil, track: Int = 0, dropKind: MediaKind? = nil) {
        let requestedURLs = urls.filter(\.isFileURL)
        guard !requestedURLs.isEmpty else { status("Choose one or more media files."); return }
        let knownAssets = Dictionary(uniqueKeysWithValues: media.map { ($0.url, $0) })
        let newURLs = requestedURLs.filter { knownAssets[$0] == nil }
        if newURLs.isEmpty {
            guard addToTimeline else { status("Those files are already in the Media Pool."); return }
            let existing = requestedURLs.compactMap { knownAssets[$0] }
            addAssetsToTimeline(existing, at: timelineStart, track: track, dropKind: dropKind, action: "Add Existing Media")
            return
        }
        status("Reading \(newURLs.count) media file(s)…")
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let assets = newURLs.map { self?.describeAsset($0) }.compactMap { $0 }
            DispatchQueue.main.async { self?.finishImport(assets, requestedURLs: requestedURLs, knownAssets: knownAssets, addToTimeline: addToTimeline, at: timelineStart, track: track, dropKind: dropKind) }
        }
    }
    private func finishImport(_ assets: [MediaAsset], requestedURLs: [URL], knownAssets: [URL: MediaAsset], addToTimeline: Bool, at timelineStart: Double?, track: Int, dropKind: MediaKind?) {
        let newAssets = assets.filter { asset in !media.contains(where: { $0.url == asset.url }) }
        media.append(contentsOf: newAssets)
        if let first = newAssets.first { selectedAssetID = first.id; if !addToTimeline { preview(first.url) } }
        var resolvedAssets = knownAssets
        for asset in newAssets { resolvedAssets[asset.url] = asset }
        let placement = requestedURLs.compactMap { resolvedAssets[$0] }
        if addToTimeline {
            addAssetsToTimeline(placement, at: timelineStart, track: track, dropKind: dropKind, action: "Import Clips")
        }
        reloadMedia()
        if addToTimeline { status("Imported \(newAssets.count) new file(s) and added \(placement.count) clip(s) to the timeline.") }
        else { status("Imported \(newAssets.count) file(s) to the Media Pool.") }
    }
    private func nextTimelineStart(for track: Int, kind: MediaKind) -> Double {
        timelineClips.filter { $0.kind == kind && $0.track == track }.map { $0.timelineStart + clipDuration($0) }.max() ?? 0
    }
    private func clipDuration(_ clip: TimelineClip) -> Double { clip.outPoint > clip.inPoint ? clip.outPoint - clip.inPoint : 6 }
    private func placementIntervals(in layout: [TimelineClip]) -> [TimelineLaneInterval] {
        layout.map { clip in
            TimelineLaneInterval(kind: clip.kind, track: clip.track, start: clip.timelineStart, duration: clipDuration(clip))
        }
    }
    private func resolvedPlacementStart(
        requested: Double,
        duration: Double,
        kind: MediaKind,
        track: Int,
        in layout: [TimelineClip]
    ) -> Double {
        TimelineLanePlacement.nearestStart(
            requested: requested,
            duration: duration,
            kind: kind,
            track: track,
            stationary: placementIntervals(in: layout)
        )
    }
    private func firstAvailableTrack(
        kind: MediaKind,
        preferredTrack: Int,
        start: Double,
        duration: Double,
        in layout: [TimelineClip]
    ) -> Int {
        let stationary = placementIntervals(in: layout)
        let highest = layout.filter { $0.kind == kind }.map(\.track).max() ?? -1
        let upper = max(preferredTrack, highest + 1)
        for candidate in max(0, preferredTrack)...max(0, upper) {
            let moving = [TimelineLaneInterval(kind: kind, track: candidate, start: start, duration: duration)]
            if TimelineLanePlacement.isAvailable(moving, among: stationary, delta: 0) { return candidate }
        }
        return max(0, upper + 1)
    }
    private func describeAsset(_ url: URL) -> MediaAsset {
        let asset = AVURLAsset(url: url)
        let durationValue = CMTimeGetSeconds(asset.duration)
        let duration = durationValue.isFinite && durationValue > 0 ? durationValue : 6
        let isAudio = asset.tracks(withMediaType: .video).isEmpty
        let hasAudio = !asset.tracks(withMediaType: .audio).isEmpty
        return MediaAsset(name: url.lastPathComponent, url: url, kind: isAudio ? .audio : .video, duration: duration, hasAudio: hasAudio)
    }
    private func addAssetsToTimeline(_ assets: [MediaAsset], at start: Double? = nil, track: Int = 0, dropKind: MediaKind? = nil, action: String) {
        guard !assets.isEmpty else { status("There are no usable clips to add."); return }
        var next = timelineClips
        var trackCursors: [String: Double] = [:]
        var createdIDs = Set<UUID>()
        var firstCreatedVideo: TimelineClip?
        for asset in assets {
            // Finder can contain audio-only MOV/MP4 files. If asynchronous media
            // inspection disagrees with the lane preview, use that media type's
            // first track instead of silently placing A/V on an unrelated number.
            let actualTrack = max(0, dropKind == nil || dropKind == asset.kind ? track : 0)
            let cursorKey = "\(asset.kind.rawValue)-\(actualTrack)"
            let requestedPosition = trackCursors[cursorKey] ?? (start ?? nextTimelineStart(for: actualTrack, kind: asset.kind))
            let duration = max(1 / TimelineLanePlacement.frameRate, asset.duration)
            let position = resolvedPlacementStart(
                requested: requestedPosition,
                duration: duration,
                kind: asset.kind,
                track: actualTrack,
                in: next
            )
            let group = asset.kind == .video && asset.hasAudio ? UUID() : nil
            let clip = TimelineClip(assetID: asset.id, name: asset.name, url: asset.url, outPoint: asset.duration, timelineStart: position, track: actualTrack, kind: asset.kind, groupID: group)
            next.append(clip); createdIDs.insert(clip.id)
            if firstCreatedVideo == nil, clip.kind == .video { firstCreatedVideo = clip }
            if let group {
                // Keep picture timing exactly where the user dropped it. If A1
                // is occupied by an intentional video overlay, place its linked
                // sound on the first free audio layer instead of shifting the
                // video away from the requested V2/V3 overlay.
                let audioTrack = firstAvailableTrack(kind: .audio, preferredTrack: 0, start: position, duration: duration, in: next)
                let linkedAudio = TimelineClip(assetID: asset.id, name: asset.name, url: asset.url, outPoint: asset.duration, timelineStart: position, track: audioTrack, kind: .audio, groupID: group)
                next.append(linkedAudio); createdIDs.insert(linkedAudio.id)
            }
            trackCursors[cursorKey] = position + max(0.5, duration)
        }
        let primary = firstCreatedVideo ?? next.first(where: { createdIDs.contains($0.id) })
        replaceTimeline(
            next,
            action: action,
            selection: createdIDs,
            primary: primary?.id,
            playhead: primary?.timelineStart ?? timelineView.currentPlayheadTime
        )
        // Revealing is intentional for a new import only. Generic selection and
        // move commits never queue a later scroll underneath an active drag.
        if let primary { timelineView.revealClip(primary.id) }
        if timelinePreviewSkippedNames.isEmpty {
            status("Added \(assets.count) media clip\(assets.count == 1 ? "" : "s") to the timeline.")
        } else {
            status("Added the clips, but the preview could not read: \(timelinePreviewSkippedNames.joined(separator: ", ")).")
        }
    }
    func addAsset(at index: Int, at start: Double? = nil, track: Int = 0) { guard media.indices.contains(index) else { return }; addAssetsToTimeline([media[index]], at: start, track: track, action: "Add Clip") }
    func mediaKind(at index: Int) -> MediaKind? { media.indices.contains(index) ? media[index].kind : nil }
    func resolvedDropStart(forAssetAt index: Int, requested: Double, track: Int) -> Double? {
        guard media.indices.contains(index) else { return nil }
        let asset = media[index]
        return resolvedPlacementStart(
            requested: requested,
            duration: max(1 / TimelineLanePlacement.frameRate, asset.duration),
            kind: asset.kind,
            track: max(0, track),
            in: timelineClips
        )
    }
    func commitTimelineLayout(_ layout: [TimelineClip], selected: Set<UUID>, primary: UUID? = nil) {
        commitTimelineEdit(layout, selected: selected, primary: primary, action: "Move Clips")
    }
    func commitTimelineEdit(_ layout: [TimelineClip], selected: Set<UUID>, primary requestedPrimary: UUID? = nil, action: String) {
        guard layout != timelineClips else { reloadTimeline(); return }
        let primary = requestedPrimary.flatMap { id in layout.first(where: { $0.id == id && selected.contains(id) }) }
            ?? layout.first(where: { selected.contains($0.id) })
        replaceTimeline(
            layout,
            action: action,
            selection: selected,
            primary: primary?.id,
            playhead: timelineView.currentPlayheadTime
        )
        status("\(action) applied to \(selected.count) clip\(selected.count == 1 ? "" : "s").")
    }
    func timelinePlayheadMoved(to time: Double) {
        let totalFrames = Int((max(0, time) * 30).rounded())
        let frames = totalFrames % 30
        let seconds = (totalFrames / 30) % 60
        let minutes = (totalFrames / 1800) % 60
        let hours = totalFrames / 108000
        playheadLabel.stringValue = String(format: "%02d:%02d:%02d:%02d", hours, minutes, seconds, frames)
        if colorStudioWindow?.isVisible == true { _ = currentScopeImage() }
        if let clip = primarySelectedVideo(), time >= clip.timelineStart, time <= clip.timelineStart + clipDuration(clip) {
            effectsStudioController?.updatePlayhead(
                localTime: clip.localTime(at: time),
                evaluatedValues: evaluatedEffectValues(for: clip, at: time)
            )
        }
    }
    private func evaluatedEffectValues(for clip: TimelineClip, at timelineTime: Double) -> EffectControlValues {
        // Effects Studio stores unapplied slider edits in the live preview
        // store. Reading only the saved clip here made the 30 fps playhead
        // observer push stale values back into the controls after every drag.
        let previewClip = TimelineLiveEffectStore.shared.resolved(clip)
        var values = EffectControlValues(previewClip)
        values.transform.positionX = previewClip.value(for: .positionX, at: timelineTime)
        values.transform.positionY = previewClip.value(for: .positionY, at: timelineTime)
        values.transform.scale = previewClip.value(for: .scale, at: timelineTime)
        values.transform.rotation = previewClip.value(for: .rotation, at: timelineTime)
        values.transform.opacity = previewClip.value(for: .opacity, at: timelineTime)
        values.effects.crop.left = previewClip.value(for: .cropLeft, at: timelineTime)
        values.effects.crop.right = previewClip.value(for: .cropRight, at: timelineTime)
        values.effects.crop.top = previewClip.value(for: .cropTop, at: timelineTime)
        values.effects.crop.bottom = previewClip.value(for: .cropBottom, at: timelineTime)
        values.effects.ultraKey.tolerance = previewClip.value(for: .ultraKeyTolerance, at: timelineTime)
        values.effects.ultraKey.soften = previewClip.value(for: .ultraKeySoftness, at: timelineTime)
        values.effects.ultraKey.choke = previewClip.value(for: .ultraKeyChoke, at: timelineTime)
        values.effects.ultraKey.spill = previewClip.value(for: .ultraKeySpill, at: timelineTime)
        values.effects.blurRadius = previewClip.value(for: .blurRadius, at: timelineTime)
        values.effects.sharpenAmount = previewClip.value(for: .sharpenAmount, at: timelineTime)
        values.effects.vignetteIntensity = previewClip.value(for: .vignetteIntensity, at: timelineTime)
        values.effects.monochromeAmount = previewClip.value(for: .monochromeAmount, at: timelineTime)
        values.effects.sepiaAmount = previewClip.value(for: .sepiaAmount, at: timelineTime)
        return values
    }
    /// Called only for an intentional ruler/canvas click.  Periodic player updates
    /// use `timelinePlayheadMoved`, so this never creates a seek feedback loop.
    func timelinePlayheadSelected(to time: Double) {
        timelinePlayheadMoved(to: time)
        guard previewingTimeline, let item = timelinePreviewItem, player.currentItem === item else { return }
        player.pause()
        requestTimelineSeek(
            on: item,
            requestedTime: time,
            playWhenReady: false,
            showsPreparingOverlay: isTimelineCut(time)
        )
    }
    @discardableResult
    func cutTimelineClips(_ ids: Set<UUID>, at time: Double, includeLinked: Bool = true) -> Bool {
        guard !ids.isEmpty else { status("Select a clip, then place the playhead where you want to cut."); return false }
        let groupIDs = includeLinked ? Set(timelineClips.filter { ids.contains($0.id) }.compactMap(\.groupID)) : []
        let targetIDs = includeLinked
            ? ids.union(timelineClips.filter { clip in clip.groupID.map { groupIDs.contains($0) } ?? false }.map(\.id))
            : ids
        var newGroups: [UUID: UUID] = [:]
        var rightIDs = Set<UUID>()
        var result: [TimelineClip] = []
        var splitCount = 0
        for clip in timelineClips {
            let duration = clipDuration(clip)
            let clipEnd = clip.timelineStart + duration
            guard targetIDs.contains(clip.id), time > clip.timelineStart + (1.0 / 30.0), time < clipEnd - (1.0 / 30.0) else {
                result.append(clip); continue
            }
            let sourceCut = clip.inPoint + (time - clip.timelineStart)
            let animationSplit = clip.splitAnimation(at: time - clip.timelineStart)
            var left = clip
            left.outPoint = sourceCut
            left.animation = animationSplit.left
            var right = clip
            right.id = UUID()
            right.inPoint = sourceCut
            right.timelineStart = time
            right.animation = animationSplit.right
            if let oldGroup = clip.groupID {
                let newGroup = newGroups[oldGroup] ?? UUID()
                newGroups[oldGroup] = newGroup
                right.groupID = newGroup
            }
            result.append(left); result.append(right)
            rightIDs.insert(right.id)
            splitCount += 1
        }
        guard splitCount > 0 else { status("Put the playhead inside a selected clip before cutting."); return false }
        let primary = result.first(where: { rightIDs.contains($0.id) })
        replaceTimeline(
            result,
            action: "Cut Clips",
            selection: rightIDs,
            primary: primary?.id,
            playhead: primary?.timelineStart ?? time
        )
        if let primary {
            if currentPage == .color { preview(primary.url, grade: primary) }
        }
        status("Cut \(splitCount) clip\(splitCount == 1 ? "" : "s") at the playhead.")
        return true
    }

    private func reloadMedia() {
        mediaList.arrangedSubviews.forEach { mediaList.removeArrangedSubview($0); $0.removeFromSuperview() }
        if media.isEmpty { let empty = NSTextField(wrappingLabelWithString: "No media yet.\n\nClick Import or drop files on Video 1."); empty.textColor = .secondaryLabelColor; empty.alignment = .center; mediaList.addArrangedSubview(empty); return }
        for (index, asset) in media.enumerated() { let row = MediaRowButton(asset: asset, index: index, controller: self); row.state = selectedAssetID == asset.id ? .on : .off; mediaList.addArrangedSubview(row) }
    }
    private func replaceMedia(_ next: [MediaAsset], action: String, selection requestedSelection: UUID?) {
        let previous = media
        let previousSelection = selectedAssetID
        media = next
        selectedAssetID = requestedSelection.flatMap { id in next.contains(where: { $0.id == id }) ? id : nil }
        projectUndoManager.registerUndo(withTarget: self) { target in
            target.replaceMedia(previous, action: action, selection: previousSelection)
        }
        projectUndoManager.setActionName(action)
        reloadMedia()
    }
    @objc private func removeSelectedMedia() {
        guard let assetID = selectedAssetID, let asset = media.first(where: { $0.id == assetID }) else {
            status("Select a Media Pool item before removing it.")
            return
        }
        let timelineUseCount = timelineClips.filter { $0.assetID == assetID }.count
        let belongsToScene = storedScenes.contains { $0.mediaAssetID == assetID }
        guard timelineUseCount == 0, !belongsToScene else {
            NSSound.beep()
            let location = belongsToScene ? "an editable 3D scene" : "\(timelineUseCount) timeline clip\(timelineUseCount == 1 ? "" : "s")"
            status("Cannot remove \(asset.name): it is still used by \(location). Delete those timeline clips first; no source files were changed.")
            return
        }
        let remaining = media.filter { $0.id != assetID }
        replaceMedia(remaining, action: "Remove Media", selection: remaining.first?.id)
        player.pause()
        timelineSeekGeneration += 1
        clearTimelineItemObservers()
        player.replaceCurrentItem(with: nil)
        previewingTimeline = false
        emptyPreviewLabel.stringValue = "Select a Media Pool clip or timeline clip"
        emptyPreviewLabel.isHidden = false
        status("Removed \(asset.name) from the Media Pool. The original file remains safely on disk.")
    }
    func selectAsset(at index: Int) {
        guard media.indices.contains(index) else { return }
        clearAllLivePreviews()
        selectedAssetID = media[index].id
        selectedClipID = nil
        selectedClipIDs.removeAll()
        colorStudioController?.load(ColorControlValues(), selectionName: "No timeline video selected", isEnabled: false)
        effectsStudioController?.load(EffectControlValues(), selectionName: "No timeline video selected", property: activeKeyframeProperty, interpolation: activeKeyframeInterpolation, keyframeText: "Select a timeline video clip to edit effects.", clip: nil, timelineTime: 0)
        preview(media[index].url)
        reloadTimeline()
        status("Selected \(media[index].name). Drag it onto Video 1 to edit it.")
    }
    func selectTimeline(index: Int, additive: Bool = false, solo: Bool = false) {
        guard timelineClips.indices.contains(index) else { return }
        let clip = timelineClips[index]
        let linkedIDs = Set(timelineClips.filter { candidate in candidate.groupID != nil && candidate.groupID == clip.groupID }.map(\.id))
        let clickSelection = solo ? Set([clip.id]) : (linkedIDs.isEmpty ? Set([clip.id]) : linkedIDs)
        var nextSelection = selectedClipIDs
        if additive {
            if nextSelection.contains(clip.id) { nextSelection.subtract(clickSelection) } else { nextSelection.formUnion(clickSelection) }
        } else { nextSelection = clickSelection }
        selectTimelineClips(nextSelection, primary: nextSelection.contains(clip.id) ? clip.id : nextSelection.first)
    }
    func selectTimelineClips(_ requestedIDs: Set<UUID>, primary requestedPrimary: UUID?) {
        let validIDs = Set(timelineClips.map(\.id))
        let nextIDs = requestedIDs.intersection(validIDs)
        let nextPrimary = requestedPrimary.flatMap { nextIDs.contains($0) ? $0 : nil }
            ?? timelineClips.first(where: { nextIDs.contains($0.id) })?.id
        // A mouse-down on the current selection must not rebuild the inspector,
        // timeline geometry and player before the drag has even started.
        guard nextIDs != selectedClipIDs || nextPrimary != selectedClipID else { return }

        clearAllLivePreviews()
        selectedClipIDs = nextIDs
        selectedClipID = nextPrimary
        if selectedClipIDs.isEmpty {
            selectedClipID = nil
            updateSelectionLabel()
            colorStudioController?.load(ColorControlValues(), selectionName: "No timeline video selected", isEnabled: false)
            effectsStudioController?.load(EffectControlValues(), selectionName: "No timeline video selected", property: activeKeyframeProperty, interpolation: activeKeyframeInterpolation, keyframeText: "Select a timeline video clip to edit effects.", clip: nil, timelineTime: 0)
            if currentPage == .effects || currentPage == .scene3D { rebuildInspector() }
            reloadTimeline()
            status("Timeline selection cleared.")
            return
        }
        guard let primary = timelineClips.first(where: { $0.id == selectedClipID }) else { return }
        selectedAssetID = primary.assetID
        selectionLabel.stringValue = selectedClipIDs.count > 1 ? "\(selectedClipIDs.count) clips selected" : primary.name
        inField.stringValue = String(format: "%.2f", primary.inPoint); outField.stringValue = String(format: "%.2f", primary.outPoint)
        loadEditingControls(from: primary)
        if currentPage == .effects || currentPage == .scene3D { rebuildInspector() }
        // Selection must never jump the playhead. If the Media Pool/source
        // viewer was active, return to the program timeline at its existing
        // position; otherwise leave the current player item untouched.
        if !previewingTimeline { previewTimeline(at: timelineView.currentPlayheadTime) }
        reloadTimeline()
        status(selectedClipIDs.count > 1 ? "\(selectedClipIDs.count) timeline clips selected." : "Selected \(primary.name) in Timeline 1.")
    }
    private func preview(_ url: URL, grade: TimelineClip? = nil) {
        emptyPreviewLabel.isHidden = true
        let wasTimelinePreview = previewingTimeline
        previewingTimeline = false
        timelineSeekGeneration += 1
        clearTimelineItemObservers()
        if let grade, !wasTimelinePreview,
           let state = liveGradePreviewState,
           state.sourceURL == url.standardizedFileURL,
           state.clipID == grade.id,
           player.currentItem != nil {
            state.update(grade)
            // Playback naturally picks up the new grade on its next frame. A
            // zero-distance seek refreshes a paused viewer without replacing
            // its item or jumping back to the beginning.
            if player.rate == 0 {
                let current = player.currentTime()
                player.seek(to: current, toleranceBefore: .zero, toleranceAfter: .zero)
            }
            return
        }
        let item = AVPlayerItem(url: url)
        if let grade {
            let asset = AVURLAsset(url: url)
            let state = LiveGradePreviewState(sourceURL: url, clip: grade)
            liveGradePreviewState = state
            item.videoComposition = AVVideoComposition(asset: asset, applyingCIFiltersWithHandler: { request in
                // This source-only viewer intentionally uses the same visual
                // pipeline as timeline playback and final delivery. Convert the
                // asset clock to the clip's timeline clock so local keyframes
                // remain aligned with the visible trimmed media.
                let grade = state.clip()
                let timelineTime = grade.timelineStart + max(0, request.compositionTime.seconds - grade.inPoint)
                let image = NativeTimelineVisualPipeline.applyGrade(
                    to: request.sourceImage,
                    clip: grade,
                    timelineTime: timelineTime
                )
                request.finish(with: image, context: nil)
            })
        } else {
            liveGradePreviewState = nil
        }
        player.replaceCurrentItem(with: item)
        if let grade, grade.inPoint > 0 {
            player.seek(to: CMTime(seconds: grade.inPoint, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        }
    }
    private func timelineVideoStarting(at time: Double) -> TimelinePreviewVideoRange? {
        let tolerance = 1.0 / 300.0
        let candidates = timelinePreviewVideoRanges.filter { range in
            abs(range.logicalStart - time) <= tolerance || abs(range.resolvedStart - time) <= tolerance
        }
        if let selectedClipID, let selected = candidates.first(where: { $0.clipID == selectedClipID }) { return selected }
        return candidates.max { left, right in
            if left.track != right.track { return left.track < right.track }
            return left.resolvedStart < right.resolvedStart
        }
    }
    private func isTimelineCut(_ time: Double) -> Bool {
        timelineVideoStarting(at: time) != nil
    }
    /// A paused custom composition can receive no decoded source frame exactly
    /// on a hard cut. Render one frame inside the new clip while keeping the
    /// visible playhead at the user's requested edit point.
    private func stabilizedTimelineRenderTime(for requestedTime: Double) -> Double {
        let requested = min(max(0, requestedTime), timelinePreviewDuration)
        if timelinePreviewDuration > (1.0 / 30.0), requested >= timelinePreviewDuration - (1.0 / 600.0) {
            // Composition time ranges are end-exclusive; asking for the exact
            // duration has no source frame and is expected to render black.
            return max(0, timelinePreviewDuration - (1.0 / 30.0))
        }
        guard let startingClip = timelineVideoStarting(at: requested) else { return requested }
        let duration = max(1.0 / 600.0, startingClip.end - startingClip.resolvedStart)
        let clipEnd = min(timelinePreviewDuration, startingClip.end)
        let latestInside = clipEnd - (1.0 / 600.0)
        guard latestInside > startingClip.resolvedStart else { return requested }
        let inset = min(1.0 / 30.0, max(1.0 / 600.0, duration * 0.2))
        return min(latestInside, max(requested, startingClip.resolvedStart + inset))
    }
    private func requestTimelineSeek(
        on item: AVPlayerItem,
        requestedTime: Double,
        playWhenReady: Bool,
        showsPreparingOverlay: Bool
    ) {
        let requested = min(max(0, requestedTime), timelinePreviewDuration)
        let renderTime = playWhenReady ? requested : stabilizedTimelineRenderTime(for: requested)
        timelineSeekGeneration += 1
        let generation = timelineSeekGeneration
        pendingTimelineSeek = PendingTimelineSeek(
            item: item,
            requestedTime: requested,
            renderTime: renderTime,
            playWhenReady: playWhenReady,
            generation: generation,
            showsPreparingOverlay: showsPreparingOverlay
        )
        previewingTimeline = true
        if showsPreparingOverlay {
            emptyPreviewLabel.stringValue = "Updating timeline preview…"
            emptyPreviewLabel.isHidden = false
        }
        timelineView.updatePlaybackPlayhead(requested)
        timelinePlayheadMoved(to: requested)

        if item.status == .readyToPlay {
            performPendingTimelineSeekIfReady(for: item)
        } else if item.status == .failed {
            pendingTimelineSeek = nil
            let reason = item.error?.localizedDescription ?? "The media could not be decoded."
            emptyPreviewLabel.stringValue = "Timeline preview failed\n\(reason)"
            emptyPreviewLabel.isHidden = false
            status("Timeline preview failed: \(reason)")
        }
    }
    private func performPendingTimelineSeekIfReady(for item: AVPlayerItem) {
        guard item.status == .readyToPlay,
              let request = pendingTimelineSeek,
              request.item === item,
              request.generation == timelineSeekGeneration,
              player.currentItem === item,
              previewingTimeline else { return }
        pendingTimelineSeek = nil
        item.cancelPendingSeeks()
        let destination = CMTime(seconds: request.renderTime, preferredTimescale: 600)
        let toleranceAfter = CMTime(value: 1, timescale: 30)
        player.seek(to: destination, toleranceBefore: .zero, toleranceAfter: toleranceAfter) { [weak self, weak item] finished in
            DispatchQueue.main.async {
                guard let self, let item, finished,
                      request.generation == self.timelineSeekGeneration,
                      self.previewingTimeline,
                      self.player.currentItem === item else { return }
                if request.playWhenReady {
                    self.emptyPreviewLabel.isHidden = true
                    self.timelineView.updatePlaybackPlayhead(request.renderTime)
                    self.timelinePlayheadMoved(to: request.renderTime)
                    self.player.play()
                    self.status("Playing the timeline sequence.")
                    return
                }
                if !request.showsPreparingOverlay {
                    self.emptyPreviewLabel.isHidden = true
                    self.timelineView.updatePlaybackPlayhead(request.requestedTime)
                    self.timelinePlayheadMoved(to: request.requestedTime)
                    return
                }

                // A distinct second paused seek forces AVPlayer to ask the
                // compositor for a fresh frame. Without it, a transiently
                // missing decoder frame at a cut can remain black forever.
                let refreshTime = min(self.timelinePreviewDuration, request.renderTime + (1.0 / 600.0))
                let refreshDestination = CMTime(seconds: refreshTime, preferredTimescale: 600)
                self.player.seek(to: refreshDestination, toleranceBefore: .zero, toleranceAfter: toleranceAfter) { [weak self, weak item] _ in
                    DispatchQueue.main.async {
                        guard let self, let item,
                              request.generation == self.timelineSeekGeneration,
                              self.previewingTimeline,
                              self.player.currentItem === item else { return }
                        self.emptyPreviewLabel.isHidden = true
                        self.timelineView.updatePlaybackPlayhead(request.requestedTime)
                        self.timelinePlayheadMoved(to: request.requestedTime)
                    }
                }
            }
        }
    }
    private func previewTimeline(at timelineTime: Double, playWhenReady: Bool = false) {
        guard !timelineClips.isEmpty else { return }
        if timelinePreviewNeedsRebuild || timelinePreviewComposition == nil {
            guard let preview = buildTimelinePreviewComposition() else {
                player.pause()
                timelineSeekGeneration += 1
                clearTimelineItemObservers()
                player.replaceCurrentItem(with: nil)
                timelinePreviewItem = nil
                previewingTimeline = false
                emptyPreviewLabel.stringValue = "Timeline preview unavailable\nOne or more video tracks could not be read."
                emptyPreviewLabel.isHidden = false
                status("The timeline preview could not read one of the selected media files.")
                return
            }
            timelinePreviewComposition = preview.composition
            timelinePreviewVideoComposition = preview.videoComposition
            timelinePreviewAudioMix = preview.audioMix
            timelinePreviewDuration = preview.duration
            timelinePreviewSkippedNames = preview.skippedNames
            timelinePreviewItem = nil
            timelinePreviewNeedsRebuild = false
        }
        guard let composition = timelinePreviewComposition, timelinePreviewDuration > 0 else { return }

        let item: AVPlayerItem
        var createdFreshItem = false
        if let cached = timelinePreviewItem, player.currentItem === cached {
            item = cached
        } else {
            createdFreshItem = true
            player.pause()
            emptyPreviewLabel.stringValue = "Preparing timeline preview…"
            emptyPreviewLabel.isHidden = false
            let freshItem = AVPlayerItem(asset: composition)
            freshItem.videoComposition = timelinePreviewVideoComposition
            freshItem.audioMix = timelinePreviewAudioMix
            freshItem.forwardPlaybackEndTime = CMTime(seconds: timelinePreviewDuration, preferredTimescale: 600)
            freshItem.seekingWaitsForVideoCompositionRendering = true
            freshItem.preferredForwardBufferDuration = 0.25
            timelinePreviewItem = freshItem
            previewingTimeline = true
            player.replaceCurrentItem(with: freshItem)
            observeTimelineItem(freshItem)
            item = freshItem
        }

        // Seeking and playing in separate turns stops AVPlayer from beginning a
        // new item at zero while an asynchronous seek is still in flight.
        let requested = min(max(0, timelineTime), timelinePreviewDuration)
        let restartFromZero = playWhenReady && requested >= timelinePreviewDuration - (1.0 / 30.0)
        let seconds = restartFromZero ? 0 : requested
        requestTimelineSeek(
            on: item,
            requestedTime: seconds,
            playWhenReady: playWhenReady,
            showsPreparingOverlay: createdFreshItem || (!playWhenReady && isTimelineCut(seconds))
        )
    }
    private func buildTimelinePreviewComposition() -> (composition: AVComposition, videoComposition: AVMutableVideoComposition?, audioMix: AVMutableAudioMix?, duration: Double, skippedNames: [String])? {
        timelinePreviewVideoRanges = []
        let composition = AVMutableComposition()
        var videoSources: [(clip: TimelineClip, outputTrack: AVMutableCompositionTrack, sourceTrack: AVAssetTrack, timelineStart: Double, duration: Double)] = []
        var audioSources: [(clip: TimelineClip, outputTrack: AVMutableCompositionTrack, timelineStart: Double, duration: Double)] = []
        var skippedNames: [String] = []
        var failedVideoGroups = Set<UUID>()
        func recordSkip(_ clip: TimelineClip) {
            if !skippedNames.contains(clip.name) { skippedNames.append(clip.name) }
            if clip.kind == .video, let groupID = clip.groupID { failedVideoGroups.insert(groupID) }
        }
        let ordered = timelineClips.enumerated().sorted { lhs, rhs in
            if lhs.element.timelineStart == rhs.element.timelineStart { return lhs.offset < rhs.offset }
            return lhs.element.timelineStart < rhs.element.timelineStart
        }.map(\.element)
        for clip in ordered {
            let sourceAsset = AVURLAsset(url: clip.url)
            let mediaType: AVMediaType = clip.kind == .video ? .video : .audio
            guard let sourceTrack = sourceAsset.tracks(withMediaType: mediaType).first else {
                recordSkip(clip)
                continue
            }
            guard let resolved = NativeTimelineMediaRangeResolver.resolve(
                clip: clip,
                sourceTrack: sourceTrack,
                assetDuration: sourceAsset.duration.seconds
            ), let outputTrack = composition.addMutableTrack(
                withMediaType: mediaType,
                preferredTrackID: kCMPersistentTrackID_Invalid
            ) else {
                recordSkip(clip)
                continue
            }
            do {
                try outputTrack.insertTimeRange(
                    resolved.sourceRange,
                    of: sourceTrack,
                    at: CMTime(seconds: resolved.timelineStart, preferredTimescale: 600)
                )
                if clip.kind == .video {
                    videoSources.append((clip, outputTrack, sourceTrack, resolved.timelineStart, resolved.duration))
                } else {
                    audioSources.append((clip, outputTrack, resolved.timelineStart, resolved.duration))
                }
            } catch {
                composition.removeTrack(outputTrack)
                recordSkip(clip)
            }
        }

        // A linked audio edit must never make a failed video edit look valid.
        // If its matching picture track could not be inserted, remove that
        // audio track too and surface the media name instead of showing black.
        if !failedVideoGroups.isEmpty {
            audioSources.removeAll { source in
                guard let groupID = source.clip.groupID, failedVideoGroups.contains(groupID) else { return false }
                composition.removeTrack(source.outputTrack)
                return true
            }
        }

        let timelineContainsVideo = ordered.contains(where: { $0.kind == .video })
        guard !videoSources.isEmpty || (!timelineContainsVideo && !audioSources.isEmpty) else { return nil }
        let duration = (videoSources.map { $0.timelineStart + $0.duration }
            + audioSources.map { $0.timelineStart + $0.duration }).max() ?? 0
        guard duration > (1.0 / 600.0) else { return nil }
        timelinePreviewVideoRanges = videoSources.map { source in
            TimelinePreviewVideoRange(
                clipID: source.clip.id,
                logicalStart: source.clip.timelineStart,
                resolvedStart: source.timelineStart,
                end: source.timelineStart + source.duration,
                track: source.clip.track
            )
        }
        let audioMix: AVMutableAudioMix? = audioSources.isEmpty ? nil : {
            let mix = AVMutableAudioMix()
            mix.inputParameters = audioSources.map { source in
                let parameters = AVMutableAudioMixInputParameters(track: source.outputTrack)
                parameters.setVolume(Float(source.clip.volume), at: CMTime(seconds: source.timelineStart, preferredTimescale: 600))
                return parameters
            }
            return mix
        }()
        let videoComposition = videoSources.isEmpty ? nil : buildVideoComposition(for: videoSources, duration: duration)
        guard let playbackComposition = composition.copy() as? AVComposition else { return nil }
        return (playbackComposition, videoComposition, audioMix, duration, skippedNames)
    }
    private func buildVideoComposition(for sources: [(clip: TimelineClip, outputTrack: AVMutableCompositionTrack, sourceTrack: AVAssetTrack, timelineStart: Double, duration: Double)], duration: Double) -> AVMutableVideoComposition {
        let composition = AVMutableVideoComposition()
        composition.renderSize = NSSize(width: 1280, height: 720)
        composition.frameDuration = CMTime(value: 1, timescale: 30)
        composition.renderScale = 1
        composition.customVideoCompositorClass = NativeTimelineVideoCompositor.self

        // The custom compositor evaluates transforms, opacity, grading and
        // effects for every frame. Instructions therefore only need to change
        // when the active layer set changes, keeping playback responsive while
        // matching the native export engine exactly.
        let timelineTimescale: CMTimeScale = 600
        var timePointTicks = Set<Int64>([0, Int64((duration * Double(timelineTimescale)).rounded())])
        for source in sources {
            timePointTicks.insert(Int64((source.timelineStart * Double(timelineTimescale)).rounded()))
            timePointTicks.insert(Int64(((source.timelineStart + source.duration) * Double(timelineTimescale)).rounded()))
        }
        let finalTick = Int64((duration * Double(timelineTimescale)).rounded())
        let points = Array(Set(timePointTicks.map { max(0, min(finalTick, $0)) })).sorted()
        var instructions: [AVVideoCompositionInstructionProtocol] = []
        for index in 0..<(max(0, points.count - 1)) {
            let startTick = points[index]
            let endTick = points[index + 1]
            guard endTick > startTick else { continue }
            let startTime = CMTime(value: startTick, timescale: timelineTimescale)
            let endTime = CMTime(value: endTick, timescale: timelineTimescale)
            let range = CMTimeRange(start: startTime, duration: CMTimeSubtract(endTime, startTime))
            let start = startTime.seconds
            let end = endTime.seconds
            let active = sources.filter { source in
                source.timelineStart < end - (1.0 / 1200.0) && source.timelineStart + source.duration > start + (1.0 / 1200.0)
            }
            let layers = active.sorted {
                if $0.clip.track != $1.clip.track { return $0.clip.track > $1.clip.track }
                if $0.clip.timelineStart != $1.clip.timelineStart { return $0.clip.timelineStart > $1.clip.timelineStart }
                return $0.clip.id.uuidString > $1.clip.id.uuidString
            }.map { source in
                NativeTimelineLayerPlan(
                    clip: source.clip,
                    trackID: source.outputTrack.trackID,
                    naturalSize: source.sourceTrack.naturalSize,
                    preferredTransform: source.sourceTrack.preferredTransform
                )
            }
            instructions.append(NativeTimelineVideoInstruction(
                timeRange: range,
                layers: layers,
                renderSize: composition.renderSize,
                usesLivePreviewOverrides: true
            ))
        }
        composition.instructions = instructions
        return composition
    }
    private func renderTransform(for clip: TimelineClip, sourceTrack: AVAssetTrack, at timelineTime: Double) -> CGAffineTransform {
        // AVFoundation's preferred transform only fixes rotation.  Without this
        // fit-and-centre pass, large camera frames are clipped by our 1280×720
        // program canvas and look like an accidental zoom.
        let renderSize = CGSize(width: 1280, height: 720)
        let sourceBounds = CGRect(origin: .zero, size: sourceTrack.naturalSize)
        let orientedBounds = sourceBounds.applying(sourceTrack.preferredTransform)
        let orientedWidth = abs(orientedBounds.width)
        let orientedHeight = abs(orientedBounds.height)
        guard orientedWidth > 0, orientedHeight > 0 else { return sourceTrack.preferredTransform }
        let fitScale = min(renderSize.width / orientedWidth, renderSize.height / orientedHeight)
        let fit = CGAffineTransform(scaleX: fitScale, y: fitScale)
        let scaledBounds = orientedBounds.applying(fit)
        let centre = CGAffineTransform(
            translationX: (renderSize.width - scaledBounds.width) / 2 - scaledBounds.minX,
            y: (renderSize.height - scaledBounds.height) / 2 - scaledBounds.minY
        )
        let fittedSource = sourceTrack.preferredTransform.concatenating(fit).concatenating(centre)

        let scale = CGFloat(clip.value(for: .scale, at: timelineTime))
        let rotation = CGFloat(clip.value(for: .rotation, at: timelineTime) * .pi / 180)
        let x = CGFloat(clip.value(for: .positionX, at: timelineTime)) * 640
        let y = CGFloat(clip.value(for: .positionY, at: timelineTime)) * 360
        let adjustment = CGAffineTransform(translationX: 640 + x, y: 360 + y)
            .rotated(by: rotation)
            .scaledBy(x: scale, y: scale)
            .translatedBy(x: -640, y: -360)
        return fittedSource.concatenating(adjustment)
    }
    private func reloadTimeline(resetTrackStructure: Bool = false) {
        timelineView.applySnapshot(
            clips: timelineClips,
            selectedIDs: selectedClipIDs,
            sourceDurations: Dictionary(uniqueKeysWithValues: media.map { ($0.id, $0.duration) }),
            resetTrackStructure: resetTrackStructure
        )
    }
    private func updateSelectionLabel() {
        guard !selectedClipIDs.isEmpty else {
            selectionLabel.stringValue = "No timeline clip selected"
            return
        }
        if selectedClipIDs.count > 1 {
            selectionLabel.stringValue = "\(selectedClipIDs.count) clips selected"
        } else if let id = selectedClipIDs.first, let clip = timelineClips.first(where: { $0.id == id }) {
            selectionLabel.stringValue = clip.name
        } else {
            selectionLabel.stringValue = "No timeline clip selected"
        }
    }
    @objc private func applyTrim() {
        guard let id = selectedClipID, let index = timelineClips.firstIndex(where: { $0.id == id }) else { status("Select a timeline clip before trimming."); return }
        let primary = timelineClips[index]
        let sourceDuration = media.first(where: { $0.id == primary.assetID })?.duration ?? primary.outPoint
        let sourceIn = max(0, Double(inField.stringValue) ?? primary.inPoint)
        let enteredOut = Double(outField.stringValue) ?? primary.outPoint
        let sourceOut = enteredOut <= 0 ? sourceDuration : min(sourceDuration, enteredOut)
        guard sourceOut > sourceIn + (1.0 / 30.0) else { status("The out point must be after the in point."); return }
        let linkedIDs = Set(timelineClips.filter { $0.groupID != nil && $0.groupID == primary.groupID }.map(\.id))
        let affectedIDs = linkedIDs.isEmpty ? Set([id]) : linkedIDs
        let requestedVisibleDuration = sourceOut - sourceIn
        var visibleDuration = requestedVisibleDuration
        for clip in timelineClips where affectedIDs.contains(clip.id) {
            let nextStart = timelineClips.lazy.filter { candidate in
                !affectedIDs.contains(candidate.id)
                    && candidate.kind == clip.kind
                    && candidate.track == clip.track
                    && candidate.timelineStart >= clip.timelineStart - 0.000_001
            }.map(\.timelineStart).min()
            if let nextStart {
                let freeDuration = floor(max(0, nextStart - clip.timelineStart) * TimelineLanePlacement.frameRate)
                    / TimelineLanePlacement.frameRate
                visibleDuration = min(visibleDuration, freeDuration)
            }
        }
        guard visibleDuration >= 1 / TimelineLanePlacement.frameRate else {
            status("There is no free room to extend this clip on its current layer.")
            return
        }
        let effectiveOut = sourceIn + visibleDuration
        let wasClampedBesideNeighbour = visibleDuration < requestedVisibleDuration - 0.000_001
        var updated = timelineClips
        for position in updated.indices where affectedIDs.contains(updated[position].id) {
            updated[position].inPoint = sourceIn
            updated[position].outPoint = effectiveOut
            updated[position].animation.channels = updated[position].animation.channels.compactMap { channel in
                let visibleFrames = channel.keyframes.filter { $0.time <= visibleDuration + (1.0 / 60.0) }
                return visibleFrames.isEmpty ? nil : AnimationChannel(property: channel.property, keyframes: visibleFrames)
            }
        }
        replaceTimeline(
            updated,
            action: "Trim Clip",
            selection: affectedIDs,
            primary: id,
            playhead: updated[index].timelineStart
        )
        inField.stringValue = String(format: "%.2f", sourceIn); outField.stringValue = String(format: "%.2f", effectiveOut)
        if wasClampedBesideNeighbour {
            status("Trim stopped at the next clip so both remain side-by-side on this layer.")
        } else {
            status("Trim applied to \(affectedIDs.count) linked clip\(affectedIDs.count == 1 ? "" : "s").")
        }
    }
    @objc private func cutAtPlayhead() { _ = cutTimelineClips(selectedClipIDs, at: timelineView.currentPlayheadTime) }
    @objc private func togglePlayback() {
        if player.timeControlStatus == .playing { player.pause(); status("Playback paused.") }
        else {
            if previewingTimeline {
                let current = CMTimeGetSeconds(player.currentTime())
                if current.isFinite, current >= timelinePreviewDuration - (1.0 / 30.0) {
                    previewTimeline(at: 0, playWhenReady: true)
                } else {
                    player.play()
                    status("Playing the timeline sequence.")
                }
            } else if (currentPage == .color || currentPage == .effects), player.currentItem != nil {
                player.play()
                status("Playing the selected source clip.")
            } else if !timelineClips.isEmpty {
                previewTimeline(at: timelineView.currentPlayheadTime, playWhenReady: true)
            } else {
                player.play()
            }
        }
    }
    @objc private func stopPlayback() {
        player.pause()
        if previewingTimeline, let item = timelinePreviewItem, player.currentItem === item {
            requestTimelineSeek(on: item, requestedTime: 0, playWhenReady: false, showsPreparingOverlay: isTimelineCut(0))
        } else {
            timelineSeekGeneration += 1
            pendingTimelineSeek = nil
            player.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero)
        }
        status("Playback stopped.")
    }
    @objc private func stepBackward() { stepPlayer(by: -1.0 / 30.0) }
    @objc private func stepForward() { stepPlayer(by: 1.0 / 30.0) }
    private func stepPlayer(by seconds: Double) {
        let playerSeconds = CMTimeGetSeconds(player.currentTime())
        let current = previewingTimeline ? timelineView.currentPlayheadTime : playerSeconds
        let rawDestination = max(0, current.isFinite ? current + seconds : 0)
        let destination = previewingTimeline ? min(rawDestination, timelinePreviewDuration) : rawDestination
        player.pause()
        if previewingTimeline, let item = timelinePreviewItem, player.currentItem === item {
            requestTimelineSeek(
                on: item,
                requestedTime: destination,
                playWhenReady: false,
                showsPreparingOverlay: isTimelineCut(destination) || destination >= timelinePreviewDuration - (1.0 / 600.0)
            )
        } else {
            timelineSeekGeneration += 1
            pendingTimelineSeek = nil
            player.seek(to: CMTime(seconds: destination, preferredTimescale: 600))
        }
        status("Stepped \(seconds < 0 ? "back" : "forward") one frame.")
    }
    @objc private func removeClip() { deleteSelectedTimelineClips() }
    func deleteSelectedTimelineClips() {
        // Selection already contains linked video/audio partners in Linked mode.
        // Single mode and Option-click intentionally put only the clicked clip
        // in this set, so deleting exactly these IDs mirrors the white outlines.
        let validSelection = selectedClipIDs.intersection(Set(timelineClips.map(\.id)))
        guard !validSelection.isEmpty else {
            status("Select one or more timeline clips before deleting.")
            return
        }
        let removed = timelineClips.filter { validSelection.contains($0.id) }
        let removedGroupIDs = Set(removed.compactMap(\.groupID))
        var remaining = timelineClips.filter { !validSelection.contains($0.id) }
        // A single/Option delete can remove only one half of a linked pair.
        // Detaching the survivor prevents later clicks or moves from behaving
        // as though a missing partner still exists.
        for index in remaining.indices where remaining[index].groupID.map({ removedGroupIDs.contains($0) }) ?? false {
            remaining[index].groupID = nil
        }
        let remainingEnd = remaining.map { $0.timelineStart + clipDuration($0) }.max() ?? 0
        let nextPlayhead = remaining.isEmpty ? 0 : min(timelineView.currentPlayheadTime, remainingEnd)
        replaceTimeline(remaining, action: "Delete Timeline Clips", selection: [], primary: nil, playhead: nextPlayhead)
        rebuildInspector()
        let linkedPairs = Set(removed.compactMap(\.groupID)).count
        let linkedDetail = linkedPairs > 0 && removed.count > 1 ? " including linked video and sound" : ""
        status("Deleted \(removed.count) selected timeline clip\(removed.count == 1 ? "" : "s")\(linkedDetail). Source media remains in the Media Pool; use Undo to restore.")
    }
    private func primarySelectedVideo(in clips: [TimelineClip]? = nil) -> TimelineClip? {
        let source = clips ?? timelineClips
        if let id = selectedClipID, let clip = source.first(where: { $0.id == id && $0.kind == .video }) { return clip }
        return source.first { selectedClipIDs.contains($0.id) && $0.kind == .video }
    }
    private func colourSelectionDescription(for primary: TimelineClip?) -> String {
        guard let primary else { return "No timeline video selected" }
        let selectedVideos = timelineClips.filter { selectedClipIDs.contains($0.id) && $0.kind == .video }
        var text = selectedVideos.count > 1
            ? "\(selectedVideos.count) video clips • values from \(primary.name)"
            : primary.name
        let animatedCount = primary.animation.channels.filter { channel in
            guard !channel.keyframes.isEmpty else { return false }
            switch channel.property {
            case .brightness, .contrast, .saturation, .gamma, .temperature, .tint, .exposure, .highlights, .shadows, .vibrance, .hue:
                return true
            default:
                return false
            }
        }.count
        if animatedCount > 0 { text += " • \(animatedCount) animated in Effects" }
        return text
    }
    @objc private func openShareStudio() {
        let server: LocalShareServer
        if let existing = shareServer {
            server = existing
        } else {
            server = LocalShareServer(
                collaborationSnapshot: { [weak self] in
                    guard let self else { return nil }
                    return self.shareOnMain { self.collaborationHost.snapshot() }
                },
                collaborationCommand: { [weak self] command, device, name in
                    guard let self else { return nil }
                    return self.shareOnMain { self.collaborationHost.process(command, deviceID: device, deviceName: name) }
                },
                resetCollaboration: { [weak self] in DispatchQueue.main.async { self?.collaborationHost.reset() } },
                previewProvider: { [weak self] kind, id, time, completion in
                    guard let self else { completion(nil); return }
                    let source: SharePreviewRenderer.Source? = self.shareOnMain {
                        if kind == "clip", let clip = self.timelineClips.first(where: { $0.id == id && $0.kind == .video }) { return .clip(clip) }
                        if kind == "scene" {
                            self.syncOpenSceneIntoProject()
                            if let scene = self.storedScenes.first(where: { $0.id == id }) { return .scene(scene.document) }
                        }
                        return nil
                    }
                    guard let source else { completion(nil); return }
                    self.sharePreviewRenderer.render(source, time: time, completion: completion)
                }
            ) { [weak self] in
                guard let self else { return nil }
                if Thread.isMainThread { return self.currentShareSnapshot() }
                return DispatchQueue.main.sync { self.currentShareSnapshot() }
            }
            let controller = SharePanelViewController(server: server)
            controller.onStatus = { [weak self] message in self?.status(message) }
            let window = studioWindow(title: "Share to a Device", size: NSSize(width: 700, height: 690), controller: controller)
            window.minSize = NSSize(width: 580, height: 610)
            shareServer = server
            sharePanelController = controller
            shareWindow = window
        }
        shareWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        sharePanelController?.beginNewPairing()
        status("Starting local Share. Open the address on your iPad, then enter the temporary code.")
    }

    private func shareOnMain<T>(_ body: () -> T) -> T {
        Thread.isMainThread ? body() : DispatchQueue.main.sync(execute: body)
    }

    private func sharedColourValues(_ clip: TimelineClip) -> ShareColourValues {
        .init(exposure: clip.colorExtras.exposure, contrast: clip.contrast, saturation: clip.saturation,
              temperature: clip.temperature, tint: clip.colorExtras.tint, vibrance: clip.colorExtras.vibrance)
    }

    private func canShareColour(_ clip: TimelineClip) -> Bool {
        let remoteProperties: Set<AnimatableProperty> = [.exposure, .contrast, .saturation, .temperature, .tint, .vibrance]
        return activeExportJob == nil && liveColourPreviewValues[clip.id] == nil
            && !clip.animation.channels.contains { remoteProperties.contains($0.property) && !$0.keyframes.isEmpty }
            && sharedColourValues(clip).isValid
    }

    private func collaborationProject() -> ShareCollaborationProject {
        precondition(Thread.isMainThread)
        syncOpenSceneIntoProject()
        let clips = timelineClips.filter { $0.kind == .video }.map { clip in
            ShareColourClip(id: clip.id, name: clip.name, mediaID: clip.assetID, values: sharedColourValues(clip),
                            duration: clipDuration(clip), editable: canShareColour(clip))
        }
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        let scenes = storedScenes.map { stored -> ShareSceneState in
            let editor = sceneEditorWindow?.sceneEditor
            let isOpenScene = editor?.document.projectSceneID == stored.id
            let available = activeExportJob == nil && (!isOpenScene || editor?.acceptsCollaborationEdits == true)
            let objects = stored.document.objects.map { object in
                ShareSceneObject(id: object.id, name: object.name, kind: object.kind.rawValue,
                    transform: .init(position: .init(x: object.position.x, y: object.position.y, z: object.position.z),
                                     rotation: .init(x: object.rotation.x, y: object.rotation.y, z: object.rotation.z),
                                     scale: .init(x: object.scale.x, y: object.scale.y, z: object.scale.z)),
                    editable: available && object.transformKeyframes.isEmpty,
                    changeToken: (try? encoder.encode(object)).map { SharePairingAuthority.tokenHash($0.base64EncodedString()) })
            }
            return ShareSceneState(id: stored.id, name: stored.document.title, objects: objects,
                                   duration: stored.document.duration, editable: available)
        }
        return ShareCollaborationProject(projectID: shareProjectID, title: projectTitle.stringValue, clips: clips, scenes: scenes)
    }

    private func applySharedColour(_ id: UUID, values: ShareColourValues) -> Bool {
        guard values.isValid, let index = timelineClips.firstIndex(where: { $0.id == id && $0.kind == .video }), canShareColour(timelineClips[index]) else { return false }
        var next = timelineClips
        next[index].colorExtras.exposure = values.exposure; next[index].contrast = values.contrast
        next[index].saturation = values.saturation; next[index].temperature = values.temperature
        next[index].colorExtras.tint = values.tint; next[index].colorExtras.vibrance = values.vibrance
        replaceTimeline(next, action: "Collaborator Colour", preservingColourDrafts: true, preservingEffectsDrafts: true)
        if let clip = primarySelectedVideo(), liveColourPreviewValues[clip.id] == nil { loadEditingControls(from: clip) }
        refreshColourScope()
        status("A collaborator updated \(next[index].name)’s grade. Save your work to keep it.")
        return true
    }

    private func applySharedTransform(_ sceneID: UUID, objectID: UUID, values: ShareObjectTransform) -> Bool {
        guard values.isValid else { return false }
        let transform = SceneTransform(position: .init(x: values.position.x, y: values.position.y, z: values.position.z),
            rotation: .init(x: values.rotation.x, y: values.rotation.y, z: values.rotation.z),
            scale: .init(x: values.scale.x, y: values.scale.y, z: values.scale.z))
        return mutateSharedScene(sceneID, action: "Collaborator Transform", activeEdit: { $0.applyCollaborationTransform(objectID: objectID, transform: transform) }) { document in
            guard let index = document.objects.firstIndex(where: { $0.id == objectID }), document.objects[index].transformKeyframes.isEmpty else { return false }
            document.objects[index].position = transform.position; document.objects[index].rotation = transform.rotation; document.objects[index].scale = transform.scale
            return true
        }
    }

    private func addSharedObject(_ sceneID: UUID, objectID: UUID, kind: String) -> Bool {
        guard ShareCollaborationHost.primitiveKinds.contains(kind), let kind = SceneObjectKind(rawValue: kind) else { return false }
        let object = SceneObjectRecord(id: objectID, name: "\(kind.rawValue.capitalized) · Collaborator", kind: kind, position: .init(y: 0.5))
        return mutateSharedScene(sceneID, action: "Collaborator Add Object", activeEdit: { $0.addCollaborationObject(object) }) { document in
            guard document.objects.count < ShareCollaborationHost.maximumSceneObjects, !document.objects.contains(where: { $0.id == objectID }) else { return false }
            document.objects.append(object); return true
        }
    }

    private func deleteSharedObject(_ sceneID: UUID, objectID: UUID) -> Bool {
        mutateSharedScene(sceneID, action: "Collaborator Delete Object", activeEdit: { $0.deleteCollaborationObject(objectID) }) { document in
            guard document.objects.contains(where: { $0.id == objectID }) else { return false }
            document.objects.removeAll { $0.id == objectID }; return true
        }
    }

    private func mutateSharedScene(_ sceneID: UUID, action: String, activeEdit: (SceneEditorViewController) -> Bool,
                                   storedEdit: (inout NetVistaSceneDocument) -> Bool) -> Bool {
        guard activeExportJob == nil else { return false }
        syncOpenSceneIntoProject()
        guard let index = storedScenes.firstIndex(where: { $0.id == sceneID }) else { return false }
        if let editor = sceneEditorWindow?.sceneEditor, editor.document.projectSceneID == sceneID {
            guard activeEdit(editor) else { return false }
            storedScenes[index].document = editor.snapshotDocument()
        } else {
            var next = storedScenes[index].document
            guard storedEdit(&next) else { return false }
            restoreSharedScene(sceneID, document: next, action: action)
        }
        refresh3DProjectUI(); status("\(action). Save your work on this Mac to keep scene changes.")
        return true
    }

    private func restoreSharedScene(_ sceneID: UUID, document: NetVistaSceneDocument, action: String) {
        syncOpenSceneIntoProject()
        guard let index = storedScenes.firstIndex(where: { $0.id == sceneID }) else { return }
        let old = storedScenes[index].document
        storedScenes[index].document = document
        if let editor = sceneEditorWindow?.sceneEditor, editor.document.projectSceneID == sceneID { editor.replaceDocument(document, sourceURL: sceneMarkerURL(sceneID)) }
        projectUndoManager.registerUndo(withTarget: self) { $0.restoreSharedScene(sceneID, document: old, action: action) }
        projectUndoManager.setActionName(action)
        refresh3DProjectUI()
    }
    @objc private func openColorStudio() {
        let clip = primarySelectedVideo()
        let wasOpen = colorStudioWindow.map { $0.isVisible || $0.isMiniaturized } ?? false
        if colorStudioController == nil {
            let controller = AdvancedColorStudioViewController()
            controller.onPreview = { [weak self] values in self?.receiveColorStudioPreview(values) }
            controller.onApply = { [weak self] values in self?.receiveColorStudioApply(values) }
            controller.onCancelPreview = { [weak self] in self?.cancelColorPreview() }
            controller.onRequestSavedValues = { [weak self] in self?.primarySelectedVideo().map(ColorControlValues.init) }
            controller.onExportLUT = { [weak self] nodes, dimension in self?.exportAdvancedLUT(nodes: nodes, dimension: dimension) }
            controller.onRequestScopeImage = { [weak self] in
                guard let self, self.colorStudioWindow?.isVisible == true else { return nil }
                return self.currentScopeImage()
            }
            let window = videoToolWindow(title: "NetVista Studio — Colour", size: NSSize(width: 1_120, height: 860), controller: controller)
            colorStudioController = controller; colorStudioWindow = window
        }
        // Focusing an already-open tool must not reset its draft, selected
        // grade node, bypass state or scroll position.
        if !wasOpen {
            let values = clip.map { liveColourPreviewValues[$0.id] ?? ColorControlValues($0) } ?? ColorControlValues()
            colorStudioController?.load(values, selectionName: colourSelectionDescription(for: clip), isEnabled: clip != nil)
        }
        presentVideoToolWindow(colorStudioWindow)
        refreshColourScope()
    }

    private func exportAdvancedLUT(nodes: [GradeNode], dimension: Int) {
        let panel = NSSavePanel()
        panel.title = "Export Grade LUT"
        panel.nameFieldStringValue = "NetVista Grade \(dimension).cube"
        panel.allowedContentTypes = [UTType(filenameExtension: "cube")].compactMap { $0 }
        panel.directoryURL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try AdvancedGradeRuntime.exportCube(to: url, dimension: dimension, nodes: nodes)
            status("Exported \(url.lastPathComponent) — reusable \(dimension)³ grade LUT.")
        } catch {
            status("Could not export LUT: \(error.localizedDescription)")
        }
    }

    private func currentScopeImage() -> CIImage? {
        guard let selected = primarySelectedVideo() else {
            colourScopeLoader.invalidate(); colourScopeClip = nil; colourScopeTime = -1; colourScopeImage = nil
            colorStudioController?.updateScopeImage(nil)
            return nil
        }
        let clip = TimelineLiveEffectStore.shared.resolved(selected)
        // Four sampled updates per second is enough for preview scopes and
        // avoids decoding media on every 30 fps playhead tick.
        let time = floor(timelineView.currentPlayheadTime * 4) / 4
        guard colourScopeClip != clip || colourScopeTime != time else { return colourScopeImage }
        if colourScopeClip?.id != clip.id { colourScopeImage = nil; colorStudioController?.updateScopeImage(nil) }
        colourScopeClip = clip; colourScopeTime = time
        let duration = clipDuration(clip)
        colourScopeLoader.request(makeImage: {
            let generator = AVAssetImageGenerator(asset: AVAsset(url: clip.url))
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 640, height: 360)
            let local = min(max(0, time - clip.timelineStart), max(0, duration - 1 / 30.0)) + clip.inPoint
            guard let cgImage = try? generator.copyCGImage(at: CMTime(seconds: local, preferredTimescale: 600), actualTime: nil) else { return nil }
            return NativeTimelineVisualPipeline.applyGrade(to: CIImage(cgImage: cgImage), clip: clip, timelineTime: time)
        }, completion: { [weak self] image in
            self?.colourScopeImage = image
            self?.colorStudioController?.updateScopeImage(image)
        })
        return colourScopeImage
    }
    private func refreshColourScope() {
        guard colorStudioWindow?.isVisible == true else {
            colourScopeLoader.invalidate(); colourScopeClip = nil; return
        }
        _ = currentScopeImage()
    }
    @objc private func openEffectsStudio() {
        let clip = primarySelectedVideo()
        let wasOpen = effectsStudioWindow.map { $0.isVisible || $0.isMiniaturized } ?? false
        if effectsStudioController == nil {
            let controller = EffectsStudioViewController()
            controller.onPreview = { [weak self] values in self?.receiveEffectsStudioPreview(values) }
            controller.canRemoveAIMatte = { [weak self] in self?.activeExportJob == nil }
            controller.onApplyTransform = { [weak self] values in self?.receiveEffectsStudioTransform(values) }
            controller.onApplyEffects = { [weak self] values in self?.receiveEffectsStudioEffects(values) }
            controller.onApplyAll = { [weak self] values, removedProperties in self?.receiveEffectsStudioApplyAll(values, removedProperties: removedProperties) }
            controller.onKeyframe = { [weak self] values, property, interpolation in self?.receiveEffectsStudioKeyframe(values, property: property, interpolation: interpolation) }
            controller.onRemoveKeyframe = { [weak self] values, property in self?.receiveEffectsStudioRemoveKeyframe(values, property: property) }
            controller.onClearKeyframes = { [weak self] values, property in self?.receiveEffectsStudioClearKeyframes(values, property: property) }
            controller.onMoveKeyframe = { [weak self] property, id, time in self?.moveEffectsKeyframe(property: property, id: id, to: time) }
            controller.onSeekLocalTime = { [weak self] time in self?.seekEffectsPlayhead(to: time) }
            controller.onOverlayOptions = { [weak self] thirds, safe, bounds in
                self?.programGuideOverlay.showsThirds = thirds
                self?.programGuideOverlay.showsSafeMargins = safe
                self?.programGuideOverlay.showsTransformBounds = bounds
            }
            controller.onMonitorZoomOut = { [weak self] in self?.zoomProgramMonitorOut() }
            controller.onMonitorZoomIn = { [weak self] in self?.zoomProgramMonitorIn() }
            controller.onMonitorFit = { [weak self] in self?.fitProgramMonitor() }
            controller.onCancelPreview = { [weak self] in self?.cancelEffectsPreview() }
            controller.onReset = { [weak self] in self?.resetSelectedGrades() }
            let window = videoToolWindow(title: "NetVista Studio — Effects", size: NSSize(width: 1240, height: 840), controller: controller)
            effectsStudioController = controller; effectsStudioWindow = window
        }
        if !wasOpen {
            let values = clip.map { liveEffectsPreviewValues[$0.id] ?? EffectControlValues($0) } ?? EffectControlValues()
            effectsStudioController?.load(values, selectionName: clip?.name ?? "No video clip selected", property: activeKeyframeProperty, interpolation: activeKeyframeInterpolation, keyframeText: keyframeSummary(), clip: clip, timelineTime: timelineView.currentPlayheadTime)
        }
        presentVideoToolWindow(effectsStudioWindow)
    }

    func showVideoEffectsWindow() { openEffectsStudio() }
    func showVideoColourWindow() { openColorStudio() }
    func showVideoSceneWindow() { open3DSceneEditor() }
    func showVideoToolWindowsTogether() {
        openEffectsStudio(); openColorStudio()
        arrangeVideoToolWindows()
    }
    func arrangeVideoToolWindows() {
        let windows = [effectsStudioWindow, colorStudioWindow].compactMap { $0 }.filter { $0.isVisible || $0.isMiniaturized }
        guard !windows.isEmpty,
              let visible = (view.window?.screen ?? windows.first?.screen ?? NSScreen.main)?.visibleFrame else { return }
        let minimums = windows.map { NSWindow.frameRect(forContentRect: NSRect(origin: .zero, size: $0.contentMinSize), styleMask: $0.styleMask).size }
        let frames = VideoToolWindowLayout.arrangedFrames(currentFrames: windows.map(\.frame), minimumSizes: minimums, visibleFrame: visible)
        for (window, frame) in zip(windows, frames) {
            if window.isMiniaturized { window.deminiaturize(nil) }
            window.setFrame(frame, display: true)
            window.orderFront(nil)
        }
        status("Effects and Colour stay open together. Drag their title bars to arrange your workspace.")
    }
    private func videoToolWindow(title: String, size: NSSize, controller: NSViewController) -> NSWindow {
        let panel = VideoToolPanel(contentSize: size, title: title, controller: controller)
        panel.delegate = self
        if let visible = (view.window?.screen ?? NSScreen.main)?.visibleFrame {
            let others = [effectsStudioWindow, colorStudioWindow].compactMap { $0 }.filter { $0.isVisible || $0.isMiniaturized }.map(\.frame)
            panel.setFrame(VideoToolWindowLayout.initialFrame(size: panel.frame.size, visibleFrame: visible, existingFrames: others), display: false)
        } else { panel.center() }
        return panel
    }
    private func presentVideoToolWindow(_ window: NSWindow?) {
        guard let window else { return }
        if window.isMiniaturized { window.deminiaturize(nil) }
        keepStudioWindowVisible(window)
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        // Explicit Close/Revert discards only this tool's pending preview.
        // Focus changes, minimizing and changing editor pages never do.
        if window === colorStudioWindow {
            cancelColorPreview()
            colourScopeLoader.invalidate(); colourScopeClip = nil; colourScopeImage = nil; colourScopeTime = -1
            colorStudioController?.updateScopeImage(nil)
        } else if window === effectsStudioWindow { cancelEffectsPreview() }
    }
    private func studioWindow(title: String, size: NSSize, controller: NSViewController) -> NSWindow {
        let visible = (view.window?.screen ?? NSScreen.main)?.visibleFrame
        let fitted = NSSize(
            width: min(size.width, max(760, (visible?.width ?? size.width) - 48)),
            height: min(size.height, max(560, (visible?.height ?? size.height) - 56))
        )
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: fitted), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.title = title; window.minSize = NSSize(width: 360, height: 480); window.isReleasedWhenClosed = false; window.contentViewController = controller
        if let visible { window.setFrame(VideoToolWindowLayout.initialFrame(size: window.frame.size, visibleFrame: visible, existingFrames: []), display: false) }
        keepStudioWindowVisible(window)
        DispatchQueue.main.async { [weak self, weak window] in if let window { self?.keepStudioWindowVisible(window) } }
        return window
    }
    private func keepStudioWindowVisible(_ window: NSWindow) {
        guard let visible = (window.screen ?? view.window?.screen ?? NSScreen.main)?.visibleFrame else { return }
        let frame = VideoToolWindowLayout.clamp(frame: window.frame, visibleFrame: visible)
        if frame != window.frame { window.setFrame(frame, display: true) }
    }
    private func receiveColorStudioPreview(_ values: ColorControlValues) { setColorControls(values); previewGrade() }
    private func receiveColorStudioApply(_ values: ColorControlValues) { setColorControls(values); applyColorGrade() }
    private func cancelColorPreview() {
        liveColourPreviewValues.removeAll()
        rebuildLivePreviewStore()
        if let clip = primarySelectedVideo() {
            let saved = ColorControlValues(clip)
            setColorControls(saved)
            colorStudioController?.load(saved, selectionName: colourSelectionDescription(for: clip), isEnabled: true)
        }
        if !timelineClips.isEmpty { player.pause(); previewTimeline(at: timelineView.currentPlayheadTime) }
        refreshColourScope()
        status("Live colour preview reverted to the saved grade.")
    }
    private func receiveEffectsStudioPreview(_ values: EffectControlValues) { setEffectControls(values); previewEffects() }
    private func receiveEffectsStudioTransform(_ values: EffectControlValues) { setEffectControls(values); applyTransform() }
    private func receiveEffectsStudioEffects(_ values: EffectControlValues) { setEffectControls(values); applyEffects() }
    private func receiveEffectsStudioApplyAll(_ values: EffectControlValues, removedProperties: [AnimatableProperty]) {
        setEffectControls(values)
        let preservedColourPreview = liveColourPreviewValues
        let removed = Set(removedProperties)
        let count = mutateSelectedVideoClips(action: "Effect Controls", preservingColourDrafts: true) { clip in
            self.applyTransformControls(to: &clip)
            self.applyEffectControls(to: &clip)
            if !removed.isEmpty { clip.animation.channels.removeAll { removed.contains($0.property) } }
        }
        guard count > 0 else { return }
        liveColourPreviewValues = preservedColourPreview.filter { id, _ in timelineClips.contains { $0.id == id } }
        liveEffectsPreviewValues.removeAll()
        rebuildLivePreviewStore()
        if let primary = primarySelectedVideo() { loadEditingControls(from: primary) }
        status("Applied Motion, Opacity and effects to \(count) selected clip\(count == 1 ? "" : "s")\(removed.isEmpty ? "." : ", including pending removals.")")
    }
    private func receiveEffectsStudioKeyframe(_ values: EffectControlValues, property: AnimatableProperty, interpolation: KeyframeInterpolation) {
        setEffectControls(values); activeKeyframeProperty = property; activeKeyframeInterpolation = interpolation
        let time = timelineView.currentPlayheadTime, value = controlValue(for: property)
        let colourPreview = liveColourPreviewValues
        let count = mutateSelectedVideoClips(action: "Add Effect Keyframe", preservingColourDrafts: true) { clip in
            // Keep pending non-keyframed settings (including AI, key colour
            // and effect order) in the same undo step as the new diamond.
            self.apply(values, to: &clip)
            clip.setBaseValue(value, for: property)
            clip.animation.setKeyframe(property: property, time: clip.localTime(at: time), value: value, interpolation: interpolation)
        }
        finishEffectsStudioKeyframeEdit(count: count, colourPreview: colourPreview)
        if count > 0 { status("Keyframe added for \(property.title) at \(formattedTime(time)).") }
    }
    private func receiveEffectsStudioRemoveKeyframe(_ values: EffectControlValues, property: AnimatableProperty) {
        setEffectControls(values); activeKeyframeProperty = property
        let time = timelineView.currentPlayheadTime, colourPreview = liveColourPreviewValues
        let count = mutateSelectedVideoClips(action: "Remove Effect Keyframe", preservingColourDrafts: true) { clip in
            self.apply(values, to: &clip)
            clip.animation.removeKeyframe(property: property, near: clip.localTime(at: time))
        }
        finishEffectsStudioKeyframeEdit(count: count, colourPreview: colourPreview)
        if count > 0 { status("Removed \(property.title) keyframe at the playhead.") }
    }
    private func receiveEffectsStudioClearKeyframes(_ values: EffectControlValues, property: AnimatableProperty) {
        setEffectControls(values); activeKeyframeProperty = property
        let colourPreview = liveColourPreviewValues
        let count = mutateSelectedVideoClips(action: "Clear Effect Keyframes", preservingColourDrafts: true) { clip in
            self.apply(values, to: &clip)
            clip.animation.channels.removeAll { $0.property == property }
        }
        finishEffectsStudioKeyframeEdit(count: count, colourPreview: colourPreview)
        if count > 0 { status("Cleared \(property.title) keyframes on \(count) selected clips.") }
    }
    private func finishEffectsStudioKeyframeEdit(count: Int, colourPreview: [UUID: ColorControlValues]) {
        guard count > 0 else { return }
        liveColourPreviewValues = colourPreview.filter { id, _ in timelineClips.contains { $0.id == id } }
        liveEffectsPreviewValues.removeAll()
        rebuildLivePreviewStore()
        rebuildInspector()
        if let clip = primarySelectedVideo() { loadEditingControls(from: clip) }
    }

#if NETVISTA_STUDIO_TESTING
    func checkShareCollaboration() {
        _ = view
        var clip = TimelineClip(assetID: UUID(), name: "Shared clip", url: URL(fileURLWithPath: "/private/tmp/share-fixture.mov"), outPoint: 3)
        clip.effects.blurRadius = 2; clip.colorExtras.hue = 24
        timelineClips = [clip]; selectedClipIDs = [clip.id]; selectedClipID = clip.id
        var document = NetVistaSceneDocument(); let sceneID = UUID(); document.projectSceneID = sceneID
        let object = SceneObjectRecord(name: "Shared cube", kind: .cube)
        document.objects = [object]; storedScenes = [StoredScene(id: sceneID, document: document)]
        let initial = collaborationHost.snapshot()
        let colour = collaborationHost.process(.init(kind: .join, projectID: initial.projectID, domain: .colour), deviceID: "ipad", deviceName: "iPad")
        let scene = collaborationHost.process(.init(kind: .join, projectID: initial.projectID, domain: .scene), deviceID: "laptop", deviceName: "Laptop")
        precondition(colour.status == .ok && scene.status == .ok && scene.snapshot.sessions.count == 2)
        var values = ShareColourValues(); values.exposure = 1.25
        var effectDraft = EffectControlValues(); effectDraft.transform.opacity = 0.4
        liveEffectsPreviewValues[clip.id] = effectDraft
        let graded = collaborationHost.process(.init(kind: .colour, projectID: initial.projectID, sessionID: colour.sessionID,
            targetID: clip.id, expectedRevision: initial.clips[0].revision, colour: values), deviceID: "ipad", deviceName: "iPad")
        precondition(graded.status == .ok && timelineClips[0].colorExtras.exposure == 1.25)
        precondition(timelineClips[0].effects.blurRadius == 2 && timelineClips[0].colorExtras.hue == 24 && liveEffectsPreviewValues[clip.id]?.transform.opacity == 0.4)
        var transform = ShareObjectTransform(); transform.position.x = 2
        let moved = collaborationHost.process(.init(kind: .transform, projectID: initial.projectID, sessionID: scene.sessionID,
            targetID: object.id, sceneID: sceneID, expectedRevision: initial.scenes[0].objects[0].revision, transform: transform), deviceID: "laptop", deviceName: "Laptop")
        precondition(moved.status == .ok && storedScenes[0].document.objects[0].position.x == 2 && timelineClips[0].colorExtras.exposure == 1.25)
        let save = currentProjectFile()
        precondition(save.timeline[0].colorExtras.exposure == 1.25 && save.scenes[0].document.objects[0].position.x == 2)
        liveColourPreviewValues[clip.id] = ColorControlValues()
        var blockedValues = values; blockedValues.exposure = 2
        let blocked = collaborationHost.process(.init(kind: .colour, projectID: initial.projectID, sessionID: colour.sessionID,
            targetID: clip.id, expectedRevision: graded.snapshot.clips[0].revision, colour: blockedValues), deviceID: "ipad", deviceName: "iPad")
        precondition(blocked.status == .busy && timelineClips[0].colorExtras.exposure == 1.25)
        clearAllLivePreviews()
        let addedID = UUID(); let current = collaborationHost.snapshot()
        let added = collaborationHost.process(.init(kind: .addObject, projectID: current.projectID, sessionID: scene.sessionID,
            targetID: addedID, sceneID: sceneID, expectedRevision: current.scenes[0].revision, objectKind: "sphere"), deviceID: "laptop", deviceName: "Laptop")
        precondition(added.status == .ok && storedScenes[0].document.objects.count == 2)
        // HTTP changes arrive in distinct main run-loop events. End the Add
        // event before testing Delete's native event-grouped Undo action.
        RunLoop.main.run(until: Date().addingTimeInterval(0.03))
        let deleted = collaborationHost.process(.init(kind: .deleteObject, projectID: current.projectID, sessionID: scene.sessionID,
            targetID: addedID, sceneID: sceneID, expectedRevision: added.snapshot.scenes[0].objects.first { $0.id == addedID }!.revision), deviceID: "laptop", deviceName: "Laptop")
        precondition(deleted.status == .ok && storedScenes[0].document.objects.count == 1)
        projectUndoManager.undo()
        precondition(storedScenes[0].document.objects.count == 2)
        let native = SceneEditorViewController(document: storedScenes[0].document)
        precondition(native.applyCollaborationTransform(objectID: object.id, transform: .init(position: .init(x: 3))))
        precondition(native.snapshotDocument().objects[0].position.x == 3)
        native.undoManager?.undo()
        precondition(native.snapshotDocument().objects[0].position.x == 2)
        let data = try! JSONEncoder().encode(collaborationHost.snapshot())
        precondition(!String(decoding: data, as: UTF8.self).contains("/private/tmp"), "Companion snapshots must not expose paths")
        player.pause(); player.replaceCurrentItem(with: nil)
        print("PASS: native collaboration grade/3D concurrency, persisted project, Effects draft preservation, Colour draft protection, primitive/delete/Undo, native scene Undo, path-free snapshots")
    }

    func checkConcurrentVideoToolWindows(mediaURL: URL) {
        _ = view
        let first = TimelineClip(assetID: UUID(), name: "Concurrent tools 1", url: mediaURL, outPoint: 10)
        let second = TimelineClip(assetID: UUID(), name: "Concurrent tools 2", url: mediaURL, outPoint: 10, timelineStart: 12)
        timelineClips = [first, second]; selectedClipIDs = [first.id]; selectedClipID = first.id
        timelineView.updatePlaybackPlayhead(2)
        loadEditingControls(from: first)
        openColorStudio(); openEffectsStudio()
        let colour = colorStudioWindow!, effects = effectsStudioWindow!
        defer { colour.close(); effects.close(); clearAllLivePreviews(); colourScopeLoader.invalidate(); player.pause(); player.replaceCurrentItem(with: nil) }
        func settle() { RunLoop.current.run(until: Date().addingTimeInterval(0.15)) }
        func allViews(_ root: NSView) -> [NSView] { [root] + root.subviews.flatMap(allViews) }
        func slider(_ id: String, in controller: NSViewController) -> NSSlider {
            allViews(controller.view).first { $0.identifier?.rawValue == id } as! NSSlider
        }
        func change(_ slider: NSSlider, to value: Double) {
            slider.doubleValue = value
            precondition(NSApp.sendAction(slider.action!, to: slider.target, from: slider))
        }
        func assertCombined(exposure: Double, opacity: Double) {
            let resolved = TimelineLiveEffectStore.shared.resolved(timelineClips[0])
            precondition(abs(resolved.colorExtras.exposure - exposure) < 0.001 && abs(resolved.transform.opacity - opacity) < 0.001, "Both studios must compose in the same renderer snapshot")
        }
        settle()
        precondition(colour !== effects && colour.isVisible && effects.isVisible)
        precondition(colour is VideoToolPanel && effects is VideoToolPanel)
        precondition(colour.tabbingMode == .disallowed && effects.tabbingMode == .disallowed)
        precondition(colour.attachedSheet == nil && effects.attachedSheet == nil && NSApp.modalWindow == nil)
        precondition(colour.frame.origin != effects.frame.origin, "Tools must not open on top of one another identically")
        let colourSlider = slider("colour-base-exposure", in: colorStudioController!)
        let opacitySlider = slider("effects-property-opacity", in: effectsStudioController!)
        let autoKey = allViews(effectsStudioController!.view).compactMap { $0 as? NSButton }.first { $0.title == "Auto Keyframe" }!
        autoKey.state = .off; NSApp.sendAction(autoKey.action!, to: autoKey.target, from: autoKey)
        change(colourSlider, to: 0.7); change(opacitySlider, to: 0.4)
        assertCombined(exposure: 0.7, opacity: 0.4)
        let visible = (effects.screen ?? NSScreen.main)!.visibleFrame
        let moved = VideoToolWindowLayout.clamp(frame: NSRect(x: visible.minX + 30, y: visible.minY + 45, width: 850, height: 680), visibleFrame: visible)
        effects.setFrame(moved, display: true)
        let expectedFrame = effects.frame
        openColorStudio(); openEffectsStudio(); settle()
        precondition(effects.frame == expectedFrame, "Focus must preserve the user's window placement")
        precondition(abs(colorStudioController!.currentValues.exposure - 0.7) < 0.001)
        precondition(abs(effectsStudioController!.currentValues.transform.opacity - 0.4) < 0.001)
        selectTimeline(index: 0); assertCombined(exposure: 0.7, opacity: 0.4)
        selectPage(.edit); settle()
        precondition(colour.isVisible && effects.isVisible, "Changing the main page must not close either tool")
        assertCombined(exposure: 0.7, opacity: 0.4)
        // AppKit can hide/disappear a view when its panel minimizes. That is
        // not an explicit Close/Revert operation.
        effects.miniaturize(nil); settle()
        precondition(effects.isMiniaturized)
        assertCombined(exposure: 0.7, opacity: 0.4)
        openEffectsStudio(); settle()
        precondition(!effects.isMiniaturized && effects.isVisible && colour.isVisible)
        assertCombined(exposure: 0.7, opacity: 0.4)
        print("PASS: two visible tools retain drafts across focus, move, page switch and minimizing")

        projectUndoManager.groupsByEvent = false
        projectUndoManager.beginUndoGrouping()
        receiveEffectsStudioApplyAll(effectsStudioController!.currentValues, removedProperties: [])
        projectUndoManager.endUndoGrouping(); settle()
        precondition(timelineClips[0].transform.opacity == 0.4 && timelineClips[0].colorExtras.exposure == 0)
        precondition(colorStudioController!.currentValues.exposure == 0.7 && liveColourPreviewValues[first.id]?.exposure == 0.7, "Applying Effects must preserve Colour's controls and preview")
        change(opacitySlider, to: 0.55)
        projectUndoManager.beginUndoGrouping()
        receiveColorStudioApply(colorStudioController!.currentValues)
        projectUndoManager.endUndoGrouping(); settle()
        precondition(timelineClips[0].colorExtras.exposure == 0.7 && timelineClips[0].transform.opacity == 0.4)
        precondition(abs(effectsStudioController!.currentValues.transform.opacity - 0.55) < 0.001 && liveEffectsPreviewValues[first.id] != nil, "Applying Colour must preserve Effects' controls and preview")
        assertCombined(exposure: 0.7, opacity: 0.55)

        change(colourSlider, to: 1.1)
        effects.close(); settle()
        precondition(!effects.isVisible && colour.isVisible && liveEffectsPreviewValues.isEmpty)
        precondition(liveColourPreviewValues[first.id]?.exposure == 1.1)
        assertCombined(exposure: 1.1, opacity: 0.4)
        openEffectsStudio(); settle()
        precondition(effectsStudioWindow === effects && colour.isVisible && effects.isVisible)
        change(opacitySlider, to: 0.6)
        colour.close(); settle()
        precondition(effects.isVisible && liveColourPreviewValues.isEmpty && liveEffectsPreviewValues[first.id] != nil)
        assertCombined(exposure: 0.7, opacity: 0.6)
        openColorStudio(); settle()
        precondition(colorStudioWindow === colour && colorStudioController!.currentValues.exposure == 0.7)
        print("PASS: independent Apply, Close and Reopen preserve the opposite workspace")
        showVideoToolWindowsTogether(); settle()
        precondition(colour.isVisible && effects.isVisible && colour.frame != effects.frame)
        cancelEffectsPreview()
        var keyed = timelineClips
        keyed[0].animation.setKeyframe(property: .scale, time: 1, value: 1.2, interpolation: .linear)
        projectUndoManager.beginUndoGrouping()
        replaceTimeline(keyed, action: "Fixture keyframe", selection: selectedClipIDs, primary: selectedClipID, preservingColourDrafts: true)
        projectUndoManager.endUndoGrouping()
        change(colourSlider, to: 1.3)
        let keyID = timelineClips[0].animation.channels.first { $0.property == .scale }!.keyframes[0].id
        projectUndoManager.beginUndoGrouping()
        moveEffectsKeyframe(property: .scale, id: keyID, to: 3)
        projectUndoManager.endUndoGrouping(); settle()
        precondition(liveColourPreviewValues[first.id]?.exposure == 1.3 && colorStudioController!.currentValues.exposure == 1.3, "Dragging an Effects diamond must retain the other open Colour draft")
        selectTimeline(index: 1); settle()
        precondition(liveColourPreviewValues.isEmpty && liveEffectsPreviewValues.isEmpty)
        precondition(colorStudioController!.currentValues.exposure == 0 && effectsStudioController!.currentValues.transform.opacity == 1)
        projectUndoManager.beginUndoGrouping(); removeClip(); projectUndoManager.endUndoGrouping(); settle()
        precondition(!colourSlider.isEnabled && !opacitySlider.isEnabled, "Deleting the selection disables both tool panels")
        undoEdit(); settle()
        precondition(colourSlider.isEnabled && opacitySlider.isEnabled && selectedClipID == second.id, "Undo refreshes both restored tool selections")
        autoKey.state = .on
        change(opacitySlider, to: 0.33)
        selectTimeline(index: 0)
        RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        precondition(timelineClips.allSatisfy { !$0.animation.channels.contains { $0.property == .opacity } }, "A delayed Auto Keyframe must not follow a new selection")
        change(opacitySlider, to: 0.72)
        effects.close()
        RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        precondition(timelineClips.allSatisfy { !$0.animation.channels.contains { $0.property == .opacity } }, "Closing a tool cancels its delayed Auto Keyframe")
        print("PASS: simultaneous native tools, focus/move/minimize/page changes, shared previews, independent apply/close/reopen and selection changes")
    }

    func checkEffectsAIMatteKeyframePersistence() {
        _ = view
        let first = TimelineClip(assetID: UUID(), name: "AI test 1", url: URL(fileURLWithPath: "/private/tmp/ai-check-1.mov"), outPoint: 10)
        let second = TimelineClip(assetID: UUID(), name: "AI test 2", url: URL(fileURLWithPath: "/private/tmp/ai-check-2.mov"), outPoint: 10, timelineStart: 12)
        timelineClips = [first, second]; selectedClipIDs = [first.id, second.id]; selectedClipID = first.id
        timelineView.updatePlaybackPlayhead(3)
        var values = EffectControlValues(first)
        values.effects.ultraKey.enabled = true; values.effects.ultraKey.aiAssistEnabled = true
        values.effects.ultraKey.aiAssistStrength = 0.42; values.effects.ultraKey.tolerance = 0.47
        var colour = ColorControlValues(first); colour.brightness = 0.11
        liveColourPreviewValues[first.id] = colour
        projectUndoManager.groupsByEvent = false; projectUndoManager.beginUndoGrouping()
        receiveEffectsStudioKeyframe(values, property: .ultraKeyTolerance, interpolation: .linear)
        projectUndoManager.endUndoGrouping()
        precondition(timelineClips.allSatisfy { $0.effects.ultraKey.aiAssistEnabled && $0.effects.ultraKey.aiAssistStrength == 0.42 })
        precondition(timelineClips.allSatisfy { $0.animation.channels.contains { $0.property == .ultraKeyTolerance && $0.keyframes.count == 1 } })
        precondition(liveColourPreviewValues[first.id]?.brightness == 0.11)
        projectUndoManager.undo(); precondition(timelineClips == [first, second], "One undo must restore settings and keyframes together")
        projectUndoManager.redo(); precondition(timelineClips.allSatisfy { $0.effects.ultraKey.aiAssistEnabled })
        values.effects.ultraKey.aiAssistStrength = 0.27
        projectUndoManager.beginUndoGrouping()
        receiveEffectsStudioRemoveKeyframe(values, property: .ultraKeyTolerance)
        projectUndoManager.endUndoGrouping()
        precondition(timelineClips.allSatisfy { $0.effects.ultraKey.aiAssistStrength == 0.27 })
        projectUndoManager.beginUndoGrouping()
        receiveEffectsStudioKeyframe(values, property: .ultraKeyTolerance, interpolation: .linear)
        receiveEffectsStudioClearKeyframes(values, property: .ultraKeyTolerance)
        projectUndoManager.endUndoGrouping()
        precondition(timelineClips.allSatisfy { $0.effects.ultraKey.aiAssistEnabled && !$0.animation.channels.contains { $0.property == .ultraKeyTolerance } })
        print("PASS: batched Effects keyframe add/remove/clear preserve pending AI settings and colour preview, with single-step undo/redo")
    }
#endif
    private func receiveEffectsStudioRemoveEffect(_ values: EffectControlValues, properties: [AnimatableProperty]) {
        setEffectControls(values)
        let removed = Set(properties)
        let count = mutateSelectedVideoClips(action: "Remove Effect", preservingColourDrafts: true) { clip in
            self.applyTransformControls(to: &clip)
            self.applyEffectControls(to: &clip)
            clip.animation.channels.removeAll { removed.contains($0.property) }
        }
        guard count > 0 else { return }
        if let primary = primarySelectedVideo() { loadEditingControls(from: primary) }
        status("Removed the effect and its keyframes from \(count) selected clip\(count == 1 ? "" : "s").")
    }
    private func cancelEffectsPreview() {
        liveEffectsPreviewValues.removeAll()
        rebuildLivePreviewStore()
        refreshColourScope()
        if !timelineClips.isEmpty { previewTimeline(at: timelineView.currentPlayheadTime) }
        if let clip = primarySelectedVideo() {
            let selectedVideos = timelineClips.filter { selectedClipIDs.contains($0.id) && $0.kind == .video }
            let name = selectedVideos.count > 1 ? "\(selectedVideos.count) video clips • values from \(clip.name)" : clip.name
            effectsStudioController?.load(EffectControlValues(clip), selectionName: name, property: activeKeyframeProperty, interpolation: activeKeyframeInterpolation, keyframeText: keyframeSummary(), clip: clip, timelineTime: timelineView.currentPlayheadTime)
        } else {
            effectsStudioController?.load(EffectControlValues(), selectionName: "No timeline video selected", property: activeKeyframeProperty, interpolation: activeKeyframeInterpolation, keyframeText: "Select a timeline video clip to edit effects.", clip: nil, timelineTime: 0)
        }
        status("Live effects preview reverted to the saved clip settings.")
    }
    private func seekEffectsPlayhead(to localTime: Double) {
        guard let clip = primarySelectedVideo() else { return }
        let duration = max(1.0 / 30.0, clipDuration(clip))
        let absolute = clip.timelineStart + min(duration, max(0, localTime))
        timelineView.updatePlaybackPlayhead(absolute)
        timelinePlayheadSelected(to: absolute)
    }
    private func moveEffectsKeyframe(property: AnimatableProperty, id: UUID, to localTime: Double) {
        guard let clipID = primarySelectedVideo()?.id,
              let clipIndex = timelineClips.firstIndex(where: { $0.id == clipID }),
              let channelIndex = timelineClips[clipIndex].animation.channels.firstIndex(where: { $0.property == property }),
              let frameIndex = timelineClips[clipIndex].animation.channels[channelIndex].keyframes.firstIndex(where: { $0.id == id }) else { return }
        var updated = timelineClips
        let duration = clipDuration(updated[clipIndex])
        let destination = min(duration, max(0, (localTime * 30).rounded() / 30))
        updated[clipIndex].animation.channels[channelIndex].keyframes[frameIndex].time = destination
        updated[clipIndex].animation.channels[channelIndex].keyframes.removeAll { frame in
            frame.id != id && abs(frame.time - destination) <= (1.0 / 60.0)
        }
        updated[clipIndex].animation.channels[channelIndex].keyframes.sort { $0.time < $1.time }
        activeKeyframeProperty = property
        replaceTimeline(
            updated,
            action: "Move Keyframe",
            selection: selectedClipIDs,
            primary: selectedClipID,
            playhead: timelineView.currentPlayheadTime,
            preservingColourDrafts: true
        )
        if let clip = primarySelectedVideo() { loadEditingControls(from: clip) }
    }
    private func setColorControls(_ values: ColorControlValues) {
        brightnessSlider.doubleValue = values.brightness; contrastSlider.doubleValue = values.contrast; saturationSlider.doubleValue = values.saturation; gammaSlider.doubleValue = values.gamma; temperatureSlider.doubleValue = values.temperature
        exposureSlider.doubleValue = values.exposure; tintSlider.doubleValue = values.tint; highlightsSlider.doubleValue = values.highlights; shadowsSlider.doubleValue = values.shadows; vibranceSlider.doubleValue = values.vibrance; hueSlider.doubleValue = values.hue
        liftColorControl = values.lift; midtoneColorControl = values.midtones; gainColorControl = values.gain
        cubeLUTColorControl = values.cubeLUT
        advancedGradeNodes = values.gradeNodes
    }
    private func setEffectControls(_ values: EffectControlValues) {
        advancedEffectControl = values.effects
        positionXSlider.doubleValue = values.transform.positionX; positionYSlider.doubleValue = values.transform.positionY; scaleSlider.doubleValue = values.transform.scale; rotationSlider.doubleValue = values.transform.rotation; opacitySlider.doubleValue = values.transform.opacity
        blurSlider.doubleValue = values.effects.blurRadius; sharpenSlider.doubleValue = values.effects.sharpenAmount; vignetteSlider.doubleValue = values.effects.vignetteIntensity; monochromeSlider.doubleValue = values.effects.monochromeAmount; sepiaSlider.doubleValue = values.effects.sepiaAmount
    }
    @discardableResult
    private func mutateSelectedVideoClips(action: String, preservingColourDrafts: Bool = false, preservingEffectsDrafts: Bool = false, _ change: (inout TimelineClip) -> Void) -> Int {
        guard !selectedClipIDs.isEmpty else { status("Select one or more video clips first."); return 0 }
        var updated = timelineClips
        var count = 0
        for index in updated.indices where selectedClipIDs.contains(updated[index].id) && updated[index].kind == .video {
            change(&updated[index])
            count += 1
        }
        guard count > 0 else { status("Select a video clip before using this control."); return 0 }
        replaceTimeline(
            updated,
            action: action,
            selection: selectedClipIDs,
            primary: selectedClipID,
            playhead: timelineView.currentPlayheadTime,
            preservingColourDrafts: preservingColourDrafts,
            preservingEffectsDrafts: preservingEffectsDrafts
        )
        return count
    }
    private func loadEditingControls(from clip: TimelineClip) {
        if let video = clip.kind == .video ? clip : primarySelectedVideo() {
            let colourValues = liveColourPreviewValues[video.id] ?? ColorControlValues(video)
            let effectValues = liveEffectsPreviewValues[video.id] ?? EffectControlValues(video)
            setColorControls(colourValues)
            setEffectControls(effectValues)
            let selectedVideos = timelineClips.filter { selectedClipIDs.contains($0.id) && $0.kind == .video }
            let effectsSelectionName = selectedVideos.count > 1 ? "\(selectedVideos.count) video clips • values from \(video.name)" : video.name
            if liveColourPreviewValues[video.id] == nil {
                colorStudioController?.load(colourValues, selectionName: colourSelectionDescription(for: video), isEnabled: true)
            }
            if liveEffectsPreviewValues[video.id] == nil {
                effectsStudioController?.load(effectValues, selectionName: effectsSelectionName, property: activeKeyframeProperty, interpolation: activeKeyframeInterpolation, keyframeText: keyframeSummary(), clip: video, timelineTime: timelineView.currentPlayheadTime)
            }
        } else {
            colorStudioController?.load(ColorControlValues(), selectionName: "No timeline video selected", isEnabled: false)
            effectsStudioController?.load(EffectControlValues(), selectionName: "No timeline video selected", property: activeKeyframeProperty, interpolation: activeKeyframeInterpolation, keyframeText: "Select a timeline video clip to edit effects.", clip: nil, timelineTime: 0)
        }
        if clip.kind == .audio { audioVolumeSlider.doubleValue = clip.volume }
    }
    private func currentColorControlValues() -> ColorControlValues {
        var values = ColorControlValues()
        values.brightness = brightnessSlider.doubleValue; values.contrast = contrastSlider.doubleValue; values.saturation = saturationSlider.doubleValue; values.gamma = gammaSlider.doubleValue; values.temperature = temperatureSlider.doubleValue
        values.exposure = exposureSlider.doubleValue; values.tint = tintSlider.doubleValue; values.highlights = highlightsSlider.doubleValue; values.shadows = shadowsSlider.doubleValue; values.vibrance = vibranceSlider.doubleValue; values.hue = hueSlider.doubleValue
        values.lift = liftColorControl; values.midtones = midtoneColorControl; values.gain = gainColorControl; values.cubeLUT = cubeLUTColorControl
        values.gradeNodes = advancedGradeNodes
        return values
    }
    private func currentEffectControlValues() -> EffectControlValues {
        var values = EffectControlValues()
        values.transform.positionX = positionXSlider.doubleValue; values.transform.positionY = positionYSlider.doubleValue; values.transform.scale = scaleSlider.doubleValue; values.transform.rotation = rotationSlider.doubleValue; values.transform.opacity = opacitySlider.doubleValue
        var effects = advancedEffectControl
        effects.blurRadius = blurSlider.doubleValue; effects.sharpenAmount = sharpenSlider.doubleValue; effects.vignetteIntensity = vignetteSlider.doubleValue; effects.monochromeAmount = monochromeSlider.doubleValue; effects.sepiaAmount = sepiaSlider.doubleValue
        values.effects = effects
        return values
    }
    private func apply(_ values: ColorControlValues, to clip: inout TimelineClip) {
        clip.brightness = values.brightness; clip.contrast = values.contrast; clip.saturation = values.saturation; clip.gamma = values.gamma; clip.temperature = values.temperature
        clip.colorExtras.exposure = values.exposure; clip.colorExtras.tint = values.tint; clip.colorExtras.highlights = values.highlights; clip.colorExtras.shadows = values.shadows; clip.colorExtras.vibrance = values.vibrance; clip.colorExtras.hue = values.hue
        clip.colorExtras.lift = values.lift; clip.colorExtras.midtones = values.midtones; clip.colorExtras.gain = values.gain; clip.colorExtras.cubeLUT = values.cubeLUT; clip.colorExtras.gradeNodes = values.gradeNodes
    }
    private func apply(_ values: EffectControlValues, to clip: inout TimelineClip) {
        clip.transform = values.transform
        clip.effects = values.effects
    }
    private func clearAllLivePreviews() {
        liveColourPreviewValues.removeAll()
        liveEffectsPreviewValues.removeAll()
        TimelineLiveEffectStore.shared.clear()
    }
    private func rebuildLivePreviewStore() {
        let overrides = timelineClips.compactMap { saved -> TimelineClip? in
            var preview = saved
            var changed = false
            if let colour = liveColourPreviewValues[saved.id] { apply(colour, to: &preview); changed = true }
            if let effects = liveEffectsPreviewValues[saved.id] { apply(effects, to: &preview); changed = true }
            return changed ? preview : nil
        }
        if overrides.isEmpty { TimelineLiveEffectStore.shared.clear() }
        else { TimelineLiveEffectStore.shared.replace(with: overrides) }
    }
    private func applyColorControls(to clip: inout TimelineClip) {
        clip.brightness = brightnessSlider.doubleValue; clip.contrast = contrastSlider.doubleValue; clip.saturation = saturationSlider.doubleValue; clip.gamma = gammaSlider.doubleValue; clip.temperature = temperatureSlider.doubleValue
        clip.colorExtras.exposure = exposureSlider.doubleValue; clip.colorExtras.tint = tintSlider.doubleValue; clip.colorExtras.highlights = highlightsSlider.doubleValue; clip.colorExtras.shadows = shadowsSlider.doubleValue; clip.colorExtras.vibrance = vibranceSlider.doubleValue; clip.colorExtras.hue = hueSlider.doubleValue
        clip.colorExtras.lift = liftColorControl; clip.colorExtras.midtones = midtoneColorControl; clip.colorExtras.gain = gainColorControl
        clip.colorExtras.cubeLUT = cubeLUTColorControl
        clip.colorExtras.gradeNodes = advancedGradeNodes
    }
    private func applyEffectControls(to clip: inout TimelineClip) {
        advancedEffectControl.blurRadius = blurSlider.doubleValue
        advancedEffectControl.sharpenAmount = sharpenSlider.doubleValue
        advancedEffectControl.vignetteIntensity = vignetteSlider.doubleValue
        advancedEffectControl.monochromeAmount = monochromeSlider.doubleValue
        advancedEffectControl.sepiaAmount = sepiaSlider.doubleValue
        clip.effects = advancedEffectControl
    }
    private func applyTransformControls(to clip: inout TimelineClip) {
        clip.transform.positionX = positionXSlider.doubleValue; clip.transform.positionY = positionYSlider.doubleValue; clip.transform.scale = scaleSlider.doubleValue; clip.transform.rotation = rotationSlider.doubleValue; clip.transform.opacity = opacitySlider.doubleValue
    }
    private func controlValue(for property: AnimatableProperty) -> Double {
        switch property {
        case .positionX: return positionXSlider.doubleValue
        case .positionY: return positionYSlider.doubleValue
        case .scale: return scaleSlider.doubleValue
        case .rotation: return rotationSlider.doubleValue
        case .opacity: return opacitySlider.doubleValue
        case .brightness: return brightnessSlider.doubleValue
        case .contrast: return contrastSlider.doubleValue
        case .saturation: return saturationSlider.doubleValue
        case .gamma: return gammaSlider.doubleValue
        case .temperature: return temperatureSlider.doubleValue
        case .tint: return tintSlider.doubleValue
        case .exposure: return exposureSlider.doubleValue
        case .highlights: return highlightsSlider.doubleValue
        case .shadows: return shadowsSlider.doubleValue
        case .vibrance: return vibranceSlider.doubleValue
        case .hue: return hueSlider.doubleValue
        case .blurRadius: return blurSlider.doubleValue
        case .sharpenAmount: return sharpenSlider.doubleValue
        case .vignetteIntensity: return vignetteSlider.doubleValue
        case .monochromeAmount: return monochromeSlider.doubleValue
        case .sepiaAmount: return sepiaSlider.doubleValue
        case .cropLeft: return advancedEffectControl.crop.left
        case .cropRight: return advancedEffectControl.crop.right
        case .cropTop: return advancedEffectControl.crop.top
        case .cropBottom: return advancedEffectControl.crop.bottom
        case .ultraKeyTolerance: return advancedEffectControl.ultraKey.tolerance
        case .ultraKeySoftness: return advancedEffectControl.ultraKey.soften
        case .ultraKeyChoke: return advancedEffectControl.ultraKey.choke
        case .ultraKeySpill: return advancedEffectControl.ultraKey.spill
        case .volume: return audioVolumeSlider.doubleValue
        }
    }
    @objc private func applyColorGrade() {
        let preservedEffectsPreview = liveEffectsPreviewValues
        let count = mutateSelectedVideoClips(action: "Color Grade", preservingEffectsDrafts: true) { self.applyColorControls(to: &$0) }
        guard count > 0 else { return }
        liveColourPreviewValues.removeAll()
        liveEffectsPreviewValues = preservedEffectsPreview.filter { id, _ in timelineClips.contains { $0.id == id } }
        rebuildLivePreviewStore()
        if let clip = primarySelectedVideo() { loadEditingControls(from: clip) }
        refreshColourScope()
        status("Applied color grade to \(count) video clip\(count == 1 ? "" : "s").")
    }
    @objc private func previewGrade() {
        let targets = timelineClips.filter { selectedClipIDs.contains($0.id) && $0.kind == .video }
        guard !targets.isEmpty else { status("Select a timeline video clip to preview a grade."); return }
        let values = currentColorControlValues()
        targets.forEach { liveColourPreviewValues[$0.id] = values }
        rebuildLivePreviewStore()
        player.pause()
        previewTimeline(at: timelineView.currentPlayheadTime)
        refreshColourScope()
        status("Live colour preview — Apply Grade to save these controls.")
    }
    @objc private func resetColorGrade() {
        brightnessSlider.doubleValue = 0; contrastSlider.doubleValue = 1; saturationSlider.doubleValue = 1; gammaSlider.doubleValue = 1; temperatureSlider.doubleValue = 6500
        exposureSlider.doubleValue = 0; tintSlider.doubleValue = 0; highlightsSlider.doubleValue = 0; shadowsSlider.doubleValue = 0; vibranceSlider.doubleValue = 0; hueSlider.doubleValue = 0
        liftColorControl = .init(); midtoneColorControl = .init(); gainColorControl = .init()
        cubeLUTColorControl = nil
        advancedGradeNodes = []
        let selectionName = primarySelectedVideo()?.name ?? "No timeline video selected"
        colorStudioController?.load(ColorControlValues(), selectionName: selectionName, isEnabled: primarySelectedVideo() != nil)
        applyColorGrade()
    }
    @objc private func previewEffects() {
        let targets = timelineClips.filter { selectedClipIDs.contains($0.id) && $0.kind == .video }
        guard !targets.isEmpty else { status("Select a video or rendered 3D clip to preview effects."); return }
        let values = currentEffectControlValues()
        targets.forEach { liveEffectsPreviewValues[$0.id] = values }
        rebuildLivePreviewStore()
        player.pause()
        previewTimeline(at: timelineView.currentPlayheadTime)
        refreshColourScope()
        status("Live effects preview — Apply to save these controls.")
    }
    @objc private func applyTransform() {
        let count = mutateSelectedVideoClips(action: "Transform", preservingColourDrafts: true) { self.applyTransformControls(to: &$0) }
        guard count > 0 else { return }
        status("Applied transform to \(count) video clip\(count == 1 ? "" : "s").")
    }
    @objc private func applyEffects() {
        let count = mutateSelectedVideoClips(action: "Effects", preservingColourDrafts: true) { self.applyEffectControls(to: &$0) }
        guard count > 0 else { return }
        status("Applied effects to \(count) video clip\(count == 1 ? "" : "s").")
    }
    @objc private func applyBlackAndWhite() { monochromeSlider.doubleValue = 1; saturationSlider.doubleValue = 0; applyEffects(); applyColorGrade() }
    @objc private func applyVividEffect() { contrastSlider.doubleValue = 1.18; saturationSlider.doubleValue = 1.25; vibranceSlider.doubleValue = 0.35; applyColorGrade() }
    @objc private func applyWarmLook() { temperatureSlider.doubleValue = 7800; tintSlider.doubleValue = 12; exposureSlider.doubleValue = 0.08; saturationSlider.doubleValue = 1.08; applyColorGrade() }
    @objc private func applyCoolLook() { temperatureSlider.doubleValue = 4600; tintSlider.doubleValue = -8; exposureSlider.doubleValue = -0.03; saturationSlider.doubleValue = 0.96; applyColorGrade() }
    @objc private func applyCinemaLook() { contrastSlider.doubleValue = 1.18; saturationSlider.doubleValue = 0.88; shadowsSlider.doubleValue = 0.18; highlightsSlider.doubleValue = 0.16; vibranceSlider.doubleValue = 0.14; applyColorGrade() }
    @objc private func applySoftGlow() { blurSlider.doubleValue = 0.8; vignetteSlider.doubleValue = 0.25; applyEffects() }
    @objc private func applyVintageLook() { sepiaSlider.doubleValue = 0.55; vignetteSlider.doubleValue = 0.48; saturationSlider.doubleValue = 0.82; contrastSlider.doubleValue = 0.92; applyEffects(); applyColorGrade() }
    @objc private func resetSelectedGrades() {
        let effectProperties: Set<AnimatableProperty> = [
            .positionX, .positionY, .scale, .rotation, .opacity,
            .cropLeft, .cropRight, .cropTop, .cropBottom,
            .ultraKeyTolerance, .ultraKeySoftness, .ultraKeyChoke, .ultraKeySpill,
            .blurRadius, .sharpenAmount, .vignetteIntensity, .monochromeAmount, .sepiaAmount
        ]
        let count = mutateSelectedVideoClips(action: "Reset Effects", preservingColourDrafts: true) { clip in
            clip.effects = .init(); clip.transform = .init()
            clip.animation.channels.removeAll { effectProperties.contains($0.property) }
        }
        guard count > 0 else { return }
        if let primary = primarySelectedVideo() { loadEditingControls(from: primary) }
        rebuildInspector()
        status("Reset effects, transforms, and transform keyframes on \(count) video clip\(count == 1 ? "" : "s").")
    }
    @objc private func changeActiveKeyframeProperty(_ sender: NSPopUpButton) {
        guard transformKeyframeProperties.indices.contains(sender.indexOfSelectedItem) else { return }
        activeKeyframeProperty = transformKeyframeProperties[sender.indexOfSelectedItem]
        rebuildInspector()
    }
    @objc private func changeKeyframeInterpolation(_ sender: NSPopUpButton) {
        let choices = KeyframeInterpolation.editorChoices
        guard choices.indices.contains(sender.indexOfSelectedItem) else { return }
        activeKeyframeInterpolation = choices[sender.indexOfSelectedItem]
    }
    @objc private func addKeyframeAtPlayhead() {
        let time = timelineView.currentPlayheadTime
        let value = controlValue(for: activeKeyframeProperty)
        let count = mutateSelectedVideoClips(action: "Add Keyframe") { clip in
            clip.setBaseValue(value, for: self.activeKeyframeProperty)
            clip.animation.setKeyframe(property: self.activeKeyframeProperty, time: clip.localTime(at: time), value: value, interpolation: self.activeKeyframeInterpolation)
        }
        guard count > 0 else { return }
        rebuildInspector()
        if let clip = primarySelectedVideo() { loadEditingControls(from: clip) }
        status("Keyframe added for \(activeKeyframeProperty.title) at \(formattedTime(time)).")
    }
    @objc private func removeKeyframeAtPlayhead() {
        let time = timelineView.currentPlayheadTime
        let count = mutateSelectedVideoClips(action: "Remove Keyframe") { clip in clip.animation.removeKeyframe(property: self.activeKeyframeProperty, near: clip.localTime(at: time)) }
        guard count > 0 else { return }
        rebuildInspector()
        if let clip = primarySelectedVideo() { loadEditingControls(from: clip) }
        status("Removed \(activeKeyframeProperty.title) keyframe at the playhead.")
    }
    @objc private func clearSelectedKeyframes() {
        let count = mutateSelectedVideoClips(action: "Clear Keyframes") { clip in clip.animation.channels.removeAll { $0.property == self.activeKeyframeProperty } }
        guard count > 0 else { return }
        rebuildInspector()
        if let clip = primarySelectedVideo() { loadEditingControls(from: clip) }
        status("Cleared \(activeKeyframeProperty.title) keyframes on \(count) selected clip\(count == 1 ? "" : "s").")
    }
    private func formattedTime(_ time: Double) -> String {
        let frames = Int((max(0, time) * 30).rounded())
        return String(format: "%02d:%02d:%02d", frames / 1800, (frames / 30) % 60, frames % 30)
    }
    private func keyframeSummary() -> String {
        guard let clip = primarySelectedVideo() else { return "Select a video clip to add transform keyframes." }
        let visibleDuration = clipDuration(clip)
        let frames = clip.animation.channels
            .flatMap { channel in
                channel.keyframes
                    .filter { $0.time >= 0 && $0.time <= visibleDuration + (1.0 / 60.0) }
                    .map { (channel.property, $0) }
            }
            .sorted { $0.1.time < $1.1.time }
        guard !frames.isEmpty else { return "No keyframes on this clip yet. Set a value, move the playhead, then add a keyframe." }
        let text = frames.prefix(8).map { "♦ \($0.0.title) · \(formattedTime(clip.timelineStart + $0.1.time))" }.joined(separator: "\n")
        return frames.count > 8 ? text + "\n+ \(frames.count - 8) more" : text
    }
    @objc private func previewAudioVolume() { player.volume = Float(audioVolumeSlider.doubleValue) }
    @objc private func applyAudioVolume() {
        let audioIDs = Set(timelineClips.filter { selectedClipIDs.contains($0.id) && $0.kind == .audio }.map(\.id))
        guard !audioIDs.isEmpty else { status("Select one or more audio clips before changing volume."); return }
        var updated = timelineClips
        for index in updated.indices where audioIDs.contains(updated[index].id) { updated[index].volume = audioVolumeSlider.doubleValue }
        replaceTimeline(updated, action: "Audio Volume")
        player.volume = Float(audioVolumeSlider.doubleValue)
        status("Applied volume to \(audioIDs.count) audio clip\(audioIDs.count == 1 ? "" : "s").")
    }
    @objc private func detachSelectedAudio() {
        let audioIDs = Set(timelineClips.filter { selectedClipIDs.contains($0.id) && $0.kind == .audio }.map(\.id))
        guard !audioIDs.isEmpty else { status("Select a linked audio clip in A1 or A2 before detaching it."); return }
        var updated = timelineClips
        for index in updated.indices where audioIDs.contains(updated[index].id) { updated[index].groupID = nil }
        let primary = updated.first(where: { audioIDs.contains($0.id) })
        replaceTimeline(
            updated,
            action: "Detach Audio",
            selection: audioIDs,
            primary: primary?.id,
            playhead: timelineView.currentPlayheadTime
        )
        status("Audio detached. Drag it independently in time or onto Audio 1 / Audio 2.")
    }
    @objc private func muteSelectedAudio() { audioVolumeSlider.doubleValue = 0; applyAudioVolume() }
    @objc private func selectAllTimeline() {
        let audio = timelineClips.filter { $0.kind == .audio }
        selectedClipIDs = Set(audio.map(\.id)); selectedClipID = audio.first?.id
        if let first = audio.first { audioVolumeSlider.doubleValue = first.volume }
        reloadTimeline(); status(audio.isEmpty ? "There are no audio clips on A1 yet." : "Selected \(audio.count) audio clip(s) on A1.")
    }
    private func selectedSceneID() -> UUID? {
        if let selectedClipID, let sceneID = timelineClips.first(where: { $0.id == selectedClipID })?.sceneID { return sceneID }
        return timelineClips.first(where: { selectedClipIDs.contains($0.id) && $0.sceneID != nil })?.sceneID
    }

    private func ensureSceneEditor() -> SceneEditorWindowController {
        if let sceneEditorWindow { return sceneEditorWindow }
        let controller = SceneEditorWindowController { [weak self] renderedClip in
            self?.receiveRenderedScene(renderedClip)
        }
        sceneEditorWindow = controller
        return controller
    }

    @objc private func open3DSceneEditor() {
        ensureSceneEditor().showSceneEditor()
        status("3D Scene Editor opened. Save your project to keep editable work; Render Clip is optional.")
    }

    @objc private func startNew3DScene() {
        if let editor = sceneEditorWindow?.sceneEditor {
            let snapshot = editor.snapshotDocument()
            let existingID = snapshot.projectSceneID ?? sceneIDFromEditor(editor)
            if existingID != nil || snapshot != NetVistaSceneDocument() {
                _ = syncOpenSceneIntoProject()
            }
        }

        let sceneID = UUID()
        var document = NetVistaSceneDocument()
        document.projectSceneID = sceneID
        document.title = "3D Scene \(storedScenes.count + 1)"
        storedScenes.append(StoredScene(id: sceneID, document: document))
        activeSceneID = sceneID

        let window = ensureSceneEditor()
        window.sceneEditor.replaceDocument(document, sourceURL: sceneMarkerURL(sceneID))
        window.showSceneEditor()
        refresh3DProjectUI()
        status("Created \(document.title). It is editable project data; rendering is optional.")
    }

    @objc private func openSavedScene(_ sender: NSButton) {
        guard let value = sender.identifier?.rawValue, let sceneID = UUID(uuidString: value) else {
            status("That saved 3D scene could not be identified.")
            return
        }
        openSceneClip(sceneID: sceneID)
    }

    @objc private func editSelected3DScene() {
        guard let sceneID = selectedSceneID(), let stored = storedScenes.first(where: { $0.id == sceneID }) else {
            status("Select a rendered 3D scene clip first.")
            return
        }
        openSceneClip(sceneID: stored.id)
    }

    private func sceneMarkerURL(_ sceneID: UUID) -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("netvista-studio-scene-\(sceneID.uuidString)")
            .appendingPathExtension("netvistascene")
    }

    func openSceneClip(sceneID: UUID) {
        if let editor = sceneEditorWindow?.sceneEditor {
            let snapshot = editor.snapshotDocument()
            let currentID = snapshot.projectSceneID ?? sceneIDFromEditor(editor)
            if currentID == sceneID {
                activeSceneID = sceneID
                ensureSceneEditor().showSceneEditor()
                status("Continuing 3D scene: \(snapshot.title)")
                return
            }
            if currentID != sceneID && (currentID != nil || snapshot != NetVistaSceneDocument()) {
                _ = syncOpenSceneIntoProject()
            }
        }
        guard let stored = storedScenes.first(where: { $0.id == sceneID }) else {
            status("The editable scene data is missing from this project.")
            return
        }
        if currentPage != .scene3D { selectPage(.scene3D) }
        activeSceneID = sceneID
        var document = stored.document
        document.projectSceneID = sceneID
        if let index = storedScenes.firstIndex(where: { $0.id == sceneID }) { storedScenes[index].document = document }
        let window = ensureSceneEditor()
        window.sceneEditor.replaceDocument(document, sourceURL: sceneMarkerURL(sceneID))
        window.showSceneEditor()
        status("Editing 3D scene: \(stored.document.title)")
    }

    private func refresh3DProjectUI() {
        guard currentPage == .scene3D else { return }
        rebuildInspector()
        rebuildWorkspace()
    }

    private func sceneIDFromEditor(_ editor: SceneEditorViewController) -> UUID? {
        guard let name = editor.documentURL?.deletingPathExtension().lastPathComponent else { return nil }
        let compatiblePrefixes = ["netvista-studio-scene-", "swift-editer-scene-"]
        guard let prefix = compatiblePrefixes.first(where: { name.hasPrefix($0) }) else { return nil }
        return UUID(uuidString: String(name.dropFirst(prefix.count)))
    }

    private func receiveRenderedScene(_ rendered: SceneRenderedClip) {
        guard let editor = sceneEditorWindow?.sceneEditor else { return }
        var document = editor.snapshotDocument()
        let sceneID = document.projectSceneID ?? sceneIDFromEditor(editor) ?? UUID()
        document.projectSceneID = sceneID
        if let sceneIndex = storedScenes.firstIndex(where: { $0.id == sceneID }) {
            let oldDuration = storedScenes[sceneIndex].document.duration
            let assetID = storedScenes[sceneIndex].mediaAssetID
            storedScenes[sceneIndex].document = document
            storedScenes[sceneIndex].renderedURL = rendered.url
            if let assetIndex = media.firstIndex(where: { $0.id == assetID }) {
                media[assetIndex].name = rendered.suggestedName
                media[assetIndex].url = rendered.url
                media[assetIndex].duration = rendered.duration
            } else {
                media.append(MediaAsset(id: assetID, name: rendered.suggestedName, url: rendered.url, kind: .video, duration: rendered.duration, hasAudio: false))
            }
            var updated = timelineClips
            var updatedSceneClip = false
            for index in updated.indices where updated[index].sceneID == sceneID {
                updatedSceneClip = true
                updated[index].name = rendered.suggestedName
                updated[index].url = rendered.url
                if abs(updated[index].outPoint - oldDuration) < (1.0 / 30.0) {
                    updated[index].outPoint = rendered.duration
                } else {
                    updated[index].outPoint = min(rendered.duration, max(updated[index].inPoint + (1.0 / 30.0), updated[index].outPoint))
                }
            }
            if !updatedSceneClip {
                let restored = TimelineClip(assetID: assetID, name: rendered.suggestedName, url: rendered.url, outPoint: rendered.duration, timelineStart: nextTimelineStart(for: 0, kind: .video), track: 0, kind: .video, sceneID: sceneID)
                updated.append(restored)
            }
            activeSceneID = sceneID
            let sceneSelection = updated.filter { $0.sceneID == sceneID }.map(\.id)
            let primary = updated.first { $0.sceneID == sceneID }
            replaceTimeline(
                updated,
                action: "Update 3D Scene",
                selection: Set(sceneSelection),
                primary: primary?.id,
                playhead: primary?.timelineStart ?? timelineView.currentPlayheadTime
            )
            reloadMedia()
            refresh3DProjectUI()
            status("Updated the editable 3D scene and every matching timeline clip.")
            return
        }

        let stored = StoredScene(id: sceneID, document: document, renderedURL: rendered.url)
        storedScenes.append(stored)
        let asset = MediaAsset(id: stored.mediaAssetID, name: rendered.suggestedName, url: rendered.url, kind: .video, duration: rendered.duration, hasAudio: false)
        media.append(asset)
        let clip = TimelineClip(
            assetID: asset.id,
            name: asset.name,
            url: asset.url,
            outPoint: rendered.duration,
            timelineStart: nextTimelineStart(for: 0, kind: .video),
            track: 0,
            kind: .video,
            sceneID: sceneID
        )
        selectedAssetID = asset.id
        activeSceneID = sceneID
        // Mark this newly rendered document as project-backed so another
        // render updates it instead of creating a duplicate scene entry.
        editor.replaceDocument(document, sourceURL: sceneMarkerURL(sceneID))
        replaceTimeline(
            timelineClips + [clip],
            action: "Add 3D Scene",
            selection: [clip.id],
            primary: clip.id,
            playhead: clip.timelineStart
        )
        reloadMedia()
        refresh3DProjectUI()
        status("Rendered 3D scene added to the Media Pool and timeline. Double-click it to edit again.")
    }

    private func currentProjectFile() -> ProjectFile {
        syncOpenSceneIntoProject()
        let title = projectTitle.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        return ProjectFile(title: title.isEmpty ? "Untitled Project" : title, media: media, timeline: timelineClips, scenes: storedScenes)
    }

    /// Creates a path-free, immutable view of the live project for the LAN
    /// companion. Original file URLs never leave this controller; the server
    /// receives only approved media IDs mapped to files it may stream.
    private func currentShareSnapshot() -> ShareProjectSnapshot? {
        dispatchPrecondition(condition: .onQueue(.main))
        let project = currentProjectFile()
        let finite: (Double) -> Double = { $0.isFinite ? max(0, $0) : 0 }
        let duration = project.timeline.map { finite($0.timelineStart) + finite($0.outPoint > $0.inPoint ? $0.outPoint - $0.inPoint : 6) }.max() ?? 0
        let fileManager = FileManager.default
        let sharedMedia: [ShareMediaResource] = project.media.compactMap { asset in
            var isDirectory: ObjCBool = false
            guard asset.url.isFileURL,
                  fileManager.fileExists(atPath: asset.url.path, isDirectory: &isDirectory),
                  !isDirectory.boolValue else { return nil }
            return ShareMediaResource(
                id: asset.id,
                name: asset.name,
                kind: asset.kind.rawValue,
                duration: finite(asset.duration),
                fileURL: asset.url
            )
        }
        let sharedIDs = Set(sharedMedia.map(\.id))
        let mediaSummary: [[String: Any]] = project.media.map { asset in
            [
                "id": asset.id.uuidString,
                "name": asset.name,
                "kind": asset.kind.rawValue,
                "duration": finite(asset.duration),
                "hasAudio": asset.hasAudio,
                "availableToThisDevice": sharedIDs.contains(asset.id)
            ]
        }
        let timelineSummary: [[String: Any]] = project.timeline.map { clip in
            [
                "id": clip.id.uuidString,
                "assetID": clip.assetID.uuidString,
                "name": clip.name,
                "kind": clip.kind.rawValue,
                "track": max(0, clip.track),
                "timelineStart": finite(clip.timelineStart),
                "inPoint": finite(clip.inPoint),
                "outPoint": finite(clip.outPoint),
                "duration": finite(clip.outPoint > clip.inPoint ? clip.outPoint - clip.inPoint : 6),
                "keyframeCount": clip.animation.channels.reduce(0) { $0 + $1.keyframes.count }
            ]
        }
        let sceneSummary: [[String: Any]] = project.scenes.map { scene in
            [
                "id": scene.id.uuidString,
                "title": scene.document.title,
                "duration": finite(scene.document.duration),
                "framesPerSecond": max(1, scene.document.framesPerSecond),
                "objectCount": scene.document.objects.count,
                "objects": scene.document.objects.map { ["id": $0.id.uuidString, "name": $0.name, "kind": $0.kind.rawValue] }
            ]
        }
        let manifest: [String: Any] = [
            "format": "NetVista Studio Share Summary",
            "version": 1,
            "generatedAt": ISO8601DateFormatter().string(from: Date()),
            "project": [
                "title": project.title,
                "mediaCount": project.media.count,
                "timelineClipCount": project.timeline.count,
                "sceneCount": project.scenes.count,
                "timelineDuration": finite(duration)
            ],
            "media": mediaSummary,
            "timeline": timelineSummary,
            "scenes": sceneSummary
        ]
        guard let manifestData = try? JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted, .sortedKeys]) else { return nil }
        return ShareProjectSnapshot(
            title: project.title,
            mediaCount: project.media.count,
            clipCount: project.timeline.count,
            sceneCount: project.scenes.count,
            timelineDuration: duration,
            manifestData: manifestData,
            manifestFilename: "\(project.title) Share Summary.json",
            media: sharedMedia
        )
    }

    @objc private func saveProject() {
        let panel = NSSavePanel()
        panel.title = "Save NetVista Studio Project"
        setDownloadsAsInitialDirectory(for: panel)
        panel.nameFieldStringValue = "\(projectTitle.stringValue).netvistastudio"
        panel.allowedContentTypes = [UTType(filenameExtension: "netvistastudio")!]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let project = currentProjectFile()
            try JSONEncoder().encode(project).write(to: url, options: .atomic)
            NSDocumentController.shared.noteNewRecentDocumentURL(url)
            status("Saved \(url.lastPathComponent), including \(storedScenes.count) editable 3D scene(s).")
            refresh3DProjectUI()
        } catch {
            status("Could not save: \(error.localizedDescription)")
        }
    }

    /// Captures the live native scene directly into project data. A render URL
    /// is deliberately not required: the reserved media ID becomes useful only
    /// if the user later chooses Render Clip.
    @discardableResult
    private func syncOpenSceneIntoProject() -> UUID? {
        guard let editor = sceneEditorWindow?.sceneEditor else { return nil }
        var document = editor.snapshotDocument()
        let sceneID = document.projectSceneID ?? sceneIDFromEditor(editor) ?? UUID()
        let needsIdentityInjection = document.projectSceneID != sceneID
        document.projectSceneID = sceneID
        if let index = storedScenes.firstIndex(where: { $0.id == sceneID }) {
            storedScenes[index].document = document
        } else {
            storedScenes.append(StoredScene(id: sceneID, document: document))
        }
        activeSceneID = sceneID
        if needsIdentityInjection {
            editor.replaceDocument(document, sourceURL: sceneMarkerURL(sceneID))
        }
        return sceneID
    }

    @objc private func openProjectPicker() {
        let panel = NSOpenPanel()
        panel.title = "Open NetVista Studio Project"
        setDownloadsAsInitialDirectory(for: panel)
        panel.allowedContentTypes = ["netvistastudio", "swiftediter"].compactMap { UTType(filenameExtension: $0) }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        openProject(at: url)
    }

    @discardableResult
    func openProject(at url: URL, recordRecent: Bool = true) -> Bool {
        do {
            let project = try JSONDecoder().decode(ProjectFile.self, from: Data(contentsOf: url))
            // A listener is deliberately scoped to the project the user chose
            // to share. Opening another project requires pressing Share again.
            shareServer?.stop()
            shareProjectID = UUID()
            collaborationHost.reset()
            sceneEditorWindow?.close()
            sceneEditorWindow = nil
            projectTitle.stringValue = project.title
            media = project.media
            timelineClips = project.timeline
            storedScenes = project.scenes.map { stored in
                var compatible = stored
                if compatible.document.projectSceneID == nil { compatible.document.projectSceneID = compatible.id }
                return compatible
            }
            activeSceneID = nil
            player.pause()
            timelineSeekGeneration += 1
            clearTimelineItemObservers()
            player.replaceCurrentItem(with: nil)
            previewingTimeline = false
            timelinePreviewNeedsRebuild = true
            timelinePreviewComposition = nil
            timelinePreviewVideoComposition = nil
            timelinePreviewAudioMix = nil
            timelinePreviewItem = nil
            timelinePreviewDuration = 0
            timelinePreviewSkippedNames = []
            timelinePreviewVideoRanges = []
            selectedClipID = timelineClips.first?.id
            if let id = selectedClipID { selectedClipIDs = [id] } else { selectedClipIDs.removeAll() }
            selectedAssetID = timelineClips.first?.assetID ?? media.first?.id
            reloadMedia()
            reloadTimeline(resetTrackStructure: true)
            if !timelineClips.isEmpty {
                selectTimeline(index: 0)
            } else {
                emptyPreviewLabel.stringValue = "Import media or drag a clip onto the timeline"
                emptyPreviewLabel.isHidden = false
            }
            // Undo history belongs to the project it was created in. Keeping
            // it here could reinsert clips or media from the previously open
            // project into this one.
            projectUndoManager.removeAllActions()
            refresh3DProjectUI()
            status("Opened \(url.lastPathComponent) with \(storedScenes.count) editable 3D scene(s).")
            if recordRecent { NSDocumentController.shared.noteNewRecentDocumentURL(url) }
            return true
        } catch {
            status("Could not open: \(error.localizedDescription)")
            return false
        }
    }

    func openScene(at url: URL) {
        let window = ensureSceneEditor()
        do {
            try window.sceneEditor.loadScene(from: url)
            activeSceneID = window.sceneEditor.document.projectSceneID
            if currentPage != .scene3D { selectPage(.scene3D) }
            window.showSceneEditor()
            status("Opened 3D scene \(url.lastPathComponent).")
        } catch {
            status("Could not open 3D scene: \(error.localizedDescription)")
        }
    }

    @objc private func exportFromCurrentSettings() {
        // The complete settings window and floating progress panel work from
        // every page; exporting should never move the editor away from the
        // workspace the user is currently viewing.
        if exportWorkspaceController == nil { _ = configuredExportWorkspace() }
        DispatchQueue.main.async { [weak self] in
            self?.exportWorkspaceController?.requestExport()
        }
    }

    private func beginNativeExport(options: TimelineExportOptions) {
        guard activeExportJob == nil else { status("An export is already running."); return }
        guard timelineClips.contains(where: { $0.kind == .video }) else { status("Add a video or rendered 3D scene to the timeline before exporting."); return }
        var exportClips = timelineClips
        let usesAIMatte = exportClips.contains { $0.kind == .video && $0.effects.ultraKey.enabled && $0.effects.ultraKey.aiAssistEnabled && $0.effects.ultraKey.aiAssistStrength > 0 }
        if usesAIMatte && !LocalAIMatte.shared.status.isInstalled {
            let alert = NSAlert(); alert.alertStyle = .warning
            alert.messageText = "The AI person model is not installed"
            alert.informativeText = "Some clips use AI-assisted cutout. Download the model in Effects → Ultra Key for that result, or explicitly export using chroma key only. No model will be downloaded automatically."
            alert.addButton(withTitle: "Cancel Export")
            alert.addButton(withTitle: "Export Chroma Key Only")
            guard alert.runModal() == .alertSecondButtonReturn else { return }
            // Freeze the explicit fallback for the whole movie, even if an
            // in-progress model download finishes while the export runs.
            for index in exportClips.indices { exportClips[index].effects.ultraKey.aiAssistEnabled = false }
        }
        if let problem = colourLUTExportProblem() {
            status(problem)
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "A colour LUT must be fixed before export"
            alert.informativeText = problem
            alert.addButton(withTitle: "OK")
            alert.runModal()
            return
        }
        let panel = NSSavePanel()
        panel.title = "Export \(options.resolution.title) \(options.container.title)"
        setDownloadsAsInitialDirectory(for: panel)
        panel.nameFieldStringValue = "\(projectTitle.stringValue).\(options.container.fileExtension)"
        panel.allowedContentTypes = [options.container == .mp4 ? .mpeg4Movie : .quickTimeMovie]
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        guard panel.runModal() == .OK, let output = panel.url else { return }
        exportWorkspaceController?.beginExport(options: options)
        status("Preparing \(options.resolution.title) export…")
        activeExportJob = NativeTimelineExportEngine.export(
            clips: exportClips,
            to: output,
            options: options,
            progress: { [weak self] progress in
                self?.exportWorkspaceController?.update(progress: progress)
                self?.status("Exporting \(options.resolution.title)… \(progress.percent)%")
            },
            completion: { [weak self] result in
                guard let self else { return }
                self.activeExportJob = nil
                switch result {
                case .success(let url):
                    self.exportWorkspaceController?.finishExport(message: "Complete — \(url.lastPathComponent)", succeeded: true)
                    self.status("Export complete: \(url.lastPathComponent)")
                    self.presentExportSuccess(url)
                case .failure(let error):
                    let message = error.localizedDescription
                    self.exportWorkspaceController?.finishExport(message: message, succeeded: false)
                    self.status(message)
                    self.presentExportFailure(message)
                }
                self.rebuildInspector()
            }
        )
        rebuildInspector()
    }

    private func colourLUTExportProblem() -> String? {
        var validated = Set<UUID>()
        for clip in timelineClips where clip.kind == .video {
            guard let settings = clip.colorExtras.cubeLUT, validated.insert(settings.id).inserted else { continue }
            do { _ = try CubeLUTCache.shared.lut(for: settings) }
            catch { return "\(clip.name) uses \(settings.fileURL.lastPathComponent), but it cannot be loaded: \(error.localizedDescription)" }
        }
        return nil
    }

    private func presentExportSuccess(_ url: URL) {
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = "Export complete"
        alert.informativeText = "Your movie was saved as \(url.lastPathComponent)."
        alert.addButton(withTitle: "Show in Finder")
        alert.addButton(withTitle: "Done")
        if alert.runModal() == .alertFirstButtonReturn {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }
    }

    private func presentExportFailure(_ message: String) {
        let alert = NSAlert()
        alert.alertStyle = .critical
        alert.messageText = "Export could not finish"
        alert.informativeText = message
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }

    @objc private func cancelNativeExport() {
        guard let activeExportJob else { status("There is no active export to cancel."); return }
        activeExportJob.cancel()
        status("Cancelling export…")
    }

    /// Opens save panels in the user's Downloads folder without changing the
    /// URL they choose in the panel. This keeps common saves easy to find while
    /// still allowing projects and exports to be stored anywhere on the Mac.
    private func setDownloadsAsInitialDirectory(for panel: NSSavePanel) {
        panel.directoryURL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
    }

    @objc private func checkForUpdates() { onCheckForUpdates?() }

    func setUpdateState(_ title: String, enabled: Bool) {
        updateButton?.title = title; updateButton?.isEnabled = enabled
    }

    var updateRestartBlocker: String? {
        if activeExportJob != nil { return "Wait for your video export to finish, then press Update again." }
        if sceneEditorWindow?.sceneEditor.isRendering == true { return "Wait for your 3D render to finish before updating." }
        return nil
    }

    func writeUpdateRecovery(to url: URL) throws {
        var project = currentProjectFile()
        for index in project.timeline.indices {
            let id = project.timeline[index].id
            if let colour = liveColourPreviewValues[id] { apply(colour,to:&project.timeline[index]) }
            if let effects = liveEffectsPreviewValues[id] { apply(effects,to:&project.timeline[index]) }
        }
        try JSONEncoder().encode(project).write(to:url,options:.atomic)
    }

    private func status(_ text: String) { statusLabel.stringValue = text }

    func installModPackages(_ urls: [URL]) {
        if currentPage != .mods { selectPage(.mods) }
        _ = configuredModsWorkspace()
        modsStudioController?.installPackages(urls)
    }
}

enum StudioPage: String, CaseIterable {
    case media = "Media", cut = "Cut", edit = "Edit", effects = "Effects", color = "Colour", audio = "Audio", scene3D = "3D Scene", mods = "Mods", export = "Export"
    var icon: String {
        switch self {
        case .media: return "▦"
        case .cut: return "✂"
        case .edit: return "✣"
        case .effects: return "✧"
        case .color: return "◉"
        case .audio: return "♫"
        case .scene3D: return "◇"
        case .mods: return "⬡"
        case .export: return "⇧"
        }
    }
}

/// Native, GPU-free interaction surface for a professional three-way color
/// wheel. The puck stores opponent-color RGB offsets; its luma control lives in
/// the surrounding panel so color and brightness can be adjusted separately.
final class ColorWheelControl: NSControl {
    var adjustment = ColorWheelAdjustment() { didSet { needsDisplay = true } }
    let chromaLimit: Double

    init(chromaLimit: Double = 0.24) {
        self.chromaLimit = chromaLimit
        super.init(frame: .zero)
        toolTip = "Drag toward a color to tint this tonal range. Double-click to center the color puck."
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override var isFlipped: Bool { true }
    override var intrinsicContentSize: NSSize { NSSize(width: 174, height: 174) }

    private var wheelRect: NSRect {
        let side = max(20, min(bounds.width, bounds.height) - 10)
        return NSRect(x: bounds.midX - side / 2, y: bounds.midY - side / 2, width: side, height: side)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let rect = wheelRect
        let centre = NSPoint(x: rect.midX, y: rect.midY)
        let radius = rect.width / 2
        let circle = NSBezierPath(ovalIn: rect)

        NSGraphicsContext.saveGraphicsState()
        circle.addClip()
        let steps = 180
        for index in 0..<steps {
            let first = CGFloat(index) / CGFloat(steps) * 2 * .pi
            let second = CGFloat(index + 1) / CGFloat(steps) * 2 * .pi
            let path = NSBezierPath()
            path.move(to: centre)
            path.line(to: NSPoint(x: centre.x + cos(first) * radius * 1.03, y: centre.y - sin(first) * radius * 1.03))
            path.line(to: NSPoint(x: centre.x + cos(second) * radius * 1.03, y: centre.y - sin(second) * radius * 1.03))
            path.close()
            NSColor(calibratedHue: CGFloat(index) / CGFloat(steps), saturation: 0.92, brightness: 0.96, alpha: 1).setFill()
            path.fill()
        }
        if let wash = NSGradient(colorsAndLocations: (NSColor.white, 0), (NSColor.white.withAlphaComponent(0), 1)) {
            wash.draw(fromCenter: centre, radius: 0, toCenter: centre, radius: radius, options: [])
        }
        NSGraphicsContext.restoreGraphicsState()

        NSColor.white.withAlphaComponent(0.16).setStroke()
        circle.lineWidth = 1.5; circle.stroke()
        for fraction in [0.5, 0.75] {
            let guide = NSBezierPath(ovalIn: rect.insetBy(dx: radius * (1 - fraction), dy: radius * (1 - fraction)))
            guide.lineWidth = 0.5; guide.stroke()
        }
        let axes = NSBezierPath()
        axes.move(to: NSPoint(x: centre.x - radius, y: centre.y)); axes.line(to: NSPoint(x: centre.x + radius, y: centre.y))
        axes.move(to: NSPoint(x: centre.x, y: centre.y - radius)); axes.line(to: NSPoint(x: centre.x, y: centre.y + radius))
        axes.lineWidth = 0.5; axes.stroke()

        let mean = (adjustment.red + adjustment.green + adjustment.blue) / 3
        let red = adjustment.red - mean
        let green = adjustment.green - mean
        let blue = adjustment.blue - mean
        var x = (2 * red - green - blue) / (3 * chromaLimit)
        var y = (green - blue) / (sqrt(3) * chromaLimit)
        let length = sqrt(x * x + y * y)
        if length > 1 { x /= length; y /= length }
        let puck = NSPoint(x: centre.x + CGFloat(x) * radius, y: centre.y - CGFloat(y) * radius)
        NSColor.black.withAlphaComponent(0.72).setFill()
        NSBezierPath(ovalIn: NSRect(x: puck.x - 7, y: puck.y - 7, width: 14, height: 14)).fill()
        NSColor.white.setFill()
        NSBezierPath(ovalIn: NSRect(x: puck.x - 4.5, y: puck.y - 4.5, width: 9, height: 9)).fill()
    }

    override func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        if event.clickCount > 1 {
            adjustment.red = 0; adjustment.green = 0; adjustment.blue = 0
            sendAction(action, to: target); return
        }
        updatePuck(with: event)
    }
    override func mouseDragged(with event: NSEvent) { guard isEnabled else { return }; updatePuck(with: event) }

    private func updatePuck(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let rect = wheelRect
        let radius = rect.width / 2
        guard radius > 0 else { return }
        var x = Double((point.x - rect.midX) / radius)
        var y = Double((rect.midY - point.y) / radius)
        let length = sqrt(x * x + y * y)
        if length > 1 { x /= length; y /= length }
        adjustment.red = chromaLimit * x
        adjustment.green = chromaLimit * (-0.5 * x + sqrt(3) / 2 * y)
        adjustment.blue = chromaLimit * (-0.5 * x - sqrt(3) / 2 * y)
        sendAction(action, to: target)
    }
}

final class ColorWheelPanel: NSView, NSTextFieldDelegate {
    var onChange: (() -> Void)?
    private let titleText: String
    private let detailText: String
    private let wheel: ColorWheelControl
    private let master = NSSlider(value: 0, minValue: -0.35, maxValue: 0.35, target: nil, action: nil)
    private let redField = NSTextField(string: "0.000")
    private let greenField = NSTextField(string: "0.000")
    private let blueField = NSTextField(string: "0.000")
    private let masterField = NSTextField(string: "0.000")

    var value: ColorWheelAdjustment {
        var result = wheel.adjustment
        result.master = master.doubleValue
        return result
    }

    init(title: String, detail: String, chromaLimit: Double) {
        titleText = title; detailText = detail; wheel = ColorWheelControl(chromaLimit: chromaLimit)
        super.init(frame: .zero)
        buildInterface()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func load(_ adjustment: ColorWheelAdjustment) {
        wheel.adjustment = adjustment
        master.doubleValue = adjustment.master
        updateFields()
    }

    private func buildInterface() {
        wantsLayer = true
        layer?.backgroundColor = NSColor(hex: "242932").cgColor
        layer?.borderColor = NSColor.white.withAlphaComponent(0.09).cgColor
        layer?.borderWidth = 1
        layer?.cornerRadius = 10

        let stack = NSStackView(); stack.orientation = .vertical; stack.alignment = .centerX; stack.spacing = 7; stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12), stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 12), stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -12),
            widthAnchor.constraint(greaterThanOrEqualToConstant: 210)
        ])

        let title = NSTextField(labelWithString: titleText.uppercased()); title.font = .systemFont(ofSize: 12, weight: .semibold); title.textColor = .white; stack.addArrangedSubview(title)
        let detail = NSTextField(labelWithString: detailText); detail.font = .systemFont(ofSize: 9); detail.textColor = NSColor(hex: "A7AFBC"); stack.addArrangedSubview(detail)
        stack.addArrangedSubview(wheel)
        NSLayoutConstraint.activate([wheel.widthAnchor.constraint(equalToConstant: 174), wheel.heightAnchor.constraint(equalToConstant: 174)])
        wheel.target = self; wheel.action = #selector(wheelChanged)

        let masterTitle = NSTextField(labelWithString: "LUMA / MASTER"); masterTitle.font = .systemFont(ofSize: 8, weight: .bold); masterTitle.textColor = NSColor(hex: "A7AFBC"); stack.addArrangedSubview(masterTitle)
        master.target = self; master.action = #selector(masterChanged); master.isContinuous = true; stack.addArrangedSubview(master)
        master.widthAnchor.constraint(greaterThanOrEqualToConstant: 170).isActive = true

        let numbers = NSStackView(); numbers.orientation = .horizontal; numbers.spacing = 5; numbers.distribution = .fillEqually
        let numericFields: [(String, NSTextField)] = [("R", redField), ("G", greenField), ("B", blueField), ("M", masterField)]
        for (label, field) in numericFields {
            field.alignment = .right; field.font = .monospacedDigitSystemFont(ofSize: 9, weight: .regular)
            field.textColor = .labelColor; field.backgroundColor = NSColor.black.withAlphaComponent(0.18); field.isBezeled = true
            field.target = self; field.action = #selector(numberChanged); field.delegate = self
            let column = NSStackView(); column.orientation = .vertical; column.alignment = .width; column.spacing = 2
            let caption = NSTextField(labelWithString: label); caption.alignment = .center; caption.font = .systemFont(ofSize: 8, weight: .bold); caption.textColor = NSColor(hex: "A7AFBC")
            column.addArrangedSubview(caption); column.addArrangedSubview(field); numbers.addArrangedSubview(column)
        }
        stack.addArrangedSubview(numbers); numbers.widthAnchor.constraint(greaterThanOrEqualToConstant: 188).isActive = true
        let reset = NSButton(title: "Reset \(titleText)", target: self, action: #selector(resetPanel)); reset.bezelStyle = .rounded; reset.font = .systemFont(ofSize: 10, weight: .medium); stack.addArrangedSubview(reset)
    }

    @objc private func wheelChanged() { updateFields(); onChange?() }
    @objc private func masterChanged() { wheel.adjustment.master = master.doubleValue; updateFields(); onChange?() }
    func controlTextDidEndEditing(_ obj: Notification) { numberChanged() }
    @objc private func numberChanged() {
        func number(_ field: NSTextField, fallback: Double, range: ClosedRange<Double>) -> Double {
            let parsed = Double(field.stringValue.replacingOccurrences(of: ",", with: ".")) ?? fallback
            return min(range.upperBound, max(range.lowerBound, parsed))
        }
        var adjustment = wheel.adjustment
        let channelRange = (-wheel.chromaLimit)...wheel.chromaLimit
        adjustment.red = number(redField, fallback: adjustment.red, range: channelRange)
        adjustment.green = number(greenField, fallback: adjustment.green, range: channelRange)
        adjustment.blue = number(blueField, fallback: adjustment.blue, range: channelRange)
        adjustment.master = number(masterField, fallback: master.doubleValue, range: -0.35...0.35)
        wheel.adjustment = adjustment; master.doubleValue = adjustment.master
        updateFields(); onChange?()
    }
    @objc private func resetPanel() { load(.init()); onChange?() }

    private func updateFields() {
        let adjustment = value
        redField.stringValue = String(format: "%+.3f", adjustment.red)
        greenField.stringValue = String(format: "%+.3f", adjustment.green)
        blueField.stringValue = String(format: "%+.3f", adjustment.blue)
        masterField.stringValue = String(format: "%+.3f", adjustment.master)
    }
}

final class ColorStudioViewController: NSViewController {
    var onPreview: ((ColorControlValues) -> Void)?
    var onApply: ((ColorControlValues) -> Void)?
    var onCancelPreview: (() -> Void)?
    var onRequestSavedValues: (() -> ColorControlValues?)?

    private let selectionLabel = NSTextField(labelWithString: "No video clip selected")
    private let brightness = NSSlider(value: 0, minValue: -1, maxValue: 1, target: nil, action: nil)
    private let contrast = NSSlider(value: 1, minValue: 0.25, maxValue: 2, target: nil, action: nil)
    private let saturation = NSSlider(value: 1, minValue: 0, maxValue: 2, target: nil, action: nil)
    private let gamma = NSSlider(value: 1, minValue: 0.4, maxValue: 2.5, target: nil, action: nil)
    private let temperature = NSSlider(value: 6500, minValue: 2000, maxValue: 10000, target: nil, action: nil)
    private let exposure = NSSlider(value: 0, minValue: -3, maxValue: 3, target: nil, action: nil)
    private let tint = NSSlider(value: 0, minValue: -100, maxValue: 100, target: nil, action: nil)
    private let highlights = NSSlider(value: 0, minValue: 0, maxValue: 1, target: nil, action: nil)
    private let shadows = NSSlider(value: 0, minValue: 0, maxValue: 1, target: nil, action: nil)
    private let vibrance = NSSlider(value: 0, minValue: -1, maxValue: 1, target: nil, action: nil)
    private let hue = NSSlider(value: 0, minValue: -180, maxValue: 180, target: nil, action: nil)
    private let liftPanel = ColorWheelPanel(title: "Lift", detail: "Shadows & black point", chromaLimit: 0.18)
    private let midtonePanel = ColorWheelPanel(title: "Gamma", detail: "Midtones", chromaLimit: 0.16)
    private let gainPanel = ColorWheelPanel(title: "Gain", detail: "Highlights & white point", chromaLimit: 0.20)
    private let lutNameLabel = NSTextField(labelWithString: "No 3D LUT applied")
    private let lutDetailLabel = NSTextField(labelWithString: "Import a .cube file to add a creative look.")
    private let lutStrength = NSSlider(value: 1, minValue: 0, maxValue: 1, target: nil, action: nil)
    private let lutPercentLabel = NSTextField(labelWithString: "100%")
    private let removeLUTButton = NSButton(title: "Remove LUT", target: nil, action: nil)
    private let importLUTButton = NSButton(title: "Import .cube LUT…", target: nil, action: nil)
    private let bypassButton = NSButton(checkboxWithTitle: "Bypass grade", target: nil, action: nil)
    private let previewButton = NSButton(title: "Revert Preview", target: nil, action: nil)
    private let applyButton = NSButton(title: "Apply Grade to Selected", target: nil, action: nil)
    private let resetButton = NSButton(title: "Reset Controls", target: nil, action: nil)
    private var selectedLUT: ClipLUTSettings?
    private var hasVideoSelection = false
    private var currentSelectionName = "No timeline video selected"
    private var selectionGeneration = 0
    private var readouts: [ObjectIdentifier: NSTextField] = [:]

    var currentValues: ColorControlValues { values() }

    override func viewDidDisappear() {
        super.viewDidDisappear()
        onCancelPreview?()
    }

    override func loadView() {
        view = NSView(); view.appearance = NSAppearance(named: .darkAqua); view.wantsLayer = true; view.layer?.backgroundColor = NSColor(hex: "181C22").cgColor
        let root = NSStackView(); root.orientation = .vertical; root.alignment = .leading; root.spacing = 10; root.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(root)
        NSLayoutConstraint.activate([root.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16), root.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16), root.topAnchor.constraint(equalTo: view.topAnchor, constant: 16), root.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -16)])

        let header = NSStackView(); header.orientation = .horizontal; header.alignment = .centerY; header.spacing = 10
        let title = NSTextField(labelWithString: "COLOUR"); title.font = .systemFont(ofSize: 17, weight: .semibold); title.textColor = .white; header.addArrangedSubview(title)
        let live = NSTextField(labelWithString: "●  LIVE PROGRAM PREVIEW"); live.font = .systemFont(ofSize: 9, weight: .bold); live.textColor = NSColor(hex: "FFB75D"); header.addArrangedSubview(live)
        header.addArrangedSubview(NSView())
        bypassButton.target = self; bypassButton.action = #selector(bypassChanged); bypassButton.font = .systemFont(ofSize: 11, weight: .medium)
        header.addArrangedSubview(bypassButton)
        root.addArrangedSubview(header); header.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true
        selectionLabel.font = .systemFont(ofSize: 11, weight: .medium); selectionLabel.textColor = NSColor(hex: "A7AFBC"); selectionLabel.lineBreakMode = .byTruncatingMiddle; root.addArrangedSubview(selectionLabel)
        selectionLabel.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true
        let hint = NSTextField(wrappingLabelWithString: "Changes preview on the timeline immediately. Apply commits the grade to every selected video clip; Bypass gives a temporary before/after comparison."); hint.font = .systemFont(ofSize: 11); hint.textColor = NSColor(hex: "A7AFBC"); root.addArrangedSubview(hint); hint.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true

        let document = NSStackView(); document.orientation = .vertical; document.alignment = .leading; document.spacing = 10; document.translatesAutoresizingMaskIntoConstraints = false
        addHeading("THREE-WAY COLOR WHEELS", to: document)
        let wheels = NSStackView(); wheels.orientation = .horizontal; wheels.alignment = .top; wheels.spacing = 10; wheels.distribution = .fillEqually
        wheels.addArrangedSubview(liftPanel); wheels.addArrangedSubview(midtonePanel); wheels.addArrangedSubview(gainPanel); document.addArrangedSubview(wheels); wheels.widthAnchor.constraint(equalTo: document.widthAnchor).isActive = true
        liftPanel.onChange = { [weak self] in self?.controlChanged() }; midtonePanel.onChange = { [weak self] in self?.controlChanged() }; gainPanel.onChange = { [weak self] in self?.controlChanged() }

        addHeading("3D LUT (.CUBE)", to: document)
        let lutCard = NSStackView(); lutCard.orientation = .vertical; lutCard.alignment = .leading; lutCard.spacing = 8; lutCard.edgeInsets = NSEdgeInsets(top: 11, left: 12, bottom: 11, right: 12)
        lutCard.wantsLayer = true; lutCard.layer?.backgroundColor = NSColor(hex: "242932").cgColor; lutCard.layer?.borderColor = NSColor.white.withAlphaComponent(0.09).cgColor; lutCard.layer?.borderWidth = 1; lutCard.layer?.cornerRadius = 9
        let lutHeader = NSStackView(); lutHeader.orientation = .horizontal; lutHeader.alignment = .centerY; lutHeader.spacing = 8
        importLUTButton.target = self; importLUTButton.action = #selector(importCubeLUT); importLUTButton.bezelStyle = .rounded; importLUTButton.font = .systemFont(ofSize: 11, weight: .medium); importLUTButton.contentTintColor = NSColor(hex: "7FA9FF")
        removeLUTButton.target = self; removeLUTButton.action = #selector(removeCubeLUT); removeLUTButton.bezelStyle = .rounded; removeLUTButton.font = .systemFont(ofSize: 11, weight: .medium)
        lutNameLabel.font = .systemFont(ofSize: 12, weight: .semibold); lutNameLabel.textColor = .white; lutNameLabel.lineBreakMode = .byTruncatingMiddle
        lutHeader.addArrangedSubview(lutNameLabel); lutHeader.addArrangedSubview(NSView()); lutHeader.addArrangedSubview(importLUTButton); lutHeader.addArrangedSubview(removeLUTButton)
        lutCard.addArrangedSubview(lutHeader); lutHeader.widthAnchor.constraint(equalTo: lutCard.widthAnchor, constant: -24).isActive = true
        lutDetailLabel.font = .systemFont(ofSize: 10); lutDetailLabel.textColor = NSColor(hex: "A7AFBC"); lutDetailLabel.lineBreakMode = .byTruncatingMiddle
        lutCard.addArrangedSubview(lutDetailLabel); lutDetailLabel.widthAnchor.constraint(equalTo: lutCard.widthAnchor, constant: -24).isActive = true
        let mixRow = NSStackView(); mixRow.orientation = .horizontal; mixRow.alignment = .centerY; mixRow.spacing = 9
        let mixTitle = NSTextField(labelWithString: "LUT MIX"); mixTitle.font = .systemFont(ofSize: 9, weight: .bold); mixTitle.textColor = NSColor(hex: "C0C6D0")
        lutStrength.target = self; lutStrength.action = #selector(lutStrengthChanged); lutStrength.isContinuous = true
        lutPercentLabel.font = .monospacedDigitSystemFont(ofSize: 10, weight: .medium); lutPercentLabel.alignment = .right; lutPercentLabel.textColor = .white
        mixRow.addArrangedSubview(mixTitle); mixRow.addArrangedSubview(lutStrength); mixRow.addArrangedSubview(lutPercentLabel)
        lutStrength.widthAnchor.constraint(greaterThanOrEqualToConstant: 360).isActive = true; lutPercentLabel.widthAnchor.constraint(equalToConstant: 42).isActive = true
        lutCard.addArrangedSubview(mixRow); mixRow.widthAnchor.constraint(equalTo: lutCard.widthAnchor, constant: -24).isActive = true
        document.addArrangedSubview(lutCard); lutCard.widthAnchor.constraint(equalTo: document.widthAnchor).isActive = true
        updateLUTDisplay()

        addHeading("QUICK LOOKS", to: document)
        let looks = NSStackView(); looks.orientation = .horizontal; looks.spacing = 7
        [makeButton("Warm", #selector(warm)), makeButton("Cool", #selector(cool)), makeButton("Cinema", #selector(cinema))].forEach { looks.addArrangedSubview($0) }
        looks.addArrangedSubview(NSView()); document.addArrangedSubview(looks)

        [brightness, contrast, saturation, gamma, temperature, exposure, tint, highlights, shadows, vibrance, hue].forEach { $0.target = self; $0.action = #selector(sliderChanged(_:)); $0.isContinuous = true }
        addHeading("PRIMARY & TONE", to: document)
        let columns = NSStackView(); columns.orientation = .horizontal; columns.alignment = .top; columns.spacing = 18; columns.distribution = .fillEqually
        columns.addArrangedSubview(sliderColumn([("Exposure", exposure), ("Contrast", contrast), ("Brightness", brightness), ("Shadows", shadows), ("Highlights", highlights)]))
        columns.addArrangedSubview(sliderColumn([("Temperature", temperature), ("Tint", tint), ("Saturation", saturation), ("Vibrance", vibrance), ("Gamma curve", gamma), ("Hue", hue)]))
        document.addArrangedSubview(columns); columns.widthAnchor.constraint(equalTo: document.widthAnchor).isActive = true

        let scroll = scrolling(document); root.addArrangedSubview(scroll); scroll.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true
        let actions = NSStackView(); actions.orientation = .horizontal; actions.alignment = .centerY; actions.spacing = 8
        previewButton.target = self; previewButton.action = #selector(revertPreview); previewButton.bezelStyle = .rounded; previewButton.font = .systemFont(ofSize: 11, weight: .medium)
        applyButton.target = self; applyButton.action = #selector(apply); applyButton.bezelStyle = .rounded; applyButton.font = .systemFont(ofSize: 11, weight: .semibold); applyButton.contentTintColor = .systemOrange
        resetButton.target = self; resetButton.action = #selector(reset); resetButton.bezelStyle = .rounded; resetButton.font = .systemFont(ofSize: 11, weight: .medium)
        actions.addArrangedSubview(previewButton)
        actions.addArrangedSubview(applyButton)
        actions.addArrangedSubview(resetButton)
        actions.addArrangedSubview(NSView()); root.addArrangedSubview(actions); actions.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true
        syncReadouts()
    }

    func load(_ values: ColorControlValues, selectionName: String, isEnabled: Bool = true) {
        selectionGeneration += 1
        currentSelectionName = selectionName
        hasVideoSelection = isEnabled
        selectionLabel.stringValue = "Selected: \(selectionName)"
        brightness.doubleValue = values.brightness; contrast.doubleValue = values.contrast; saturation.doubleValue = values.saturation; gamma.doubleValue = values.gamma; temperature.doubleValue = values.temperature
        exposure.doubleValue = values.exposure; tint.doubleValue = values.tint; highlights.doubleValue = values.highlights; shadows.doubleValue = values.shadows; vibrance.doubleValue = values.vibrance; hue.doubleValue = values.hue
        liftPanel.load(values.lift); midtonePanel.load(values.midtones); gainPanel.load(values.gain)
        selectedLUT = values.cubeLUT; lutStrength.doubleValue = values.cubeLUT?.strength ?? 1; updateLUTDisplay()
        bypassButton.state = .off
        let sliders = [brightness, contrast, saturation, gamma, temperature, exposure, tint, highlights, shadows, vibrance, hue, lutStrength]
        sliders.forEach { $0.isEnabled = isEnabled && ($0 !== lutStrength || selectedLUT != nil) }
        [importLUTButton, previewButton, applyButton, resetButton, bypassButton].forEach { $0.isEnabled = isEnabled }
        removeLUTButton.isEnabled = isEnabled && selectedLUT != nil
        liftPanel.alphaValue = isEnabled ? 1 : 0.48; midtonePanel.alphaValue = liftPanel.alphaValue; gainPanel.alphaValue = liftPanel.alphaValue
        syncReadouts()
    }

    func resetWheels() { liftPanel.load(.init()); midtonePanel.load(.init()); gainPanel.load(.init()) }
    func resetLUT() { selectedLUT = nil; lutStrength.doubleValue = 1; updateLUTDisplay() }

    private func values() -> ColorControlValues {
        var values = ColorControlValues(); values.brightness = brightness.doubleValue; values.contrast = contrast.doubleValue; values.saturation = saturation.doubleValue; values.gamma = gamma.doubleValue; values.temperature = temperature.doubleValue
        values.exposure = exposure.doubleValue; values.tint = tint.doubleValue; values.highlights = highlights.doubleValue; values.shadows = shadows.doubleValue; values.vibrance = vibrance.doubleValue; values.hue = hue.doubleValue
        values.lift = liftPanel.value; values.midtones = midtonePanel.value; values.gain = gainPanel.value
        values.cubeLUT = selectedLUT
        return values
    }

    @objc private func importCubeLUT() {
        let panel = NSOpenPanel(); panel.title = "Import 3D .cube LUT"; panel.allowsMultipleSelection = false; panel.canChooseDirectories = false
        panel.directoryURL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        panel.allowedContentTypes = [UTType(filenameExtension: "cube") ?? .data]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let strength = selectedLUT?.strength ?? lutStrength.doubleValue
        let previousLUT = selectedLUT
        let importGeneration = selectionGeneration
        importLUTButton.isEnabled = false; removeLUTButton.isEnabled = false; lutStrength.isEnabled = false
        lutNameLabel.stringValue = "Importing \(url.lastPathComponent)…"; lutNameLabel.textColor = .white
        lutDetailLabel.stringValue = "Validating and preparing the 3D colour table off the main thread."
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = Result { () -> ClipLUTSettings in
                let settings = try ClipLUTSettings(embeddingFileAt: url, strength: strength)
                _ = try CubeLUTCache.shared.lut(for: settings)
                return settings
            }
            DispatchQueue.main.async {
                guard let self else { return }
                // The user may have selected another timeline clip while the LUT
                // was being parsed. Never let an older async result follow the
                // controls onto the newly selected clip.
                guard self.selectionGeneration == importGeneration else { return }
                switch result {
                case .success(let settings):
                    self.selectedLUT = settings
                    self.lutStrength.doubleValue = settings.strength
                    self.updateLUTDisplay()
                    self.controlChanged()
                case .failure(let error):
                    self.selectedLUT = previousLUT
                    self.updateLUTDisplay()
                    NSSound.beep()
                    self.lutNameLabel.stringValue = "LUT could not be imported"
                    self.lutNameLabel.textColor = .systemRed
                    let retained = previousLUT == nil ? "No LUT was changed." : "The previous LUT remains active."
                    self.lutDetailLabel.stringValue = "\(error.localizedDescription)  \(retained)"
                    self.lutDetailLabel.textColor = .systemRed
                }
                self.importLUTButton.isEnabled = self.hasVideoSelection
                self.removeLUTButton.isEnabled = self.hasVideoSelection && self.selectedLUT != nil
                self.lutStrength.isEnabled = self.hasVideoSelection && self.selectedLUT != nil
            }
        }
    }

    @objc private func removeCubeLUT() { resetLUT(); controlChanged() }

    @objc private func lutStrengthChanged() {
        guard var current = selectedLUT else { return }
        current.strength = min(1, max(0, lutStrength.doubleValue)); selectedLUT = current
        updateLUTDisplay(); controlChanged()
    }

    private func updateLUTDisplay() {
        let percent = Int(((selectedLUT?.strength ?? lutStrength.doubleValue) * 100).rounded())
        lutPercentLabel.stringValue = "\(percent)%"
        lutStrength.isEnabled = selectedLUT != nil; removeLUTButton.isEnabled = selectedLUT != nil
        guard let selectedLUT else {
            lutNameLabel.stringValue = "No 3D LUT applied"; lutNameLabel.textColor = .white
            lutDetailLabel.stringValue = "Import a .cube file to add a creative look. LUT data is embedded when you save your project."
            lutDetailLabel.textColor = NSColor(hex: "A7AFBC")
            return
        }
        do {
            let lut = try CubeLUTCache.shared.lut(for: selectedLUT)
            let title = lut.title?.trimmingCharacters(in: .whitespacesAndNewlines)
            lutNameLabel.stringValue = (title?.isEmpty == false ? title! : selectedLUT.fileURL.deletingPathExtension().lastPathComponent)
            lutNameLabel.textColor = .white
            let portability = selectedLUT.embeddedSource == nil ? "Linked to original file" : "Embedded in project save"
            lutDetailLabel.stringValue = "\(selectedLUT.fileURL.lastPathComponent)  •  \(lut.dimension)×\(lut.dimension)×\(lut.dimension)  •  \(portability)"
            lutDetailLabel.textColor = NSColor(hex: "A7AFBC")
        } catch {
            lutNameLabel.stringValue = selectedLUT.fileURL.lastPathComponent; lutNameLabel.textColor = .systemRed
            lutDetailLabel.stringValue = error.localizedDescription; lutDetailLabel.textColor = .systemRed
        }
    }

    @objc private func preview() {
        guard hasVideoSelection else { return }
        onPreview?(bypassButton.state == .on ? ColorControlValues() : values())
    }
    @objc private func apply() {
        guard hasVideoSelection else { return }
        bypassButton.state = .off
        onApply?(values())
    }
    @objc private func revertPreview() {
        guard hasVideoSelection else { return }
        if let saved = onRequestSavedValues?() {
            load(saved, selectionName: currentSelectionName, isEnabled: true)
        }
        onCancelPreview?()
    }
    @objc private func reset() {
        guard hasVideoSelection else { return }
        load(ColorControlValues(), selectionName: currentSelectionName, isEnabled: true)
        onPreview?(values())
    }
    @objc private func bypassChanged() { preview() }
    @objc private func sliderChanged(_ sender: NSSlider) { controlChanged() }
    private func controlChanged() { bypassButton.state = .off; syncReadouts(); preview() }
    @objc private func warm() { temperature.doubleValue = 7800; tint.doubleValue = 12; exposure.doubleValue = 0.08; saturation.doubleValue = 1.08; controlChanged() }
    @objc private func cool() { temperature.doubleValue = 4600; tint.doubleValue = -8; exposure.doubleValue = -0.03; saturation.doubleValue = 0.96; controlChanged() }
    @objc private func cinema() { contrast.doubleValue = 1.18; saturation.doubleValue = 0.88; shadows.doubleValue = 0.18; highlights.doubleValue = 0.16; vibrance.doubleValue = 0.14; controlChanged() }

    private func sliderColumn(_ controls: [(String, NSSlider)]) -> NSStackView {
        let stack = NSStackView(); stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 8
        controls.forEach {
            let controlRow = colorSliderRow($0.0, $0.1)
            stack.addArrangedSubview(controlRow)
            controlRow.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
        return stack
    }
    private func colorSliderRow(_ title: String, _ slider: NSSlider) -> NSStackView {
        let stack = NSStackView(); stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 3
        let label = NSTextField(labelWithString: title.uppercased()); label.font = .systemFont(ofSize: 9, weight: .bold); label.textColor = NSColor(hex: "C0C6D0")
        let readout = NSTextField(labelWithString: "—"); readout.font = .monospacedDigitSystemFont(ofSize: 10, weight: .medium); readout.textColor = NSColor(hex: "DDE2EA"); readout.alignment = .right
        let heading = NSStackView(); heading.orientation = .horizontal; heading.alignment = .centerY; heading.addArrangedSubview(label); heading.addArrangedSubview(NSView()); heading.addArrangedSubview(readout)
        readouts[ObjectIdentifier(slider)] = readout
        stack.addArrangedSubview(heading); stack.addArrangedSubview(slider)
        heading.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        slider.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        return stack
    }

    private func syncReadouts() {
        func set(_ slider: NSSlider, _ text: String) { readouts[ObjectIdentifier(slider)]?.stringValue = text }
        set(exposure, String(format: "%+.2f EV", exposure.doubleValue))
        set(contrast, String(format: "%.2fx", contrast.doubleValue))
        set(brightness, String(format: "%+.2f", brightness.doubleValue))
        set(shadows, String(format: "%+.0f%%", shadows.doubleValue * 100))
        set(highlights, String(format: "%+.0f%%", highlights.doubleValue * 100))
        set(temperature, String(format: "%.0f K", temperature.doubleValue))
        set(tint, String(format: "%+.0f", tint.doubleValue))
        set(saturation, String(format: "%.0f%%", saturation.doubleValue * 100))
        set(vibrance, String(format: "%+.0f%%", vibrance.doubleValue * 100))
        set(gamma, String(format: "%.2f", gamma.doubleValue))
        set(hue, String(format: "%+.0f°", hue.doubleValue))
    }
    private func makeButton(_ title: String, _ action: Selector) -> NSButton { let button = NSButton(title: title, target: self, action: action); button.bezelStyle = .rounded; button.font = .systemFont(ofSize: 11, weight: .medium); return button }
}

final class LegacyEffectsStudioViewController: NSViewController {
    var onPreview: ((EffectControlValues) -> Void)?
    var onApplyTransform: ((EffectControlValues) -> Void)?
    var onApplyEffects: ((EffectControlValues) -> Void)?
    var onKeyframe: ((EffectControlValues, AnimatableProperty, KeyframeInterpolation) -> Void)?
    var onRemoveKeyframe: ((EffectControlValues, AnimatableProperty) -> Void)?
    var onClearKeyframes: ((EffectControlValues, AnimatableProperty) -> Void)?
    var onReset: (() -> Void)?

    private let properties: [AnimatableProperty] = [.positionX, .positionY, .scale, .rotation, .opacity]
    private let selectionLabel = NSTextField(labelWithString: "No video clip selected")
    private let keyframeLabel = NSTextField(wrappingLabelWithString: "No keyframes on this clip yet.")
    private let positionX = NSSlider(value: 0, minValue: -1, maxValue: 1, target: nil, action: nil)
    private let positionY = NSSlider(value: 0, minValue: -1, maxValue: 1, target: nil, action: nil)
    private let scale = NSSlider(value: 1, minValue: 0.25, maxValue: 3, target: nil, action: nil)
    private let rotation = NSSlider(value: 0, minValue: -180, maxValue: 180, target: nil, action: nil)
    private let opacity = NSSlider(value: 1, minValue: 0, maxValue: 1, target: nil, action: nil)
    private let blur = NSSlider(value: 0, minValue: 0, maxValue: 20, target: nil, action: nil)
    private let sharpen = NSSlider(value: 0, minValue: 0, maxValue: 4, target: nil, action: nil)
    private let vignette = NSSlider(value: 0, minValue: 0, maxValue: 1.5, target: nil, action: nil)
    private let monochrome = NSSlider(value: 0, minValue: 0, maxValue: 1, target: nil, action: nil)
    private let sepia = NSSlider(value: 0, minValue: 0, maxValue: 1, target: nil, action: nil)
    private let propertyPicker = NSPopUpButton()
    private let curvePicker = NSPopUpButton()

    override func loadView() {
        view = NSView(); view.wantsLayer = true; view.layer?.backgroundColor = NSColor(hex: "1C2027").cgColor
        let root = NSStackView(); root.orientation = .vertical; root.alignment = .width; root.spacing = 10; root.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(root)
        NSLayoutConstraint.activate([root.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16), root.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16), root.topAnchor.constraint(equalTo: view.topAnchor, constant: 16), root.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -16)])
        let title = NSTextField(labelWithString: "EFFECTS & KEYFRAMES"); title.font = .systemFont(ofSize: 15, weight: .bold); title.textColor = .white; root.addArrangedSubview(title)
        selectionLabel.font = .systemFont(ofSize: 11, weight: .medium); selectionLabel.textColor = .secondaryLabelColor; selectionLabel.lineBreakMode = .byTruncatingMiddle; root.addArrangedSubview(selectionLabel)

        let stack = NSStackView(); stack.orientation = .vertical; stack.alignment = .width; stack.spacing = 9; stack.translatesAutoresizingMaskIntoConstraints = false
        addHeading("TRANSFORM", to: stack)
        [positionX, positionY, scale, rotation, opacity, blur, sharpen, vignette, monochrome, sepia].forEach { $0.target = self; $0.action = #selector(preview) }
        stack.addArrangedSubview(row("Position X", positionX)); stack.addArrangedSubview(row("Position Y", positionY)); stack.addArrangedSubview(row("Scale", scale)); stack.addArrangedSubview(row("Rotation", rotation)); stack.addArrangedSubview(row("Opacity", opacity))
        let transform = makeButton("Apply transform to selected", #selector(applyTransform)); transform.contentTintColor = .systemBlue; stack.addArrangedSubview(transform)
        addHeading("KEYFRAMES", to: stack)
        properties.forEach { propertyPicker.addItem(withTitle: $0.title) }; stack.addArrangedSubview(propertyPicker)
        KeyframeInterpolation.editorChoices.forEach { curvePicker.addItem(withTitle: $0.title) }; stack.addArrangedSubview(curvePicker)
        let add = makeButton("♦ Add / update at playhead", #selector(addKeyframe)); add.contentTintColor = .systemOrange; stack.addArrangedSubview(add)
        let keyActions = NSStackView(); keyActions.orientation = .horizontal; keyActions.spacing = 6; keyActions.addArrangedSubview(makeButton("Remove here", #selector(removeKeyframe))); keyActions.addArrangedSubview(makeButton("Clear property", #selector(clearKeyframes))); stack.addArrangedSubview(keyActions)
        keyframeLabel.font = .systemFont(ofSize: 10); keyframeLabel.textColor = .secondaryLabelColor; stack.addArrangedSubview(keyframeLabel)
        addHeading("LOOKS & EFFECTS", to: stack)
        stack.addArrangedSubview(row("Blur", blur)); stack.addArrangedSubview(row("Sharpen", sharpen)); stack.addArrangedSubview(row("Vignette", vignette)); stack.addArrangedSubview(row("Monochrome mix", monochrome)); stack.addArrangedSubview(row("Sepia mix", sepia))
        let apply = makeButton("Apply effects to selected", #selector(applyEffects)); apply.contentTintColor = .systemPurple; stack.addArrangedSubview(apply)
        let looks = NSStackView(); looks.orientation = .horizontal; looks.spacing = 6; looks.addArrangedSubview(makeButton("B&W", #selector(blackAndWhite))); looks.addArrangedSubview(makeButton("Soft glow", #selector(softGlow))); looks.addArrangedSubview(makeButton("Vintage", #selector(vintage))); stack.addArrangedSubview(looks)
        let scroll = scrolling(stack); root.addArrangedSubview(scroll)
        let actions = NSStackView(); actions.orientation = .horizontal; actions.spacing = 8; actions.addArrangedSubview(makeButton("Preview", #selector(preview))); actions.addArrangedSubview(makeButton("Reset selected", #selector(reset))); root.addArrangedSubview(actions)
    }
    func load(_ values: EffectControlValues, selectionName: String, property: AnimatableProperty, interpolation: KeyframeInterpolation, keyframeText: String) {
        selectionLabel.stringValue = "Selected: \(selectionName)"; keyframeLabel.stringValue = keyframeText
        positionX.doubleValue = values.transform.positionX; positionY.doubleValue = values.transform.positionY; scale.doubleValue = values.transform.scale; rotation.doubleValue = values.transform.rotation; opacity.doubleValue = values.transform.opacity
        blur.doubleValue = values.effects.blurRadius; sharpen.doubleValue = values.effects.sharpenAmount; vignette.doubleValue = values.effects.vignetteIntensity; monochrome.doubleValue = values.effects.monochromeAmount; sepia.doubleValue = values.effects.sepiaAmount
        propertyPicker.selectItem(at: properties.firstIndex(of: property) ?? 0)
        curvePicker.selectItem(at: KeyframeInterpolation.editorChoices.firstIndex(of: interpolation) ?? 0)
    }
    private func values() -> EffectControlValues {
        var values = EffectControlValues(); values.transform.positionX = positionX.doubleValue; values.transform.positionY = positionY.doubleValue; values.transform.scale = scale.doubleValue; values.transform.rotation = rotation.doubleValue; values.transform.opacity = opacity.doubleValue
        values.effects.blurRadius = blur.doubleValue; values.effects.sharpenAmount = sharpen.doubleValue; values.effects.vignetteIntensity = vignette.doubleValue; values.effects.monochromeAmount = monochrome.doubleValue; values.effects.sepiaAmount = sepia.doubleValue
        return values
    }
    private var selectedProperty: AnimatableProperty { properties[properties.indices.contains(propertyPicker.indexOfSelectedItem) ? propertyPicker.indexOfSelectedItem : 0] }
    private var selectedCurve: KeyframeInterpolation { let choices = KeyframeInterpolation.editorChoices; return choices[choices.indices.contains(curvePicker.indexOfSelectedItem) ? curvePicker.indexOfSelectedItem : 0] }
    @objc private func preview() { onPreview?(values()) }
    @objc private func applyTransform() { onApplyTransform?(values()) }
    @objc private func applyEffects() { onApplyEffects?(values()) }
    @objc private func addKeyframe() { onKeyframe?(values(), selectedProperty, selectedCurve); keyframeLabel.stringValue = "Keyframe updated at the timeline playhead." }
    @objc private func removeKeyframe() { onRemoveKeyframe?(values(), selectedProperty); keyframeLabel.stringValue = "Removed keyframe at the timeline playhead." }
    @objc private func clearKeyframes() { onClearKeyframes?(values(), selectedProperty); keyframeLabel.stringValue = "Cleared \(selectedProperty.title) keyframes." }
    @objc private func reset() { let fresh = EffectControlValues(); load(fresh, selectionName: selectionLabel.stringValue.replacingOccurrences(of: "Selected: ", with: ""), property: selectedProperty, interpolation: selectedCurve, keyframeText: "Effects and transform keyframes reset."); onReset?() }
    @objc private func blackAndWhite() { monochrome.doubleValue = 1; preview() }
    @objc private func softGlow() { blur.doubleValue = 0.8; vignette.doubleValue = 0.25; preview() }
    @objc private func vintage() { sepia.doubleValue = 0.55; vignette.doubleValue = 0.48; preview() }
    private func makeButton(_ title: String, _ action: Selector) -> NSButton { let button = NSButton(title: title, target: self, action: action); button.bezelStyle = .rounded; button.font = .systemFont(ofSize: 11, weight: .medium); return button }
}

private func scrolling(_ document: NSView) -> NSScrollView {
    let scroll = NSScrollView(); scroll.drawsBackground = false; scroll.hasVerticalScroller = true; scroll.autohidesScrollers = true; scroll.documentView = document
    NSLayoutConstraint.activate([
        document.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
        document.trailingAnchor.constraint(equalTo: scroll.contentView.trailingAnchor),
        document.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
        document.bottomAnchor.constraint(greaterThanOrEqualTo: scroll.contentView.bottomAnchor),
        document.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor)
    ])
    return scroll
}
private func addHeading(_ text: String, to stack: NSStackView) {
    let label = NSTextField(labelWithString: text); label.font = .systemFont(ofSize: 10, weight: .bold); label.textColor = NSColor(hex: "7FA9FF"); stack.addArrangedSubview(label)
}
private func row(_ title: String, _ slider: NSSlider) -> NSStackView {
    let stack = NSStackView(); stack.orientation = .vertical; stack.alignment = .width; stack.spacing = 3
    let label = NSTextField(labelWithString: title.uppercased()); label.font = .systemFont(ofSize: 9, weight: .bold); label.textColor = .secondaryLabelColor
    stack.addArrangedSubview(label); stack.addArrangedSubview(slider); return stack
}

final class MediaRowButton: NSButton, NSDraggingSource {
    private let index: Int; private weak var controller: EditorController?
    init(asset: MediaAsset, index: Int, controller: EditorController) { self.index = index; self.controller = controller; super.init(frame: .zero); title = "\(asset.kind == .audio ? "♫" : "▶")  \(asset.name)"; toolTip = "Click to preview. Drag to a timeline track."; target = self; action = #selector(choose); bezelStyle = .texturedRounded; alignment = .left; font = .systemFont(ofSize: 11); heightAnchor.constraint(equalToConstant: 34).isActive = true }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    @objc private func choose() { controller?.selectAsset(at: index) }
    override func mouseDragged(with event: NSEvent) { let item = NSPasteboardItem(); item.setString(String(index), forType: .netVistaAsset); let drag = NSDraggingItem(pasteboardWriter: item); drag.setDraggingFrame(bounds, contents: snapshot()); beginDraggingSession(with: [drag], event: event, source: self) }
    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { .copy }
    private func snapshot() -> NSImage { let image = NSImage(size: bounds.size); image.lockFocus(); draw(bounds); image.unlockFocus(); return image }
}


enum ExportService {
    static func export(_ clips: [TimelineClip], to output: URL) -> String {
        let videoClips = clips.filter { $0.kind == .video }.sorted { $0.track == $1.track ? $0.timelineStart < $1.timelineStart : $0.track < $1.track }
        let audioClips = clips.filter { $0.kind == .audio }.sorted { $0.timelineStart < $1.timelineStart }
        let ordered = videoClips + audioClips
        var arguments = ["ffmpeg", "-y"]; var filters: [String] = []
        let totalDuration = ordered.map { $0.timelineStart + ($0.outPoint > $0.inPoint ? $0.outPoint - $0.inPoint : 6) }.max() ?? 6
        for (i, clip) in ordered.enumerated() {
            arguments += ["-ss", String(clip.inPoint), "-i", clip.url.path]
            let duration = clip.outPoint > clip.inPoint ? "=duration=\(clip.outPoint - clip.inPoint)" : ""
            if clip.kind == .video {
                let exposureAdjustedBrightness = clip.brightness + clip.colorExtras.exposure * 0.12
                var chain = "trim\(duration),setpts=PTS-STARTPTS+\(clip.timelineStart)/TB,scale=1280:720:force_original_aspect_ratio=decrease,pad=1280:720:(ow-iw)/2:(oh-ih)/2,eq=brightness=\(exposureAdjustedBrightness):contrast=\(clip.contrast):saturation=\(clip.saturation):gamma=\(clip.gamma),colortemperature=temperature=\(clip.temperature)"
                if abs(clip.colorExtras.hue) > 0.001 { chain += ",hue=h=\(clip.colorExtras.hue)" }
                if abs(clip.colorExtras.vibrance) > 0.001 { chain += ",vibrance=intensity=\(clip.colorExtras.vibrance)" }
                for effect in ClipEffects.normalizedOrder(clip.effects.effectOrder) {
                    switch effect {
                    case .monochrome:
                        if clip.effects.monochromeAmount > 0.001 { chain += ",hue=s=\(max(0, 1 - clip.effects.monochromeAmount))" }
                    case .sepia:
                        if clip.effects.sepiaAmount > 0.001 {
                            let amount = min(1, max(0, clip.effects.sepiaAmount))
                            chain += ",colorchannelmixer=rr=\(1 - 0.607 * amount):rg=\(0.769 * amount):rb=\(0.189 * amount):gr=\(0.349 * amount):gg=\(1 - 0.314 * amount):gb=\(0.168 * amount):br=\(0.272 * amount):bg=\(0.534 * amount):bb=\(1 - 0.869 * amount)"
                        }
                    case .blur:
                        if clip.effects.blurRadius > 0.001 { chain += ",gblur=sigma=\(clip.effects.blurRadius)" }
                    case .sharpen:
                        if clip.effects.sharpenAmount > 0.001 { chain += ",unsharp=5:5:\(min(4, clip.effects.sharpenAmount))" }
                    case .vignette:
                        if clip.effects.vignetteIntensity > 0.001 { chain += ",vignette=angle=\(max(0.25, 1.5 - clip.effects.vignetteIntensity))" }
                    }
                }
                let scale = min(3, max(0.25, clip.transform.scale))
                if abs(scale - 1) > 0.001 { chain += ",scale=trunc(iw*\(scale)/2)*2:trunc(ih*\(scale)/2)*2" }
                if abs(clip.transform.rotation) > 0.001 { chain += ",rotate=\(clip.transform.rotation)*PI/180:ow=rotw(iw):oh=roth(ih):c=black" }
                if clip.transform.opacity < 0.999 { chain += ",format=rgba,colorchannelmixer=aa=\(max(0, clip.transform.opacity))" }
                filters.append("[\(i):v]\(chain)[v\(i)]")
            } else {
                filters.append("[\(i):a]atrim\(duration),asetpts=PTS-STARTPTS+\(clip.timelineStart)/TB,volume=\(clip.volume)[a\(i)]")
            }
        }
        filters.append("color=c=black:s=1280x720:d=\(totalDuration)[base]")
        var canvas = "[base]"
        for i in videoClips.indices {
            let clip = videoClips[i]
            let next = i == videoClips.count - 1 ? "[v]" : "[layer\(i)]"
            let x = "(W-w)/2+\(clip.transform.positionX * 640)"
            let y = "(H-h)/2+\(clip.transform.positionY * 360)"
            filters.append("\(canvas)[v\(i)]overlay=x='\(x)':y='\(y)':eof_action=pass\(next)")
            canvas = next
        }
        if videoClips.isEmpty { filters.append("[base]null[v]") }
        filters.append("anullsrc=r=48000:cl=stereo:d=\(totalDuration)[silence]")
        let audioInputs = "[silence]" + audioClips.indices.map { "[a\(videoClips.count + $0)]" }.joined()
        filters.append("\(audioInputs)amix=inputs=\(audioClips.count + 1):duration=longest[a]")
        arguments += ["-filter_complex", filters.joined(separator: ";"), "-map", "[v]", "-map", "[a]", "-c:v", "libx264", "-c:a", "aac", "-movflags", "+faststart", output.path]
        let process = Process(); process.executableURL = URL(fileURLWithPath: "/usr/bin/env"); process.arguments = arguments
        do { try process.run(); process.waitUntilExit(); return process.terminationStatus == 0 ? "Export complete: \(output.lastPathComponent)" : "Export failed. Check FFmpeg and ensure clips include audio." } catch { return "Export failed. Install FFmpeg with: brew install ffmpeg" }
    }
}

extension NSColor { convenience init(hex: String) { let value = Int(hex, radix: 16) ?? 0; self.init(red: CGFloat((value >> 16) & 255) / 255, green: CGFloat((value >> 8) & 255) / 255, blue: CGFloat(value & 255) / 255, alpha: 1) } }


final class AppDelegate: NSObject, NSApplicationDelegate {
    private let account = StudioAccount()
    private var accountWindow: StudioAccountWindow?
    private let updater = AppUpdateCoordinator()
    private var updateMenuItem: NSMenuItem?
    private var window: NSWindow?
    private var editor: EditorController?
    private var videoWindow: NSWindow?
    private var photoEditor: PhotoEditorViewController?
    private var photoWindow: NSWindow?
    private var gameEditors: [GameEditorViewController] = []
    private var gameWindows: [NSWindow] = []
    private var gameRunner: GameRunnerWindowController?
    private var modelEditors: [ModelingEditorController] = []
    private var modelWindows: [NSWindow] = []
    private var autoClicker: AutoClickerViewController?
    private var autoClickerWindow: NSWindow?
    private var welcome: WelcomeViewController?
    private var pendingOpenURLs: [URL] = []
    func applicationDidFinishLaunching(_ notification: Notification) {
        installMainMenu()
        if let iconURL = Bundle.main.url(forResource: "NetVistaStudio", withExtension: "icns"),
           let icon = NSImage(contentsOf: iconURL) {
            NSApp.applicationIconImage = icon
        }
        do { try ModManager.shared.prepare() }
        catch {
            let alert = NSAlert(error: error)
            alert.messageText = "Mods are unavailable"
            alert.runModal()
        }
        let visibleSize = NSScreen.main?.visibleFrame.size ?? NSSize(width:1320,height:980)
        let homeSize = NSSize(width:min(1240,max(900,visibleSize.width-80)),height:min(880,max(600,visibleSize.height-100)))
        let window = NSWindow(contentRect: NSRect(origin:.zero,size:homeSize), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        self.window = window
        window.title = "Welcome to NetVista Studio"
        window.minSize = NSSize(width: 900, height: 600)
        window.isReleasedWhenClosed = false
        let welcome = WelcomeViewController()
        welcome.onCheckForUpdates = { [weak self] in self?.updater.check() }
        welcome.onOpenAccount = { [weak self] in self?.showAccount() }
        welcome.onOpenVideoEditor = { [weak self] in self?.showVideoEditor() }
        welcome.onOpenPhotoEditor = { [weak self] in self?.showPhotoEditor() }
        welcome.onOpenGameMaker = { [weak self] in self?.chooseGameType() }
        welcome.onOpenGameRunner = { [weak self] in self?.showGameRunner() }
        welcome.onOpen3DEditor = { [weak self] in self?.showModelEditor() }
        welcome.onOpenAutoClicker = { [weak self] in self?.showAutoClicker() }
        welcome.onOpenProject = { [weak self] url in
            guard let self else { return }
            self.handleOpenURLs([url])
        }
        self.welcome = welcome
        window.contentViewController = welcome
        window.center(); window.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true)
        if !pendingOpenURLs.isEmpty {
            handleOpenURLs(pendingOpenURLs)
            pendingOpenURLs.removeAll()
        }
        configureUpdates()
        restoreAfterUpdate()
        updater.start()
        account.onChange = { [weak self] in
            guard let self else { return }
            self.welcome?.setAccountState(self.account.session != nil ? "Account" : "Sign in", detail: self.account.status)
            self.accountWindow?.refresh()
        }
        account.onInvalidated = { [weak self] in self?.showAccount() }
        account.start(asynchronously:true)
        if account.session == nil { showAccount() }
    }

    private func installMainMenu() {
        let main = NSMenu()

        let appItem = NSMenuItem()
        let appMenu = NSMenu(title: "NetVista Studio")
        appItem.submenu = appMenu
        appMenu.addItem(withTitle: "About NetVista Studio", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        let accountItem = appMenu.addItem(withTitle: "Your NetVista Account…", action: #selector(showAccount), keyEquivalent: "")
        accountItem.target = self
        let updateItem = appMenu.addItem(withTitle:"Check for Updates…",action:#selector(checkForUpdatesFromMenu),keyEquivalent:"")
        updateItem.target = self; updateMenuItem = updateItem
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Hide NetVista Studio", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let hideOthers = appMenu.addItem(withTitle: "Hide Others", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        hideOthers.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(withTitle: "Show All", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit NetVista Studio", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        main.addItem(appItem)

        let studioItem = NSMenuItem()
        let studioMenu = NSMenu(title: "Studio")
        studioItem.submenu = studioMenu
        let homeItem = studioMenu.addItem(withTitle: "Studio Home", action: #selector(showStudioHomeFromMenu), keyEquivalent: "0")
        homeItem.target = self
        studioMenu.addItem(.separator())
        let videoItem = studioMenu.addItem(withTitle: "Video Editor", action: #selector(showVideoEditorFromMenu), keyEquivalent: "1")
        videoItem.target = self
        let photoItem = studioMenu.addItem(withTitle: "Photo Editor", action: #selector(showPhotoEditorFromMenu), keyEquivalent: "2")
        photoItem.target = self
        let gameItem = studioMenu.addItem(withTitle: "Game Maker…", action: #selector(chooseGameType), keyEquivalent: "3")
        gameItem.target = self
        let runnerItem = studioMenu.addItem(withTitle: "Game Runner", action: #selector(showGameRunner), keyEquivalent: "6")
        runnerItem.target = self
        let modelItem = studioMenu.addItem(withTitle:"3D Editor",action:#selector(showModelEditorFromMenu),keyEquivalent:"4")
        modelItem.target = self
        let clickerItem = studioMenu.addItem(withTitle:"Auto Clicker",action:#selector(showAutoClicker),keyEquivalent:"5")
        clickerItem.target = self
        main.addItem(studioItem)

        let windowItem = NSMenuItem()
        let windowMenu = NSMenu(title: "Window")
        windowItem.submenu = windowMenu
        windowMenu.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenu.addItem(withTitle: "Zoom", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        windowMenu.addItem(.separator())
        let effectsItem = windowMenu.addItem(withTitle: "Video Effects", action: #selector(showVideoEffectsFromMenu), keyEquivalent: "e")
        effectsItem.target = self; effectsItem.keyEquivalentModifierMask = [.command, .option]
        let colourItem = windowMenu.addItem(withTitle: "Video Colour", action: #selector(showVideoColourFromMenu), keyEquivalent: "c")
        colourItem.target = self; colourItem.keyEquivalentModifierMask = [.command, .option]
        let sceneItem = windowMenu.addItem(withTitle: "Video 3D Scene", action: #selector(showVideoSceneFromMenu), keyEquivalent: "")
        sceneItem.target = self
        let together = windowMenu.addItem(withTitle: "Open Effects & Colour Together", action: #selector(showVideoToolsTogetherFromMenu), keyEquivalent: "")
        together.target = self
        let arrange = windowMenu.addItem(withTitle: "Arrange Video Tool Windows", action: #selector(arrangeVideoToolsFromMenu), keyEquivalent: "")
        arrange.target = self
        windowMenu.addItem(.separator())
        windowMenu.addItem(withTitle: "Bring All to Front", action: #selector(NSApplication.arrangeInFront(_:)), keyEquivalent: "")
        main.addItem(windowItem)
        NSApp.windowsMenu = windowMenu
        NSApp.mainMenu = main
    }

    @objc private func showStudioHomeFromMenu() { showStudioHome() }
    @objc private func showVideoEditorFromMenu() { _ = showVideoEditor() }
    @objc private func showVideoEffectsFromMenu() { showVideoEditor().showVideoEffectsWindow() }
    @objc private func showVideoColourFromMenu() { showVideoEditor().showVideoColourWindow() }
    @objc private func showVideoSceneFromMenu() { showVideoEditor().showVideoSceneWindow() }
    @objc private func showVideoToolsTogetherFromMenu() { showVideoEditor().showVideoToolWindowsTogether() }
    @objc private func arrangeVideoToolsFromMenu() { showVideoEditor().arrangeVideoToolWindows() }
    @objc private func showPhotoEditorFromMenu() { _ = showPhotoEditor() }
    @objc private func showModelEditorFromMenu() { showModelEditor() }
    @objc private func showGameRunner() {
        if gameRunner == nil { gameRunner = GameRunnerWindowController() }
        gameRunner?.present()
    }
    @objc private func checkForUpdatesFromMenu() { updater.check() }
    @objc private func showAccount() {
        if accountWindow == nil { accountWindow = StudioAccountWindow(account: account) }
        accountWindow?.present()
    }
    func applicationDidBecomeActive(_ notification: Notification) { account.checkIfDue() }
    func application(_ application: NSApplication, open urls: [URL]) {
        if window != nil { handleOpenURLs(urls) }
        else { pendingOpenURLs.append(contentsOf: urls) }
    }

    private func handleOpenURLs(_ urls: [URL]) {
        for url in urls where url.pathExtension.lowercased() == "netvistamodel" {
            if let existing = modelEditors.first(where: { $0.projectURL?.standardizedFileURL == url.standardizedFileURL }) { existing.view.window?.makeKeyAndOrderFront(nil); continue }
            do { showModelEditor(try ModelingDocument.open(url),url:url); NSDocumentController.shared.noteNewRecentDocumentURL(url) }
            catch { NSAlert(error:error).runModal() }
        }
        for url in urls where url.pathExtension.lowercased() == "netvistagame" {
            if let existing = gameEditors.first(where: { $0.projectURL?.standardizedFileURL == url.standardizedFileURL }) {
                existing.view.window?.makeKeyAndOrderFront(nil); continue
            }
            do {
                showGameEditor(try GameProject.open(url), url: url)
                NSDocumentController.shared.noteNewRecentDocumentURL(url)
            } catch { NSAlert(error: error).runModal() }
        }
        let photoProjects = urls.filter(PhotoEditorViewController.supportsPhotoProject)
        let photos = urls.filter(PhotoEditorViewController.supportsImage)
        let editorFiles = urls.filter { !["netvistagame","netvistamodel"].contains($0.pathExtension.lowercased()) && !PhotoEditorViewController.supportsImage($0) && !PhotoEditorViewController.supportsPhotoProject($0) }
        if !photoProjects.isEmpty {
            let photoEditor = showPhotoEditor()
            photoProjects.forEach { photoEditor.openPhotoProject($0) }
        }
        if !photos.isEmpty { showPhotoEditor().openImages(photos) }
        if !editorFiles.isEmpty { route(editorFiles, to: showVideoEditor()) }
    }

    private func showModelEditor(_ document: ModelingDocument = ModelingDocument(), url:URL? = nil) {
        let controller = ModelingEditorController(document:document,url:url)
        let modelWindow = NSWindow(contentRect:NSRect(x:0,y:0,width:1280,height:840),styleMask:[.titled,.closable,.miniaturizable,.resizable],backing:.buffered,defer:false)
        modelWindow.contentMinSize = NSSize(width:1050,height:680); modelWindow.isReleasedWhenClosed = false; modelWindow.contentViewController = controller
        controller.onShowStudioHome = { [weak self] in self?.showStudioHome() }
        controller.onClose = { [weak self, weak controller, weak modelWindow] in self?.modelEditors.removeAll { $0 === controller }; self?.modelWindows.removeAll { $0 === modelWindow } }
        modelEditors.append(controller); modelWindows.append(modelWindow); modelWindow.center(); modelWindow.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps:true)
    }
    @objc private func showAutoClicker() {
        if let window = autoClickerWindow { window.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps:true); return }
        let controller = AutoClickerViewController()
        let window = NSWindow(contentRect:NSRect(x:0,y:0,width:920,height:830),styleMask:[.titled,.closable,.miniaturizable,.resizable],backing:.buffered,defer:false)
        window.contentMinSize = NSSize(width:820,height:620); window.isReleasedWhenClosed = false; window.contentViewController = controller
        controller.onShowStudioHome = { [weak self] in self?.showStudioHome() }
        autoClicker = controller; autoClickerWindow = window
        window.center(); window.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps:true)
    }
    @objc private func chooseGameType() {
        let alert = NSAlert()
        alert.messageText = "What kind of game do you want to make?"
        alert.informativeText = "Start from scratch, or open a playable two-level adventure with editable movement, pickups, dialogue and exits. Either choice opens a new game in its own window."
        let template = NSPopUpButton(frame:NSRect(x:0,y:0,width:340,height:30),pullsDown:false)
        template.addItems(withTitles:["Empty game","Starter Adventure · Mosswood Signal"])
        template.setAccessibilityLabel("Game template")
        alert.accessoryView = template
        alert.addButton(withTitle: "2D Game"); alert.addButton(withTitle: "3D Game"); alert.addButton(withTitle: "Cancel")
        alert.buttons[2].keyEquivalent = "\u{1b}"
        let completion: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard response == .alertFirstButtonReturn || response == .alertSecondButtonReturn else { return }
            let dimension: GameDimension = response == .alertFirstButtonReturn ? .twoD : .threeD
            if template.indexOfSelectedItem == 1 { self?.showStarterAdventure(dimension) }
            else { self?.showGameEditor(.starter(dimension)) }
        }
        if let host = NSApp.keyWindow ?? window { alert.beginSheetModal(for: host, completionHandler: completion) }
        else { completion(alert.runModal()) }
    }
    private func showStarterAdventure(_ dimension: GameDimension) {
        do { showGameEditor(try GameStarterAdventure.make(dimension)) }
        catch {
            let alert = NSAlert(error:error)
            if let host = NSApp.keyWindow ?? window { alert.beginSheetModal(for:host) }
            else { alert.runModal() }
        }
    }
    private func showGameEditor(_ project: GameProject, url: URL? = nil) {
        let controller = GameEditorViewController(project: project, url: url)
        let gameWindow = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1280, height: 840), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        gameWindow.contentMinSize = NSSize(width: 1100, height: 680)
        gameWindow.isReleasedWhenClosed = false; gameWindow.contentViewController = controller
        controller.onShowStudioHome = { [weak self] in self?.showStudioHome() }
        controller.onOpenStarterAdventure = { [weak self, dimension = project.dimension] in self?.showStarterAdventure(dimension) }
        controller.onClose = { [weak self, weak controller, weak gameWindow] in
            self?.gameEditors.removeAll { $0 === controller }; self?.gameWindows.removeAll { $0 === gameWindow }
        }
        gameEditors.append(controller); gameWindows.append(gameWindow)
        gameWindow.center(); gameWindow.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true)
    }

    @discardableResult
    private func showPhotoEditor() -> PhotoEditorViewController {
        if let photoEditor {
            photoWindow?.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return photoEditor
        }
        let controller = PhotoEditorViewController()
        let photoWindow = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1320, height: 820),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        photoWindow.title = "Photos NetVistaStudio"
        // The docked Properties and Layers panels need this much content height to
        // remain usable without AppKit breaking their constraints during resize.
        photoWindow.contentMinSize = NSSize(width: 980, height: 640)
        photoWindow.isReleasedWhenClosed = false
        photoWindow.contentViewController = controller
        photoWindow.center()
        self.photoEditor = controller
        self.photoWindow = photoWindow
        controller.onShowStudioHome = { [weak self] in self?.showStudioHome() }
        photoWindow.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        return controller
    }
    @discardableResult
    private func showVideoEditor() -> EditorController {
        if let editor {
            videoWindow?.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return editor
        }
        let controller = EditorController()
        let videoWindow = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1_420, height: 860),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        videoWindow.title = "NetVista Studio — Video Editor"
        videoWindow.minSize = NSSize(width: 1_000, height: 650)
        videoWindow.isReleasedWhenClosed = false
        videoWindow.contentViewController = controller
        videoWindow.center()
        controller.onShowStudioHome = { [weak self] in self?.showStudioHome() }
        self.editor = controller
        controller.onCheckForUpdates = { [weak self] in self?.updater.check() }
        self.videoWindow = videoWindow
        videoWindow.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        return controller
    }

    private func showStudioHome() {
        autoClicker?.cancelRun()
        welcome?.refreshRecentProjects()
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
    private func route(_ urls: [URL], to editor: EditorController) {
        for url in urls {
            switch url.pathExtension.lowercased() {
            case "netvistastudio", "swiftediter":
                editor.openProject(at: url)
            case "netvistascene", "swiftscene":
                editor.openScene(at: url)
            case "netvistamod":
                editor.installModPackages([url])
            default:
                editor.addMedia([url], addToTimeline: true)
            }
        }
    }
    private func configureUpdates() {
        updater.hostWindow = { [weak self] in NSApp.keyWindow ?? self?.window }
        updater.onStateChanged = { [weak self] title, enabled in
            self?.welcome?.setUpdateState(title,enabled:enabled)
            self?.editor?.setUpdateState(title,enabled:enabled)
            self?.updateMenuItem?.isEnabled = enabled
        }
        updater.canRestart = { [weak self] in
            if self?.modelEditors.isEmpty == false { return "Close your 3D Editor windows before updating. You will be asked to save your models." }
            return self?.editor?.updateRestartBlocker ?? self?.photoEditor?.updateRestartBlocker ?? (self?.gameEditors.isEmpty == false ? "Close your Game Maker windows before updating. You will be asked to save your game files." : nil)
        }
        updater.prepareRecovery = { [weak self] in
            guard let self else { throw NetVistaUpdateError.invalidResponse }
            // Commit any currently edited text field before serializing.
            for window in [self.videoWindow,self.photoWindow] { window?.makeFirstResponder(nil) }
            var recovery = NetVistaUpdateRecovery(id:UUID())
            try FileManager.default.createDirectory(at:recovery.directory,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
            if let editor = self.editor {
                try editor.writeUpdateRecovery(to:recovery.videoURL); recovery.video = true
            }
            if let photo = try self.photoEditor?.writeUpdateRecovery(to:recovery.photoURL) {
                recovery.photo = true; recovery.photoOriginalURL = photo.0; recovery.photoName = photo.1
            }
            try recovery.write()
            return recovery.manifestURL
        }
    }
    private func restoreAfterUpdate() {
        let args = CommandLine.arguments
        func argument(_ key: String) -> URL? {
            guard let index = args.firstIndex(of:key), args.indices.contains(index+1) else { return nil }
            return URL(fileURLWithPath:args[index+1]).standardizedFileURL
        }
        do {
            var plan: NetVistaInstallPlan?
            if let planURL = argument("--netvista-update-job") {
                let loaded = try JSONDecoder().decode(NetVistaInstallPlan.self,from:Data(contentsOf:planURL))
                try loaded.validatePaths()
                guard loaded.planURL == planURL,
                      loaded.target.path == Bundle.main.bundleURL.standardizedFileURL.resolvingSymlinksInPath().path,
                      loaded.expectedTag == Bundle.main.object(forInfoDictionaryKey:"NetVistaReleaseTag") as? String else { throw NetVistaUpdateError.invalidResponse }
                plan = loaded
            }
            if let manifest = plan?.recoveryManifest ?? argument("--netvista-update-recovery") {
                let recovery = try NetVistaUpdateRecovery.load(manifest)
                if recovery.video {
                    guard showVideoEditor().openProject(at:recovery.videoURL,recordRecent:false) else {
                        throw NetVistaUpdateError.unsafePackage("Your video recovery copy remains at \(recovery.videoURL.path).")
                    }
                }
                if recovery.photo {
                    try showPhotoEditor().restoreUpdateRecovery(from:recovery.photoURL,originalURL:recovery.photoOriginalURL,name:recovery.photoName ?? "Untitled Photo")
                }
            }
            // Only confirm after the new process and its project windows initialize.
            if let plan { try plan.id.uuidString.write(to:plan.receipt,atomically:true,encoding:.utf8) }
        } catch {
            let alert = NSAlert(); alert.messageText = "Could not restore the update session"
            alert.informativeText = error.localizedDescription; alert.addButton(withTitle:"OK")
            alert.runModal()
        }
    }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        // Stop synthetic input before any updater/save confirmation is shown.
        autoClicker?.cancelRun()
        guard updater.mayQuit() else { return .terminateCancel }
        for game in gameEditors where !game.confirmClose() { return .terminateCancel }
        for model in modelEditors where !model.confirmClose() { return .terminateCancel }
        return .terminateNow
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

#if !NETVISTA_STUDIO_TESTING
@main
private enum NetVistaStudioApplication {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.regular)
        withExtendedLifetime(delegate) { app.run() }
    }
}
#endif
