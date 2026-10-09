//
//  PhotoStyle.swift
//  Luma
//
//  Created by Blaine Miller on 1/26/25.
//

import UIKit
import SwiftUI
import Photos
import Combine
import os

private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "com.blainemiller.Luma", category: "PhotoStyle")

/// App Store screenshot automation, gated entirely behind a launch argument so
/// it is inert in normal/shipped use. When `-LumaScreenshotMode` is passed, the
/// app uses bundled sample content instead of the real Photo Library (so no
/// permission prompt fires and no personal photos appear), and
/// `-LumaScreenshotScene` selects which screen to land on.
enum ScreenshotMode {
    /// The UI tests' launch mode (DEBUG only) drives the same scenes, so it
    /// implies this one.
    static let isActive = ProcessInfo.processInfo.arguments.contains("-LumaScreenshotMode")
        || UITestMode.isActive
    static var scene: String {
        let args = ProcessInfo.processInfo.arguments
        if let i = args.firstIndex(of: "-LumaScreenshotScene"), i + 1 < args.count { return args[i + 1] }
        return "welcome"
    }

    /// Chrome-only scenes that are not the editor.
    static var isGuideScene: Bool { scene == "guide" }
    /// Culling, over a burst the app makes for itself — see
    /// ``CullingModel/analyzeSampleBurst()``.
    static var isCullingScene: Bool { scene == "culling" }
    static var isSettingsScene: Bool { scene == "settings" }

    /// The editor scenes, and the section each one opens on.
    ///
    /// Every scene shows a *real* edit — the sliders below the photo are the
    /// ones that produced the picture above them. A screenshot assembled from
    /// a posed recipe and an unrelated render would be a lie about the app,
    /// and the whole point of the gated mode is that it drives the shipping
    /// code path.
    static var editorSection: AdjustmentsEditorContent.Section? {
        switch scene {
        case "adjust":  return .light
        case "curves":  return .curves
        case "masks":   return .masks
        case "subject": return .masks
        case "crop":    return .crop
        case "retouch": return .retouch
        default:        return nil
        }
    }

    /// The photo an editor scene opens on — chosen so each scene's tool has
    /// something real to do. The cliff shot is looking up at something tall,
    /// which is what perspective correction is for, and its hard sky/rock
    /// split is what a gradient mask is for.
    static var editorImage: UIImage? {
        switch scene {
        case "adjust":  return UIImage(named: "edit-4")   // a nebula, where a develop is the whole picture
        // The matched result, not the raw frame. Luma's own auto match turns
        // this exposure into the pink and purple it is famous for; opening on
        // the raw file meant the curve scene showed a flat green sky and an
        // hour of hand-tuning tint could not get it there, because the look
        // is a style match and not a white balance.
        case "curves":  return UIImage(named: "developed-1") ?? UIImage(named: "edit-1")
        case "masks":   return UIImage(named: "edit-3")   // a hard sky/rock split for a gradient mask
        case "subject": return UIImage(named: "edit-7")   // two people against a canyon, for Vision to cut out
        case "crop":    return UIImage(named: "edit-2")   // a horizon, which is what straightening is for
        case "retouch": return UIImage(named: "edit-6")   // a portrait, which is what healing is for
        default:        return UIImage(named: "edit-5")
        }
    }

    /// A worked edit for each scene, so the sliders are somewhere
    /// interesting rather than all at zero.
    static var editorRecipe: LumaRecipe {
        var base = LumaAdjustments()
        base.exposure = 0.12
        base.contrast = 0.2
        base.highlights = -0.35
        base.shadows = 0.28
        base.vibrance = 0.24
        base.warmth = 0.1

        // A night sky needs developing, not nudging. Left on the daylight
        // recipe the astro scenes showed a nearly black rectangle — true to
        // the raw file and useless as a picture of what Luma does with one.
        // The two are developed differently because they are different
        // subjects: a nebula is a small bright thing on black, and the Milky
        // Way is a broad faint band over a landscape that turns lurid the
        // moment saturation is used to do a job that belongs to exposure.
        if scene == "adjust" {
            base.exposure = 1.15
            base.brilliance = 0.45
            base.highlights = -0.1
            base.shadows = 0.3
            base.contrast = 0.4
            base.blackPoint = 0.42
            base.whitePoint = 0.15
            base.vibrance = 0.35
            base.saturation = 0.1
            base.warmth = 0
            base.definition = 0.35
            base.sharpness = 0.3
            base.noiseReduction = 0.5
        } else if scene == "curves" {
            // Gentle, because the picture arrives developed. The curve is the
            // subject of this scene; the sliders are only there to show the
            // match landed somewhere real.
            base.exposure = 0.05
            base.brilliance = 0.12
            base.highlights = -0.1
            base.shadows = 0.12
            base.contrast = 0.1
            base.blackPoint = 0.06
            base.whitePoint = 0.04
            base.vibrance = 0.1
            base.saturation = 0
            base.warmth = 0
            base.tint = 0
            base.definition = 0.12
            base.sharpness = 0.1
            base.noiseReduction = 0.15
        }

        switch scene {
        case "masks":
            // A gradient and a range mask, both of which mean something on a
            // landscape. A Subject mask here would be a segmentation with no
            // subject to find — a screenshot of the feature failing.
            var sky = MaskedLayer(mask: LumaMask(kind: .linearGradient))
            sky.name = String(localized: "Sky")
            sky.adjustments.exposure = -0.3
            sky.adjustments.saturation = 0.25
            var shadows = MaskedLayer(mask: LumaMask(kind: .luminanceRange))
            shadows.name = String(localized: "Rock Face")
            shadows.adjustments.brilliance = 0.35
            shadows.adjustments.sharpness = 0.3
            return LumaRecipe(base: base, layers: [sky, shadows])
        case "subject":
            // What the landscape scene deliberately cannot show. Vision finds
            // the pair at the railing; the mask is the cut-out, and the two
            // layers are the thing people actually do with it — lift the
            // subject, hold everything behind it back.
            var people = MaskedLayer(mask: LumaMask(kind: .subject))
            people.name = String(localized: "Subject")
            people.adjustments.exposure = 0.35
            people.adjustments.brilliance = 0.3
            people.adjustments.sharpness = 0.35
            var behind = MaskedLayer(mask: LumaMask(kind: .background))
            behind.name = String(localized: "Background")
            behind.adjustments.exposure = -0.22
            behind.adjustments.saturation = -0.12
            return LumaRecipe(base: base, layers: [people, behind])
        case "crop":
            var geometry = LumaGeometry()
            geometry.straighten = -2.5
            geometry.verticalPerspective = 0.35
            return LumaRecipe(geometry: geometry, base: base)
        case "retouch":
            return LumaRecipe(base: base, retouch: [
                HealSpot(center: NormalizedPoint(x: 0.42, y: 0.34), radius: 0.035),
                HealSpot(center: NormalizedPoint(x: 0.56, y: 0.47), radius: 0.028)
            ])
        case "curves":
            var curved = base
            // A gentle S: blacks lifted a touch, midtones spread.
            curved.curves.master = ToneCurvePoints(values: [0.04, 0.2, 0.5, 0.8, 0.97])
            return LumaRecipe(base: curved)
        default:
            return LumaRecipe(base: base)
        }
    }
}

struct PhotoStyle: Identifiable, Equatable, Hashable {
    var id: UUID = UUID()
    var assetId: String?
    var refId: String?
    var ref: UIImage?
    var edit: UIImage?
    var developed: UIImage?
    /// The fitted recipe — the thing that makes this an edit the user can
    /// keep tuning rather than a finished picture. `developed` is just this
    /// rendered at `intensity`.
    var recipe: LumaRecipe = .identity
    var intensity: Float = 70.0
    var cantRef: Bool = false
    var cantDevelop: Bool = false
    /// True while the card's existing recipe is being rendered again (a new
    /// intensity, an editor Done, a picture back from Ari). Such a card has
    /// no developed image for a moment, and must not be taken for a new one.
    var isRerendering: Bool = false
    /// True once the solver has produced a recipe for this photo.
    var isDeveloped: Bool { developed != nil }
    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }
}

// ViewModel
class PhotoStyleModel: ObservableObject {
    @Published var results = [PhotoStyle]()
    @Published var selectedId: UUID?
    /// True once at least one card is the person's own saved work, rather
    /// than a bundled sample standing in for it. The welcome wall pads with
    /// samples, so "the wall has cards" no longer means "there is something
    /// to reopen".
    @Published var hasRealWork = false
    /// True while previous edits are being read from the library, so the
    /// welcome screen can wait instead of flashing its empty state at
    /// someone who has plenty of work.
    @Published var isLoading = false
    private var cancellable: AnyCancellable?
    private(set) var isProcessing = false

    /// Where `processItems` gets a card's full-size original. The library in
    /// the app; tests supply fixtures.
    var originalProvider: (PhotoStyle) -> UIImage? = PhotoStyleModel.libraryOriginal
    /// The style library `processItems` auto-matches against.
    var styleLibraryProvider: () -> [String: UIImage] = {
        ImageManager.loadImagesFromDisk(folderName: "refs", maxWidth: CGFloat(256))
    }

    static func libraryOriginal(_ style: PhotoStyle) -> UIImage? {
        PhotoLibraryManager.shared.fetchOriginal(for: PhotoLibraryManager.shared.asset(id: style.assetId ?? "") ?? PHAsset())
    }
    
//    init(_ processable: Bool = true) {
//        if processable {
//            // Subscribe to changes in 'items' only if not already processing
//            cancellable = $results.sink { [weak self] _ in
//                self?.processItems()
//            }
//        }
//    }
    
    func getUnprocessed() -> [PhotoStyle] {
        // A card being re-rendered has its recipe already: matching it again
        // would replace the person's edits with a fresh solve.
        return self.results.filter { !$0.isRerendering
            && (($0.ref == nil && !$0.cantRef) || ($0.developed == nil && !$0.cantDevelop)) }
    }
    
    func processItems() {
        guard !isProcessing else { return }
        let unprocessedEdits: [PhotoStyle] = getUnprocessed()
        if unprocessedEdits.isEmpty { return }
        self.updateProcessing(true)
        let serialQueue = DispatchQueue(label: "com.luma.PhotoStyleModel.processingQueue")
        let refImages = styleLibraryProvider()
        let originalProvider = self.originalProvider
        for (index, result) in unprocessedEdits.enumerated() {
            serialQueue.async { [weak self] in
                autoreleasepool { [weak self] in
                    logger.debug("Processing item")
                    guard let edit = originalProvider(result) else {
                        if index == unprocessedEdits.count - 1 {
                            self?.updateProcessing(false)
                        }
                        return
                    }
                    ImageManager.saveImagesToDisk([result.id.uuidString:edit], folderName: "edits")
                    var targetRefId: String? = result.refId
                    var targetRef: UIImage? = result.ref
                    if result.ref == nil {
                        let match = ImageMatcher().findBestMatch(editImage: edit.scaleImage(toWidth: 256) ?? edit, styleImages: refImages)
                        targetRefId = match.0
                        targetRef = match.1
                    }
                    if let refImage = targetRef {
                        self?.updateRef(id: result.id, newRef: refImage, refId: targetRefId)
                        // Fit the look as adjustments, then render them. The
                        // solve runs on a downscaled copy — style is a global
                        // property, and a full-resolution fit would cost
                        // seconds for an identical answer.
                        let solveSource = edit.scaleImage(toLongEdge: 512) ?? edit
                        let recipe = LumaRecipe(base: StyleSolver.solve(reference: refImage, target: solveSource))
                        if let developed = LumaRenderer.shared.render(recipe.scaled(by: result.intensity / 100), on: edit, masks: MaskCache()) {
                            ImageManager.saveImagesToDisk([result.id.uuidString:developed], folderName: "developed")
                            self?.updateDeveloped(id: result.id,
                                                  newDeveloped: developed.scaleImage(toWidth: 640),
                                                  recipe: recipe)
                        } else {
                            self?.updateDeveloped(id: result.id, newDeveloped: nil, cantDevelop: true)
                        }
                    } else {
                        self?.updateRef(id:  result.id, newRef: nil, cantRef: true)
                    }
                    
                    
                    if index == unprocessedEdits.count - 1 {
                        self?.updateProcessing(false)
                    }
                }
            }
        }
    }
    
    
    /// Bundled sample cards. The default mix includes two unfinished cards
    /// per cycle (one still developing, one still looking for a style), which
    /// is what the editor's "Developing 12 of 18" scene is about.
    /// `developedOnly` leaves them out: the welcome wall shows previous work,
    /// and previous work is finished — in screenshot mode the unfinished
    /// cards drew as rows of spinning gears on a tall iPad or Mac window.
    public static func placeholder(developedOnly: Bool = false) -> PhotoStyleModel {
        let model = PhotoStyleModel()
        for _ in 0..<3 {
            for i in 0..<4 {
                model.results.append(PhotoStyle(ref: UIImage(named: "refs-" + String(i+1)), edit: UIImage(named: "edit-" + String(i+1)), developed: UIImage(named: "developed-" + String(i+1))))
            }
            guard !developedOnly else { continue }
            model.results.append(PhotoStyle(ref: UIImage(named: "refs-5"), edit: UIImage(named: "edit-5")))
            model.results.append(PhotoStyle(edit: UIImage(named: "edit-6")))
        }
        return model
    }
    /// The welcome wall's minimum: fewer real edits than this and the gaps
    /// are filled with finished samples.
    private static let wallMinimum = 6

    /// The welcome wall when there is nothing of the person's own to show:
    /// finished samples only, built synchronously from bundled images, so the
    /// first frame is already a complete wall.
    public static func sampleWall() -> PhotoStyleModel {
        placeholder(developedOnly: true)
    }

    /// The library can be read without prompting: access was already given.
    /// Anything else — not yet asked, denied, restricted — means the library
    /// stays untouched, because a fetch before the person has decided is
    /// either a surprise permission prompt or an empty answer.
    private static var libraryReadable: Bool {
        switch PhotoLibraryManager.readWriteAuthorizationStatus {
        case .authorized, .limited: return true
        default: return false
        }
    }

    /// A card the wall can show as finished work: every picture present.
    /// Anything less drew as a spinning gear or magnifying glass that never
    /// resolves, because nothing processes the welcome wall's cards.
    private static func isComplete(_ style: PhotoStyle) -> Bool {
        style.edit != nil && style.ref != nil && style.developed != nil
    }

    public static func previousEdits(_ limited: Bool = true) ->  PhotoStyleModel {
        // Screenshot automation: use bundled samples, never touch the Photo
        // Library (avoids the permission prompt and any personal photos).
        if UITestMode.showsEmptyWall {
            return PhotoStyleModel()
        }
        if ScreenshotMode.isActive {
            let model = sampleWall()
            model.hasRealWork = true
            return model
        }
        guard libraryReadable else {
            // The welcome wall is decoration and can stand on samples; the
            // full list of previous edits has nothing to show.
            return limited ? sampleWall() : PhotoStyleModel()
        }
        let model = PhotoStyleModel()
        model.loadPreviousEdits(limited: limited)
        return model
    }

    /// The welcome wall was built from samples because the library could not
    /// be read yet; once access has been given, show the person's own work.
    func reloadWallIfLibraryBecameReadable() {
        guard !ScreenshotMode.isActive, !hasRealWork, !isLoading,
              PhotoStyleModel.libraryReadable else { return }
        loadPreviousEdits(limited: true)
    }

    private func loadPreviousEdits(limited: Bool) {
        let model = self
        let wallMinimum = PhotoStyleModel.wallMinimum
        model.isLoading = true
        DispatchQueue.global(qos: .userInitiated).async {
            var loaded: [PhotoStyle] = []
            let assets = PhotoLibraryManager.shared.fetchEdits()
            // The wall only takes finished cards, so it may need to look
            // past an edit or two to find six; the bound keeps a cold launch
            // from walking the whole album.
            let shown = limited ? Array(assets.prefix(wallMinimum * 3)) : assets
            // One metadata round trip for the whole batch: the per-asset call
            // underneath does a synchronous XPC hop into the Photos daemon
            // plus an iCloud KVS sync, and doing that per thumbnail is what
            // kept the carousel empty on a cold launch.
            let metadataByAsset = PhotoLibraryManager.shared.getImageMetadata(for: shown)

            for (index, asset) in shown.enumerated() {
                if limited && loaded.count >= wallMinimum { break }
                autoreleasepool {
                    // Thumbnails come from whatever is already on device —
                    // the carousel is for browsing, and waiting on an iCloud
                    // download per photo is what made it slow to appear.
                    let developed = PhotoLibraryManager.shared.fetchThumbnail(for: asset, targetSize: CGSize(width: 640, height: 640))
                    var edit: (String?, UIImage?)? = (asset.localIdentifier,
                                                      PhotoLibraryManager.shared.fetchThumbnail(for: asset, targetSize: CGSize(width: 256, height: 256)))
                    var ref : (String?, UIImage?)?
                    var intensity: Float = 70.0
                    let metadata = metadataByAsset[asset.localIdentifier] ?? [:]
                    if let styleId = metadata["LumaStyleAssetId"] as? String, !styleId.isEmpty {
                        let refId = PhotoLibraryManager.shared.cloudId2LocalId([styleId]).first ?? styleId
                        if !refId.isEmpty, let refAsset = PhotoLibraryManager.shared.asset(id: refId) {
                            ref = (refId, PhotoLibraryManager.shared.fetchThumbnail(for: refAsset, targetSize: CGSize(width: 256, height: 256)))
                        }
                    }
                    if let intensityStr = metadata["LumaIntensity"] as? String,
                       let value = Float(intensityStr), value.isFinite {
                        intensity = max(0, min(100, value))
                    }
                    if let originalAssetId = metadata["LumaOriginalAssetId"] as? String, !originalAssetId.isEmpty {
                        let originalId = PhotoLibraryManager.shared.cloudId2LocalId([originalAssetId]).first ?? originalAssetId
                        if !originalId.isEmpty {
                            let originalAsset = PhotoLibraryManager.shared.asset(id: originalId) ?? asset
                            edit = (originalId, PhotoLibraryManager.shared.fetchThumbnail(for: originalAsset, targetSize: CGSize(width: 256, height: 256)))
                        }
                    }
                    // Restore the recipe so a previous edit reopens with its
                    // sliders intact rather than as a finished picture.
                    let recipe = LumaEditSaver.recipe(from: metadata) ?? .identity
                    let photoStyle = PhotoStyle(assetId: edit?.0, refId: ref?.0, ref: ref?.1, edit: edit?.1, developed: developed, recipe: recipe, intensity: intensity)
                    if !limited || PhotoStyleModel.isComplete(photoStyle) {
                        loaded.append(photoStyle)
                    }

                    // The full list streams in as it loads; the wall is
                    // published once, whole, below.
                    if !limited && (index % 3 == 0 || index == shown.count - 1) {
                        let batch = loaded
                        loaded = []
                        DispatchQueue.main.async {
                            model.results.append(contentsOf: batch)
                        }
                    }
                }
            }

            let hasRealWork = !assets.isEmpty
            if limited {
                // Pad with finished samples, then repeat the sequence so the
                // wall has enough height to scroll.
                let samples = PhotoStyleModel.sampleWall().results
                var wall = loaded
                if wall.isEmpty {
                    wall = samples
                } else if wall.count < wallMinimum {
                    wall.append(contentsOf: samples.prefix(wallMinimum - wall.count))
                }
                wall += PhotoStyleModel.clone(wall) + PhotoStyleModel.clone(wall)
                DispatchQueue.main.async {
                    model.results = wall
                    model.hasRealWork = hasRealWork
                    model.isLoading = false
                }
            } else {
                DispatchQueue.main.async {
                    model.hasRealWork = hasRealWork
                    model.isLoading = false
                }
            }
        }
    }
    
    public static func clone(_ seq: [PhotoStyle]) -> [PhotoStyle] {
        return seq.map({ PhotoStyle(id: UUID(), assetId: $0.assetId, refId: $0.refId, ref: $0.ref, edit: $0.edit, developed: $0.developed, recipe: $0.recipe, intensity: $0.intensity, cantRef: $0.cantRef, cantDevelop: $0.cantDevelop, isRerendering: $0.isRerendering) })
    }
    
    
    func getSelected() -> PhotoStyle? {
        guard let id = selectedId else { return nil }
        return results.first { style in
            style.id == id
        }
    }
    
    func updateSelectedId(_ id: UUID?) {
        DispatchQueue.main.async {[weak self] in
            self?.selectedId = id
        }
    }
    
    
    func findIndex(of id: UUID) -> Int? {
        return results.firstIndex { result in
            return result.id == id
        }
    }
    
    func get(id: UUID) -> PhotoStyle? {
        return results.first { style in
            style.id == id
        }
    }
    
    func append(_ item: PhotoStyle) {
        DispatchQueue.main.async {[weak self] in
            self?.results.append(item)
        }
    }
    
    func append(contentsOf: [PhotoStyle]) {
        DispatchQueue.main.async {[weak self] in
            self?.results.append(contentsOf: contentsOf)
        }
    }
    
    func remove(id: UUID) {
        if let index = findIndex(of: id) {
            results.remove(at: index)
        }
        StudioSource.forget(id)
    }
    
    func updateRef(id: UUID, newRef: UIImage?, cantRef: Bool = false, refId: String? = nil) {
        if let index = findIndex(of: id) {
            DispatchQueue.main.async {[weak self] in
                self?.results[index].ref = newRef
                self?.results[index].cantRef = cantRef
                self?.results[index].refId = refId
            }
        }
    }
    
    func updateDeveloped(id: UUID, newDeveloped: UIImage?, recipe: LumaRecipe? = nil, cantDevelop: Bool = false) {
        if let index = findIndex(of: id) {
            DispatchQueue.main.async {[weak self] in
                self?.results[index].developed = newDeveloped
                if let recipe { self?.results[index].recipe = recipe }
                self?.results[index].cantDevelop = cantDevelop
                self?.results[index].isRerendering = false
            }
        }
    }

    /// Clears a card's developed image while its existing recipe is rendered
    /// again, without making it look like a card that still needs a match.
    func markRerendering(id: UUID) {
        if let index = findIndex(of: id) {
            DispatchQueue.main.async { [weak self] in
                self?.results[index].developed = nil
                self?.results[index].cantDevelop = false
                self?.results[index].isRerendering = true
            }
        }
    }

    /// Swaps the source photo, keeping the recipe.
    ///
    /// For a picture that came back from another app with its pixels
    /// changed: the adjustments are parameters and still apply, so the
    /// grade survives the round trip.
    func updateEdit(id: UUID, newEdit: UIImage?) {
        if let index = findIndex(of: id) {
            DispatchQueue.main.async { [weak self] in
                self?.results[index].edit = newEdit
                self?.results[index].developed = nil
                self?.results[index].cantDevelop = false
            }
        }
    }

    func updateRecipe(id: UUID, _ recipe: LumaRecipe, intensity: Float? = nil) {
        if let index = findIndex(of: id) {
            DispatchQueue.main.async {[weak self] in
                self?.results[index].recipe = recipe
                if let intensity { self?.results[index].intensity = intensity }
            }
        }
    }
    
    func updateIntensity(id: UUID, newIntensity: Float) {
        if let index = findIndex(of: id) {
            DispatchQueue.main.async {[weak self]  in
                self?.results[index].intensity = newIntensity
            }
        }
    }
    func updateProcessing(_ isProcessing: Bool) {
        DispatchQueue.main.async {[weak self] in
            logger.debug("updateProcessing: \(isProcessing)")
            self?.isProcessing = isProcessing
        }
    }
}
