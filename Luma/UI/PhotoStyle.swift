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
/// `-LumaScreenshotScene` selects which screen to land on (welcome | editor).
enum ScreenshotMode {
    static let isActive = ProcessInfo.processInfo.arguments.contains("-LumaScreenshotMode")
    static var scene: String {
        let args = ProcessInfo.processInfo.arguments
        if let i = args.firstIndex(of: "-LumaScreenshotScene"), i + 1 < args.count { return args[i + 1] }
        return "welcome"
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
    var adjustments: LumaAdjustments = .identity
    var intensity: Float = 70.0
    var cantRef: Bool = false
    var cantDevelop: Bool = false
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
    private var cancellable: AnyCancellable?
    private var isProcessing = false
    
//    init(_ processable: Bool = true) {
//        if processable {
//            // Subscribe to changes in 'items' only if not already processing
//            cancellable = $results.sink { [weak self] _ in
//                self?.processItems()
//            }
//        }
//    }
    
    func getUnprocessed() -> [PhotoStyle] {
        return self.results.filter { ($0.ref == nil && !$0.cantRef) || ($0.developed == nil && !$0.cantDevelop) }
    }
    
    func processItems() {
        guard !isProcessing else { return }
        let unprocessedEdits: [PhotoStyle] = getUnprocessed()
        if unprocessedEdits.isEmpty { return }
        self.updateProcessing(true)
        let serialQueue = DispatchQueue(label: "com.luma.PhotoStyleModel.processingQueue")
        let refImages = ImageManager.loadImagesFromDisk(folderName: "refs", maxWidth: CGFloat(256))
        for (index, result) in unprocessedEdits.enumerated() {
            serialQueue.async { [weak self] in
                autoreleasepool { [weak self] in
                    logger.debug("Processing item")
                    guard let edit = PhotoLibraryManager.shared.fetchOriginal(for: PhotoLibraryManager.shared.asset(id: result.assetId ?? "") ?? PHAsset()) else {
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
                        let adjustments = StyleSolver.solve(reference: refImage, target: solveSource)
                        if let developed = LumaRenderer.shared.render(adjustments.scaled(by: result.intensity / 100), on: edit) {
                            ImageManager.saveImagesToDisk([result.id.uuidString:developed], folderName: "developed")
                            self?.updateDeveloped(id: result.id,
                                                  newDeveloped: developed.scaleImage(toWidth: 640),
                                                  adjustments: adjustments)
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
    
    
    public static func placeholder() -> PhotoStyleModel {
        let model = PhotoStyleModel()
        for _ in 0..<3 {
            for i in 0..<4 {
                model.results.append(PhotoStyle(ref: UIImage(named: "refs-" + String(i+1)), edit: UIImage(named: "edit-" + String(i+1)), developed: UIImage(named: "developed-" + String(i+1))))
            }
            model.results.append(PhotoStyle(ref: UIImage(named: "refs-5"), edit: UIImage(named: "edit-5")))
            model.results.append(PhotoStyle(edit: UIImage(named: "edit-6")))
        }
        return model
    }
    public static func previousEdits(_ limited: Bool = true) ->  PhotoStyleModel {
        // Screenshot automation: use bundled samples, never touch the Photo
        // Library (avoids the permission prompt and any personal photos).
        if ScreenshotMode.isActive { return placeholder() }
        let model = PhotoStyleModel()
        DispatchQueue.global(qos: .userInitiated).async {
            var tempResults: [PhotoStyle] = []
            let assets = PhotoLibraryManager.shared.fetchEdits()
            let shown = limited ? Array(assets.prefix(6)) : assets
            // One metadata round trip for the whole batch: the per-asset call
            // underneath does a synchronous XPC hop into the Photos daemon
            // plus an iCloud KVS sync, and doing that per thumbnail is what
            // kept the carousel empty on a cold launch.
            let metadataByAsset = PhotoLibraryManager.shared.getImageMetadata(for: shown)

            for (index, asset) in shown.enumerated() {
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
                    let adjustments = LumaEditSaver.adjustments(from: metadata) ?? .identity
                    let photoStyle = PhotoStyle(assetId: edit?.0, refId: ref?.0, ref: ref?.1, edit: edit?.1, developed: developed, adjustments: adjustments, intensity: intensity)
                    tempResults.append(photoStyle)

                    if index % 3 == 0 || index == shown.count - 1 {
                        let batch = tempResults
                        tempResults = []
                        DispatchQueue.main.async {
                            model.results.append(contentsOf: batch)
                        }
                    }
                }
            }

            if limited {
                DispatchQueue.main.async {
                    while model.results.count < 6 {
                        if model.results.isEmpty {
                            model.results.append(contentsOf: PhotoStyleModel.placeholder().results)
                            break
                        }
                        PhotoStyleModel.placeholder().results[0..<(6-model.results.count)].forEach { style in
                            model.results.append(style)
                        }
                    }
                    let seq = model.results
                    model.results.append(contentsOf: clone(seq))
                    model.results.append(contentsOf: clone(seq))
                }
            }
        }
        return model
    }
    
    public static func clone(_ seq: [PhotoStyle]) -> [PhotoStyle] {
        return seq.map({ PhotoStyle(id: UUID(), assetId: $0.assetId, refId: $0.refId, ref: $0.ref, edit: $0.edit, developed: $0.developed, adjustments: $0.adjustments, intensity: $0.intensity, cantRef: $0.cantRef, cantDevelop: $0.cantDevelop) })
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
    
    func updateDeveloped(id: UUID, newDeveloped: UIImage?, adjustments: LumaAdjustments? = nil, cantDevelop: Bool = false) {
        if let index = findIndex(of: id) {
            DispatchQueue.main.async {[weak self] in
                self?.results[index].developed = newDeveloped
                if let adjustments { self?.results[index].adjustments = adjustments }
                self?.results[index].cantDevelop = cantDevelop
            }
        }
    }

    func updateAdjustments(id: UUID, _ adjustments: LumaAdjustments, intensity: Float? = nil) {
        if let index = findIndex(of: id) {
            DispatchQueue.main.async {[weak self] in
                self?.results[index].adjustments = adjustments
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
