//
//  EditSession.swift
//  Luma
//
//  The live state behind the adjustment editor: one base image, one recipe
//  (global adjustments plus masked layers), and a preview that keeps up
//  with a finger on a slider.
//
//  Renders are coalesced rather than queued — while a slider is moving the
//  only frame worth producing is the latest one, so a drag that outruns the
//  GPU drops the frames in between instead of falling further behind.
//

import SwiftUI
import CoreImage
import Photos
import UIKit
import os

private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "com.blainemiller.Luma", category: "EditSession")

@MainActor
final class EditSession: ObservableObject {

    /// Long edge the on-screen preview renders at. Big enough that detail
    /// adjustments are honest, small enough to stay interactive.
    static let previewLongEdge: CGFloat = 1600

    @Published private(set) var preview: UIImage
    @Published private(set) var original: UIImage

    /// The whole edit.
    @Published var recipe: LumaRecipe {
        didSet { if recipe != oldValue { scheduleRender() } }
    }
    /// Which retouch spot the handles are attached to. `nil` while none is
    /// selected, which is also how a fresh tap places a new one.
    @Published var selectedSpotID: UUID?
    /// Which layer the sliders are editing. `nil` means the global recipe.
    @Published var selectedLayerID: UUID? {
        didSet { if selectedLayerID != oldValue && isShowingMask { scheduleRender() } }
    }
    /// Whether the preview is showing the untouched photo. It lives on the
    /// session rather than in the editor's own state because the control that
    /// toggles it is not always inside the editor: in the app it is a
    /// navigation-bar button, and in the Photos extension — which has no
    /// navigation bar of its own — it sits beside undo and redo.
    @Published var isComparing = false
    /// Shows the selected layer's mask as a red wash over the preview.
    @Published var isShowingMask = false {
        didSet { if isShowingMask != oldValue { scheduleRender() } }
    }
    /// 0…100. Scales the whole recipe toward "no edit".
    @Published var intensity: Float {
        didSet { if intensity != oldValue { scheduleRender() } }
    }
    @Published private(set) var isRendering = false
    @Published private(set) var isSolving = false
    @Published private(set) var isStraightening = false
    @Published var straightenFailure: String?
    /// While the crop tool is open the preview is rendered *un*cropped, so
    /// what is being cropped away stays visible behind the handles.
    @Published var isCropping = false {
        didSet { if isCropping != oldValue { scheduleRender() } }
    }
    /// The photo reframed but not graded — what the compare toggle shows, so
    /// flipping to "original" does not also jump back to the uncropped frame.
    @Published private(set) var comparison: UIImage
    /// Why the last style match produced nothing, when it did.
    @Published var matchFailure: String?
    /// Name of the style the current recipe was fitted from, when there is one.
    @Published var styleTitle: String?
    @Published var styleIdentifier: String?

    private var baseImage: CIImage?
    private let renderer = LumaRenderer.shared
    /// Vision masks are expensive and depend only on the photo, so one cache
    /// serves every frame of this editing session.
    private var maskCache = MaskCache()
    /// Bumped when the photo underneath is replaced, so a render that started
    /// on the old one cannot put its "before" image back afterwards.
    private var sourceGeneration = 0
    private let renderQueue = DispatchQueue(label: "com.blainemiller.Luma.preview", qos: .userInitiated)
    /// Bumped on every request; a finished render that is not the newest is
    /// thrown away rather than shown.
    private var renderGeneration = 0
    private var renderInFlight = false
    private var pendingRender = false
    private var lastComparisonGeometry: LumaGeometry?

    /// The recipe as rendered — everything scaled by the intensity control.
    var effectiveRecipe: LumaRecipe {
        recipe.scaled(by: intensity / 100)
    }

    /// Width ÷ height of the photo the crop sits in, after any quarter turns.
    var sourceAspect: CGFloat {
        let size = original.size
        guard size.width > 0, size.height > 0 else { return 1 }
        let turned = recipe.geometry.quarterTurns % 2 == 1
        return turned ? size.height / size.width : size.width / size.height
    }

    var payload: LumaEditPayload {
        LumaEditPayload(recipe: recipe,
                        styleIdentifier: styleIdentifier,
                        styleTitle: styleTitle,
                        intensity: intensity)
    }

    /// True when the edit on screen differs from `opening` — the payload the
    /// editor was opened with, nil for a photo with no Luma edit on it.
    ///
    /// This is the Photos extension's cancel-confirmation test: warn about
    /// losing work only when there is work to lose. The recipe and the
    /// intensity are the edit; style links alone are not.
    func hasUnsavedChanges(since opening: LumaEditPayload?) -> Bool {
        let current = payload
        return current.recipe != (opening?.recipe ?? .identity)
            || current.intensity != (opening?.intensity ?? 100)
    }

    /// Never fails. A photo Core Image cannot open still produces a session
    /// so the editor can say so on screen — an editor that silently presents
    /// nothing is the worst of the three outcomes, and it is exactly what a
    /// failable initializer produced in the Photos extension.
    init(image: UIImage,
         recipe: LumaRecipe = .identity,
         intensity: Float = 100,
         styleIdentifier: String? = nil,
         styleTitle: String? = nil) {
        let scaled = image.scaleImage(toLongEdge: EditSession.previewLongEdge) ?? image.fixOrientation()
        self.baseImage = LumaImageLoader.ciImage(from: scaled)
        self.original = scaled
        self.preview = scaled
        self.comparison = scaled
        self.recipe = recipe
        self.intensity = intensity
        self.styleIdentifier = styleIdentifier
        self.styleTitle = styleTitle
        if baseImage == nil {
            logger.error("Core Image could not open this photo; the editor will show it as unavailable")
        } else if !recipe.isIdentity {
            scheduleRender()
        }
    }

    convenience init(image: UIImage,
                     adjustments: LumaAdjustments,
                     intensity: Float = 100,
                     styleIdentifier: String? = nil,
                     styleTitle: String? = nil) {
        self.init(image: image,
                  recipe: LumaRecipe(base: adjustments),
                  intensity: intensity,
                  styleIdentifier: styleIdentifier,
                  styleTitle: styleTitle)
    }

    /// False when the photo could not be opened for rendering.
    var canRender: Bool { baseImage != nil }

    // MARK: - What the sliders are editing

    var selectedLayerIndex: Int? {
        guard let selectedLayerID else { return nil }
        return recipe.layers.firstIndex { $0.id == selectedLayerID }
    }

    var selectedLayer: MaskedLayer? {
        selectedLayerIndex.map { recipe.layers[$0] }
    }

    /// The adjustments the sliders are bound to: the selected layer's, or
    /// the global ones when nothing is selected. Routing through one
    /// property is what lets the whole control panel stay unaware of masks.
    var adjustments: LumaAdjustments {
        get { selectedLayer?.adjustments ?? recipe.base }
        set {
            if let index = selectedLayerIndex {
                recipe.layers[index].adjustments = newValue
            } else {
                recipe.base = newValue
            }
        }
    }

    /// The selected layer's mask, for the mask controls.
    var selectedMask: LumaMask {
        get { selectedLayer?.mask ?? LumaMask(kind: .linearGradient) }
        set {
            guard let index = selectedLayerIndex else { return }
            recipe.layers[index].mask = newValue
        }
    }

    var selectedLayerOpacity: Float {
        get { selectedLayer?.opacity ?? 1 }
        set {
            guard let index = selectedLayerIndex else { return }
            recipe.layers[index].opacity = newValue
        }
    }

    // MARK: - Layers

    @discardableResult
    func addLayer(kind: MaskKind) -> UUID {
        let layer = MaskedLayer(mask: LumaMask(kind: kind))
        commit {
            recipe.layers.append(layer)
            selectedLayerID = layer.id
        }
        return layer.id
    }

    func removeLayer(_ id: UUID) {
        commit {
            recipe.layers.removeAll { $0.id == id }
            if selectedLayerID == id { selectedLayerID = nil }
        }
    }

    func setLayerEnabled(_ id: UUID, _ isEnabled: Bool) {
        guard let index = recipe.layers.firstIndex(where: { $0.id == id }) else { return }
        commit { recipe.layers[index].isEnabled = isEnabled }
    }

    /// Layers composite in order, so moving one changes the result — a
    /// darkening pass under a warming pass is not the same edit as the
    /// reverse.
    func moveLayer(_ id: UUID, by offset: Int) {
        guard let index = recipe.layers.firstIndex(where: { $0.id == id }) else { return }
        let destination = index + offset
        guard recipe.layers.indices.contains(destination) else { return }
        commit {
            recipe.layers.swapAt(index, destination)
        }
    }

    func canMoveLayer(_ id: UUID, by offset: Int) -> Bool {
        guard let index = recipe.layers.firstIndex(where: { $0.id == id }) else { return false }
        return recipe.layers.indices.contains(index + offset)
    }

    @discardableResult
    func duplicateLayer(_ id: UUID) -> UUID? {
        guard let index = recipe.layers.firstIndex(where: { $0.id == id }) else { return nil }
        var copy = recipe.layers[index]
        copy.id = UUID()
        copy.name = (copy.name ?? copy.mask.kind.localizedName) + " " + String(localized: "copy")
        commit {
            recipe.layers.insert(copy, at: index + 1)
            selectedLayerID = copy.id
        }
        return copy.id
    }

    func renameLayer(_ id: UUID, to name: String) {
        guard let index = recipe.layers.firstIndex(where: { $0.id == id }) else { return }
        commit { recipe.layers[index].name = name.isEmpty ? nil : name }
    }

    // MARK: - Retouch

    /// Whether the edit differs from what the compare toggle shows.
    ///
    /// Reframing is deliberately excluded: the comparison image is rendered
    /// with the geometry already applied, so a crop-only edit has nothing
    /// to flip between.
    var hasVisibleEdit: Bool {
        !recipe.base.isIdentity || !recipe.activeLayers.isEmpty || !recipe.activeRetouch.isEmpty
    }

    var selectedSpotIndex: Int? {
        guard let selectedSpotID else { return nil }
        return recipe.retouch.firstIndex { $0.id == selectedSpotID }
    }

    var selectedSpot: HealSpot? {
        selectedSpotIndex.map { recipe.retouch[$0] }
    }

    /// Places a spot, with its source picked automatically.
    ///
    /// The search runs against the reframed *original* rather than the
    /// preview: the grade is applied after retouching, so matching graded
    /// pixels would be answering the wrong question — and a heavy grade can
    /// flatten exactly the contrast the search reads.
    @discardableResult
    func addSpot(at point: NormalizedPoint, radius: Float = 0.04) -> UUID {
        let offset = HealRenderer.bestSourceOffset(for: point, radius: radius, in: comparison)
        let spot = HealSpot(center: point, radius: radius, sourceOffset: offset)
        commit {
            recipe.retouch.append(spot)
            selectedSpotID = spot.id
        }
        return spot.id
    }

    func removeSpot(_ id: UUID) {
        commit {
            recipe.retouch.removeAll { $0.id == id }
            if selectedSpotID == id { selectedSpotID = nil }
        }
    }

    func clearRetouch() {
        commit {
            recipe.retouch.removeAll()
            selectedSpotID = nil
        }
    }

    /// Re-runs the source search for a spot the user has moved or resized.
    func restoreAutomaticSource(for id: UUID) {
        guard let index = recipe.retouch.firstIndex(where: { $0.id == id }) else { return }
        let spot = recipe.retouch[index]
        let offset = HealRenderer.bestSourceOffset(for: spot.center, radius: spot.radius, in: comparison)
        commit { recipe.retouch[index].sourceOffset = offset }
    }

    // MARK: - Rendering

    /// Swaps the photo underneath the edit, keeping every parameter.
    ///
    /// For a picture that comes back from Ari's Photo Studio with something
    /// removed: what returns is pixels, and the recipe is parameters, so the
    /// grade, the masks and the retouch spots all carry on over the new
    /// frame. Masks are recomputed — a subject mask found on the old frame
    /// may include the thing that is now gone.
    func replaceSource(_ image: UIImage) {
        let scaled = image.scaleImage(toLongEdge: EditSession.previewLongEdge) ?? image.fixOrientation()
        guard let base = LumaImageLoader.ciImage(from: scaled) else {
            logger.error("Core Image could not open the returned photo; keeping the one being edited")
            return
        }
        sourceGeneration += 1
        baseImage = base
        maskCache = MaskCache()
        original = scaled
        comparison = scaled
        preview = scaled
        lastComparisonGeometry = nil
        scheduleRender()
    }

    private func scheduleRender() {
        guard baseImage != nil else { return }
        renderGeneration += 1
        guard !renderInFlight else {
            pendingRender = true
            return
        }
        startRender()
    }

    private func startRender() {
        guard let base = baseImage else { return }
        renderInFlight = true
        pendingRender = false
        isRendering = true
        let generation = renderGeneration
        var recipe = effectiveRecipe
        if isCropping {
            // Open the crop so the handles have something to move over.
            recipe.geometry.setCropRect(CGRect(x: 0, y: 0, width: 1, height: 1))
        }
        let overlayLayer = isShowingMask ? selectedLayer : nil
        let renderer = self.renderer
        let cache = maskCache
        let comparisonGeometry = recipe.geometry
        let needsComparison = comparisonGeometry != lastComparisonGeometry
        let scale = original.scale
        let source = sourceGeneration

        renderQueue.async { [weak self] in
            let output: CGImage?
            if let overlayLayer {
                let image = renderer.maskVisualization(recipe, layer: overlayLayer, on: base, masks: cache)
                output = renderer.cgImage(LumaRecipe.identity, from: image)
            } else {
                output = renderer.cgImage(recipe, from: base, masks: cache)
            }
            // The "before" image is the photo reframed but ungraded, so the
            // compare toggle changes the grade and nothing else.
            let comparison = needsComparison
                ? renderer.cgImage(LumaRecipe(geometry: comparisonGeometry), from: base)
                : nil

            Task { @MainActor in
                guard let self else { return }
                self.renderInFlight = false
                if generation == self.renderGeneration, let output {
                    self.preview = UIImage(cgImage: output, scale: scale, orientation: .up)
                }
                if let comparison, source == self.sourceGeneration {
                    self.comparison = UIImage(cgImage: comparison, scale: scale, orientation: .up)
                    self.lastComparisonGeometry = comparisonGeometry
                }
                if self.pendingRender || generation != self.renderGeneration {
                    self.startRender()
                } else {
                    self.isRendering = false
                }
            }
        }
    }

    // MARK: - Undo / redo

    /// Everything one undo step restores.
    struct Snapshot: Equatable {
        var recipe: LumaRecipe
        var intensity: Float
        var styleIdentifier: String?
        var styleTitle: String?
        var selectedLayerID: UUID?
        var selectedSpotID: UUID?
    }

    /// Deep enough to cover a working session, bounded so a long edit cannot
    /// grow without limit.
    private static let historyDepth = 60

    @Published private(set) var canUndo = false
    @Published private(set) var canRedo = false

    private var undoStack: [Snapshot] = []
    private var redoStack: [Snapshot] = []
    /// The state a continuous gesture started from. A slider drag emits
    /// dozens of values; undo should step over the whole drag, not unwind it
    /// one frame at a time.
    private var interactionStart: Snapshot?

    var snapshot: Snapshot {
        Snapshot(recipe: recipe,
                 intensity: intensity,
                 styleIdentifier: styleIdentifier,
                 styleTitle: styleTitle,
                 selectedLayerID: selectedLayerID,
                 selectedSpotID: selectedSpotID)
    }

    private func restore(_ snapshot: Snapshot) {
        styleIdentifier = snapshot.styleIdentifier
        styleTitle = snapshot.styleTitle
        intensity = snapshot.intensity
        selectedLayerID = snapshot.selectedLayerID
        selectedSpotID = snapshot.selectedSpotID
        recipe = snapshot.recipe
    }

    private func pushUndo(_ snapshot: Snapshot) {
        undoStack.append(snapshot)
        if undoStack.count > Self.historyDepth { undoStack.removeFirst() }
        redoStack.removeAll()
        refreshHistoryFlags()
    }

    private func refreshHistoryFlags() {
        canUndo = !undoStack.isEmpty
        canRedo = !redoStack.isEmpty
    }

    /// Call when a continuous gesture starts (a slider grab, a curve drag).
    func beginInteraction() {
        guard interactionStart == nil else { return }
        interactionStart = snapshot
    }

    /// Call when it ends. Records one step if anything actually moved.
    func endInteraction() {
        defer { interactionStart = nil }
        guard let start = interactionStart, start != snapshot else { return }
        pushUndo(start)
    }

    /// Wraps a discrete change (a reset, a style match) as one undo step.
    func commit(_ change: () -> Void) {
        let before = snapshot
        change()
        guard before != snapshot else { return }
        pushUndo(before)
    }

    func undo() {
        guard let previous = undoStack.popLast() else { return }
        redoStack.append(snapshot)
        restore(previous)
        refreshHistoryFlags()
    }

    func redo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(snapshot)
        restore(next)
        refreshHistoryFlags()
    }

    // MARK: - Editing operations

    func reset(_ slider: LumaAdjustments.Slider) {
        commit { adjustments[keyPath: slider.keyPath] = 0 }
    }

    /// Resets what the sliders are currently pointed at: the selected
    /// layer's adjustments, or — with nothing selected — the whole edit.
    func resetAll() {
        commit {
            if selectedLayerIndex != nil {
                adjustments = .identity
            } else {
                recipe = .identity
                intensity = 100
                styleTitle = nil
                styleIdentifier = nil
            }
        }
    }

    /// Fits a fresh recipe from a style photo. Runs off the main actor: a
    /// solve renders the photo a hundred-odd times at thumbnail size.
    ///
    /// The global fit replaces the base adjustments and leaves any masked
    /// layers alone, so a local correction survives trying a different look
    /// underneath it.
    func matchStyle(_ style: UIImage, identifier: String?, title: String?) {
        solve(style: style, region: nil) { [weak self] solved in
            guard let self, let solved else { return }
            self.commit {
                self.styleIdentifier = identifier
                self.styleTitle = title
                self.recipe.base = solved
            }
        }
    }

    /// Fits a style **into the selected mask**.
    ///
    /// For a mask that describes content, the same mask is applied to the
    /// style photo too, so the fit is region against region — your subject
    /// against their subject, your shadows against their shadows. The base
    /// recipe and the other layers are untouched.
    func matchStyleInSelectedLayer(_ style: UIImage, title: String?) {
        guard let index = selectedLayerIndex else { return }
        let region = recipe.layers[index].mask
        let layerID = recipe.layers[index].id
        solve(style: style, region: region) { [weak self] solved in
            guard let self else { return }
            guard let solved else {
                self.matchFailure = String(localized: "There wasn't enough of this mask to match a style against — try a larger area, or a mask that finds something in this photo.")
                return
            }
            guard let current = self.recipe.layers.firstIndex(where: { $0.id == layerID }) else { return }
            self.commit {
                self.recipe.layers[current].adjustments = solved
                if self.recipe.layers[current].name == nil, let title {
                    self.recipe.layers[current].name = title
                }
            }
        }
    }

    private func solve(style: UIImage,
                       region: LumaMask?,
                       completion: @escaping (LumaAdjustments?) -> Void) {
        guard !isSolving else { return }
        isSolving = true
        matchFailure = nil
        let source = original
        Task.detached(priority: .userInitiated) {
            let solved = StyleSolver.solve(reference: style, target: source, region: region)
            await MainActor.run { [weak self] in
                completion(solved)
                self?.isSolving = false
            }
        }
    }

    // MARK: - Presets, clipboard and auto enhance

    @Published private(set) var isEnhancing = false

    /// Opens the photo up on its own terms.
    ///
    /// Replaces the global sliders and leaves the curves, the mixer and any
    /// masks alone — an automatic pass should not overwrite the expressive
    /// decisions someone has already made.
    func autoEnhance() {
        guard !isEnhancing else { return }
        isEnhancing = true
        let source = original
        Task.detached(priority: .userInitiated) {
            let enhanced = StyleSolver.autoEnhance(for: source)
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.isEnhancing = false
                guard let enhanced else { return }
                self.commit {
                    self.styleIdentifier = nil
                    self.styleTitle = nil
                    self.intensity = 100
                    self.recipe.base = enhanced
                }
            }
        }
    }

    /// Copies everything except the framing.
    ///
    /// A crop belongs to the photo it was drawn on; pasting one onto a
    /// differently-shaped picture is never what was meant.
    func copyRecipe() {
        var travelling = recipe
        travelling.geometry = LumaGeometry()
        RecipeClipboard.copy(travelling)
        // `canPaste` reads the clipboard file, which SwiftUI cannot observe:
        // without this, Paste stayed disabled after Copy until something
        // else happened to redraw the editor.
        objectWillChange.send()
    }

    func pasteRecipe() {
        guard let pasted = RecipeClipboard.paste() else { return }
        apply(pasted)
    }

    var canPaste: Bool { RecipeClipboard.hasContent }

    @discardableResult
    func saveAsPreset(named name: String) -> LumaPreset? {
        var travelling = recipe
        travelling.geometry = LumaGeometry()
        return PresetStore.save(name: name, recipe: travelling)
    }

    func applyPreset(_ preset: LumaPreset) {
        apply(preset.recipe)
        styleTitle = preset.name
    }

    /// Takes on another recipe, keeping this photo's own framing.
    private func apply(_ incoming: LumaRecipe) {
        commit {
            let framing = recipe.geometry
            recipe = incoming
            recipe.geometry = framing
            intensity = 100
            styleIdentifier = nil
            styleTitle = nil
        }
    }

    /// Levels the photo from the horizon Vision can find in it.
    func autoStraighten() {
        guard !isStraightening else { return }
        isStraightening = true
        straightenFailure = nil
        let source = original
        Task.detached(priority: .userInitiated) {
            let angle = AutoStraighten.angle(for: source)
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.isStraightening = false
                guard let angle else {
                    self.straightenFailure = String(localized: "Luma couldn't find a horizon in this photo to level against. Use the slider to straighten it by hand.")
                    return
                }
                self.commit { self.recipe.geometry.straighten = angle }
            }
        }
    }

    /// Renders at full resolution for export or clipboard use.
    func renderFullResolution(from image: UIImage) -> UIImage? {
        renderer.render(effectiveRecipe, on: image, masks: MaskCache())
    }
}
