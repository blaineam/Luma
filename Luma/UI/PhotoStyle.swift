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
    var matched: UIImage?
    var developed: UIImage?
    var intensity: Float = 50.0
    var cantRef: Bool = false
    var cantDevelop: Bool = false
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
        return self.results.filter { ($0.ref == nil && !$0.cantRef) || (($0.matched == nil || $0.developed == nil) && !$0.cantDevelop) }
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
                        if let matched = ColorMatchFilter()?.matchColor(style: refImage, edit: edit),
                           let developed = ColorMatchFilter()?.blendImages(base: edit, overlay: matched, intensity: Float(result.intensity))
                        {
                            ImageManager.saveImagesToDisk([result.id.uuidString:matched], folderName: "matched")
                            ImageManager.saveImagesToDisk([result.id.uuidString:developed], folderName: "developed")
                            self?.updateDeveloped(id: result.id, newDeveloped: developed.scaleImage(toWidth: 640), newMatched: matched.scaleImage(toWidth: 640))
                        } else {
                            self?.updateDeveloped(id: result.id, newDeveloped: nil, newMatched: nil, cantDevelop: true)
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
            for (index, asset) in assets.enumerated() {
                if limited && index >= 6 { break }
                autoreleasepool {
                    let developed = PhotoLibraryManager.shared.fetchCurrent(for: asset, targetSize: CGSize(width: 640, height: 640))
                    var edit: (String?, UIImage?)? = (asset.localIdentifier, PhotoLibraryManager.shared.fetchOriginal(for: asset, targetSize: CGSize(width: 256, height: 256)) ?? PhotoLibraryManager.shared.fetchCurrent(for: asset, targetSize: CGSize(width: 256, height: 256)))
                    var ref : (String?, UIImage?)?
                    var intensity: Float = 50.0
                    guard let metadata = PhotoLibraryManager.shared.getImageMetadata(for: asset) else {
                        return
                    }
                    if let styleId = metadata["LumaStyleAssetId"] as? String, !styleId.isEmpty {
                        let refId = PhotoLibraryManager.shared.cloudId2LocalId([styleId]).first ?? styleId
                        if !refId.isEmpty, let refAsset = PhotoLibraryManager.shared.asset(id: refId) {
                            ref = (refId, PhotoLibraryManager.shared.fetchCurrent(for: refAsset, targetSize: CGSize(width: 256, height: 256)))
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
                            edit = (originalId, PhotoLibraryManager.shared.fetchOriginal(for: originalAsset, targetSize: CGSize(width: 256, height: 256)) ?? PhotoLibraryManager.shared.fetchCurrent(for: originalAsset, targetSize: CGSize(width: 256, height: 256)))
                        }
                    }
                    let photoStyle = PhotoStyle(assetId: edit?.0, refId: ref?.0, ref: ref?.1?.scaleImage(toWidth: 256),edit: edit?.1?.scaleImage(toWidth: 256), developed: developed, intensity: intensity)
                    tempResults.append(photoStyle)
                    
                    if index % 10 == 0 || index == assets.count - 1 {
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
        return seq.map({ PhotoStyle(id: UUID(), assetId: $0.assetId, refId: $0.refId, ref: $0.ref, edit: $0.edit, matched: $0.matched, developed: $0.developed, intensity: $0.intensity, cantRef: $0.cantRef, cantDevelop: $0.cantDevelop) })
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
    
    func updateDeveloped(id: UUID, newDeveloped: UIImage?, newMatched: UIImage?, cantDevelop: Bool = false) {
        if let index = findIndex(of: id) {
            DispatchQueue.main.async {[weak self] in
                self?.results[index].matched = newMatched
                self?.results[index].developed = newDeveloped
                self?.results[index].cantDevelop = cantDevelop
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
