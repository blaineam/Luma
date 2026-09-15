//
//  ContentView.swift
//  Luma
//
//  Created by Blaine Miller on 1/24/25.
//

import UIKit
import SwiftUI
import Photos
import os

private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "com.blainemiller.Luma", category: "ContentView")

struct ContentView: View {
    @Environment(\.colorScheme) private var colorScheme
    @State private var isConfigurationPresented = false
    @AppStorage("defaultIntesnity") private var defaultIntensity: Double = 70.0
    @AppStorage("updateOriginals") private var updateOriginals: Bool = true
    @State private var isRefsPickerPresented = false
    @State private var isEditsPickerPresented = false
    @State private var intensityAdjustmentIsPresented = false
    @State private var refImages: [String:UIImage] = ImageManager.loadImagesFromDisk(folderName: "refs", maxWidth: 512)
    @State private var selectedAssets: [PHAsset] = []
    @ObservedObject var resultsModel = PhotoStyleModel()
    @ObservedObject var previousEditsModel = PhotoStyleModel.previousEdits()
    // Siri fallback: Apply Style invoked by voice with no Photos access (or
    // an empty library) opens the app and asks for the edits picker, with
    // the chosen style (if any) carried along.
    @ObservedObject private var editPickerRouter = EditPickerRouter.shared
    @State private var isRefsLoading = false
    @State private var isEditsLoading = false
    @State private var isRefPickerPresented = false
    @State private var isEditingDone = false
    @State private var isDevelopedPickerPresented = false
    @State private var isStylesManagerPresented = false
    @State private var isCullPickerPresented = false
    @State private var isCullingPresented = false
    @State private var cullAssets: [PHAsset] = []
    @State private var cullLoading = false
    @State private var savingToLibrary = false
    @State private var intensitySlider: Float = 70.0
    @State var showAlert: Bool = false
    @State var alertMessage: String?
    
    var header: some View {
        GeometryReader { geometry in
            HStack {
                HStack {
                    // The Styles button is always visible: with no styles yet it
                    // opens the photo picker; afterwards it opens "My Styles",
                    // where styles can be renamed, deleted, and updated.
                    Button(action: {
                        if refImages.isEmpty {
                            PhotoLibraryManager.shared.requestPhotoLibraryAuthorization { authorized in
                                if authorized{
                                    isRefsPickerPresented = true
                                } else {
                                    alertMessage = String(localized: "Luma is unable to access your Photos Library. Check your devices privacy settings to ensure Luma has access to your photos.")
                                    showAlert = true
                                }
                            }
                        } else {
                            isStylesManagerPresented = true
                        }
                    }) {
                        Text("Styles")
                            .padding(.vertical, 4)
                            .padding(.horizontal, 8)
                            .background(Color.blue)
                            .foregroundColor(colorScheme == .dark ? .black : .white)
                            .cornerRadius(8)
                    }
                    if !refImages.isEmpty {
                        Button(action: {
                            isConfigurationPresented = true
                        }) {
                            Image(systemName: "gear.badge.questionmark")
                                .padding(.vertical, 4)
                                .padding(.horizontal, 4)
                                .background(Color.blue)
                                .foregroundColor(colorScheme == .dark ? .black : .white)
                                .cornerRadius(8)
                        }
                    }
                    Spacer()
                }.padding(.horizontal, 8).frame(width:  geometry.size.width / 2 - 25 - 8)
                Image(colorScheme == .dark ? "Dark": "Default")
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 50, height: 50)
                    .cornerRadius(8)
                Spacer()
                HStack {
                    Spacer()
                    Button(action: {
                        PhotoLibraryManager.shared.requestPhotoLibraryAuthorization { authorized in
                            if authorized {
                                isCullPickerPresented = true
                            } else {
                                alertMessage = String(localized: "Luma is unable to access your Photos Library. Check your devices privacy settings to ensure Luma has access to your photos.")
                                showAlert = true
                            }
                        }
                    }) {
                        Text("Cull")
                            .padding(.vertical, 4)
                            .padding(.horizontal, 8)
                            .background(Color.orange)
                            .foregroundColor(colorScheme == .dark ? .black : .white)
                            .cornerRadius(8)
                    }
                    if refImages.count > 0 {
                        Spacer()
                        Button(action: {
                            PhotoLibraryManager.shared.requestPhotoLibraryAuthorization { authorized in
                                if authorized{
                                    isEditsPickerPresented = true
                                } else {
                                    alertMessage = String(localized: "Luma is unable to access your Photos Library. Check your devices privacy settings to ensure Luma has access to your photos.")
                                    showAlert = true
                                }
                            }
                        }) {
                            Text("Edit")
                                .padding(.vertical, 4)
                                .padding(.horizontal, 8)
                                .background(Color.green)
                                .foregroundColor(colorScheme == .dark ? .black : .white)
                                .cornerRadius(8)
                        }
                    }
                    
                    if isDone() {
                        Spacer()
                        Button(action: {
                            savingToLibrary = true
                            DispatchQueue.global(qos: .utility).async {
                                PhotoLibraryManager.shared.requestPhotoLibraryAuthorization { authorized in
                                    if authorized{
                                        let group = DispatchGroup()
                                        var failures: Int = 0
                                        let lock = NSLock()
                                        var firstFailureReason: String?
                                        for result in resultsModel.results {
                                            group.enter()
                                            LumaEditSaver.save(result, updateOriginals: updateOriginals) { success, error in
                                                if !success {
                                                    lock.lock()
                                                    failures += 1
                                                    // Keep the first reason: a generic
                                                    // "couldn't save" tells the user
                                                    // nothing and tells us less.
                                                    if firstFailureReason == nil {
                                                        firstFailureReason = error?.localizedDescription
                                                    }
                                                    lock.unlock()
                                                }
                                                group.leave()
                                            }
                                        }

                                        group.notify(queue: .main) {
                                            savingToLibrary = false
                                            if failures > 0 {
                                                let reason = firstFailureReason.map { "\n\n\($0)" } ?? ""
                                                alertMessage = "\(failures) / \(resultsModel.results.count) of your style edits were unable to be saved to your Photos Library.\(reason)"
                                                showAlert = true
                                                resultsModel.results.removeAll()
                                            } else {
                                                // Track successful save for app store rating
                                                AppStoreRatingManager.shared.incrementSignificantActionCount()
                                                AppStoreRatingManager.shared.requestReviewIfAppropriate()
                                                alertMessage = String(localized: "Your style edits have been saved to your Photos Library in the Luma Edits Album.")
                                                showAlert = true
                                                resultsModel.results.removeAll()
                                            }
                                        }
                                    } else {
                                        alertMessage = String(localized: "Luma is unable to access your Photos Library. Check your devices privacy settings to ensure Luma has access to your photos.")
                                        showAlert = true
                                    }
                                }
                            }
                        }) {
                            Text("Save")
                                .padding(.vertical, 4)
                                .padding(.horizontal, 8)
                                .background(Color("AccentColor"))
                                .foregroundColor(colorScheme == .dark ? .black : .white)
                                .cornerRadius(8)
                        }.disabled(savingToLibrary)
                    }
                }.padding(.horizontal,8).frame(width: geometry.size.width / 2 - 25 - 8, height: 66)
            }
        }.frame(height: 66)
    }
    
    var body: some View {
        // Screenshot automation: the editor scenes open the real editor on a
        // bundled sample, so what is captured is the shipping screen rather
        // than a mock-up of it.
        if ScreenshotMode.isActive,
           let section = ScreenshotMode.editorSection,
           let image = ScreenshotMode.editorImage {
            AdjustmentsEditorView(image: image,
                                  payload: LumaEditPayload(recipe: ScreenshotMode.editorRecipe),
                                  initialSection: section,
                                  selectsFirstSpot: section == .retouch,
                                  onSave: { _ in })
        } else {
            mainContent
        }
    }

    private var mainContent: some View {
        VStack {
            header
            if resultsModel.results.count == 0 {
                WelcomeView(previousEditsModel: previousEditsModel).onTapGesture {
                    self.isDevelopedPickerPresented.toggle()
                }
            } else {
                List(resultsModel.results, id: \.id) { result in
                    EditCard(editCardId: result.id, resultsModel: resultsModel, isRefPickerPresented: $isRefPickerPresented,updateOriginals: $updateOriginals,  intensityAdjustmentIsPresented: $intensityAdjustmentIsPresented, isDone: $isEditingDone)
                }
                .listStyle(PlainListStyle())
            }
        }
        .onAppear {
            // Screenshot automation: land on the requested scene with bundled
            // sample content (no Photo Library access).
            if ScreenshotMode.isActive, ScreenshotMode.scene == "editor", resultsModel.results.isEmpty {
                resultsModel.results = PhotoStyleModel.placeholder().results
            }
            // Cold launch from the intent fallback: the request may be set
            // before onChange is observing.
            handleEditPickerRequestIfNeeded()
        }
        .onChange(of: editPickerRouter.editPickerRequested) { _, _ in
            handleEditPickerRequestIfNeeded()
        }
        .alert(isPresented: $showAlert) {
            Alert(title: Text(
                alertMessage ?? "Could not determine Photo Library Access"
            ), dismissButton: .default(Text("OK"))
            )
        }
        .sheet(isPresented: $isRefPickerPresented) {
            ImagePicker(isPresented: $isRefPickerPresented, isRefsPickerPresented: $isRefsPickerPresented,
                        items: prepareRefs(), onImageSelected: { key, refImage in
                logger.debug("Selected new style image")
                if let photoStyle = resultsModel.getSelected() {
                    DispatchQueue.main.async {
                        isRefPickerPresented = false
                        resultsModel.updateRef(id: photoStyle.id, newRef: refImage.scaleImage(toWidth: 256), cantRef: false, refId: key)
                        DispatchQueue.global(qos: .userInitiated).async {
                            let edits = ImageManager.loadImagesFromDisk(folderName: "edits", ids: [photoStyle.id.uuidString])
                            guard let edit = edits.first?.value else {
                                DispatchQueue.main.async {
                                    resultsModel.updateDeveloped(id: photoStyle.id, newDeveloped: nil, cantDevelop: true)
                                }
                                return
                            }
                            let recipe = LumaRecipe(base: StyleSolver.solve(reference: refImage,
                                                                            target: edit.scaleImage(toLongEdge: 512) ?? edit))
                            guard let developed = LumaRenderer.shared.render(recipe.scaled(by: photoStyle.intensity / 100), on: edit, masks: MaskCache()) else {
                                DispatchQueue.main.async {
                                    resultsModel.updateDeveloped(id: photoStyle.id, newDeveloped: nil, cantDevelop: true)
                                }
                                return
                            }
                            ImageManager.saveImagesToDisk([photoStyle.id.uuidString: developed], folderName: "developed")
                            DispatchQueue.main.async {
                                resultsModel.updateDeveloped(id: photoStyle.id,
                                                             newDeveloped: developed.scaleImage(toWidth: 640),
                                                             recipe: recipe)
                            }
                        }
                    }
                }
            }, onRename: { id, newName in
                renameStyle(id: id, newName: newName)
            })
        }.onChange(of: resultsModel.results) { _, _ in
            self.isEditingDone = self.isDone()
        }.onChange(of: resultsModel.selectedId) { _, newValue in
            logger.debug("Selection changed")
            self.intensitySlider = self.resultsModel.getSelected()?.intensity ?? 50.0
        }
        .sheet(isPresented: $isConfigurationPresented)
        {
            ConfigurationView(updateOriginals: $updateOriginals,defaultIntensity: $defaultIntensity, isConfigurationPresented: $isConfigurationPresented, isRefsPickerPresented: $isRefsPickerPresented)
        }
        .sheet(isPresented: $isRefsPickerPresented) {
            PhotoPickerView(selectedImages: $selectedAssets, isLoading: $isRefsLoading) { assets in
                logger.debug("Assets picked: \(assets.count)")
                let images = assets.map { asset in
                    return (asset.localIdentifier, PhotoLibraryManager.shared.fetchCurrent(for: asset, targetSize: CGSize(width: 512, height: 512)))
                }
                
                DispatchQueue.main.async {
                    refImages.removeAll()
                    for (identifier, image) in images {
                        guard let img = image else { continue }
                        refImages.updateValue(img, forKey: identifier)
                    }
                    if refImages.count == 0 {
                        refImages = ImageManager.loadImagesFromDisk(folderName: "refs", maxWidth: CGFloat(512))
                    } else {
                        // Snapshot titles so user renames survive a style-list refresh.
                        let previousMetadata = ImageManager.styleMetadata(folderName: "refs")
                        ImageManager.clearImagesOnDisk(folderName: "refs")
                        for (identifier, image) in refImages {
                            if let scaled = image.scaleImage(toWidth: 512) {
                                            ImageManager.saveImagesToDisk([identifier:scaled], folderName: "refs")
                                        }
                        }
                        // Restore user-set titles for styles that are still present.
                        for (id, meta) in previousMetadata where refImages[id] != nil {
                            if meta.titleSource == .user, let title = meta.title {
                                ImageManager.setStyleTitle(title, source: .user, labels: meta.labels, for: id, folderName: "refs")
                            }
                        }
                        isRefsLoading = false
                        // Generate descriptive titles for new styles, then keep
                        // the Spotlight index in sync for App Intents.
                        Task.detached(priority: .background) {
                            StyleTitleGenerator.nameStyles()
                            StyleIndexer.reindex()
                        }
                    }
                }
            }
        }
        .sheet(isPresented: $isCullPickerPresented) {
            PhotoPickerView(selectedImages: $cullAssets, isLoading: $cullLoading) { assets in
                guard !assets.isEmpty else { return }
                cullAssets = assets
                isCullingPresented = true
            }
        }
        .sheet(isPresented: $isCullingPresented) {
            CullingView(isPresented: $isCullingPresented,
                        assets: cullAssets,
                        onEditAsset: { identifier in
                            isCullingPresented = false
                            developFromCull([identifier])
                        },
                        onEditKeepers: { identifiers in
                            isCullingPresented = false
                            developFromCull(identifiers)
                        })
        }
        .sheet(isPresented: $isDevelopedPickerPresented) {
            DevelopedPicker(resultsModel: resultsModel, selectedAssets: $selectedAssets, isPresented: $isDevelopedPickerPresented)
        }
        .sheet(isPresented: $isStylesManagerPresented) {
            StylesManagerView(
                isPresented: $isStylesManagerPresented,
                isRefsPickerPresented: $isRefsPickerPresented,
                items: prepareRefs(withScores: false),
                onRename: { id, newName in
                    renameStyle(id: id, newName: newName)
                },
                onDelete: { id in
                    deleteStyle(id: id)
                },
                onRegenerate: { id, completion in
                    regenerateStyleName(id: id, completion: completion)
                }
            )
        }
        .sheet(isPresented: $isEditsPickerPresented) {
            PhotoPickerView(selectedImages: $selectedAssets, isLoading: $isEditsLoading) { assets in
                logger.debug("Assets picked: \(assets.count)")
                let images = assets.map { asset in
                    return (asset.localIdentifier, PhotoLibraryManager.shared.fetchOriginal(for: asset))
                }
                // Siri fallback: develop this batch with the style the intent
                // carried (instead of auto-match). PHPicker delegates run on
                // the main thread, so consuming here is safe.
                let pendingStyleID = editPickerRouter.consumePendingStyle()
                let pendingRef = pendingStyleID.flatMap {
                    ImageManager.loadImagesFromDisk(folderName: "refs", ids: [$0]).first?.value
                }

                develop(images, styleID: pendingStyleID, ref: pendingRef)
            }
        }
        .task {
            // Screenshot automation: skip the background processing loop, which
            // touches the Photo Library (triggers the permission prompt).
            if ScreenshotMode.isActive { return }
            // One-shot migration: name all pre-existing styles with
            // Vision-generated titles (idempotent, background QoS).
            StyleTitleMigrator.runIfNeededInBackground()
            // Donate the current styles to Spotlight (App Intents IndexedEntity).
            StyleIndexer.reindex()
            do {
                for try await _ in Every(.seconds(1)) {
                    resultsModel.processItems()
                }
            } catch {
                logger.error("Processing error: \(error.localizedDescription, privacy: .public)")
            }
        }
    }
    
    /// Develops a batch of photos into cards — the one path every entry
    /// point uses, so picking from the library and handing over a cull
    /// result cannot drift apart in behaviour.
    func develop(_ images: [(String, UIImage?)], styleID: String? = nil, ref: UIImage? = nil) {
        DispatchQueue.global(qos: .utility).async {
            if resultsModel.results.count == 0 {
                ImageManager.clearImagesOnDisk(folderName: "edits")
                ImageManager.clearImagesOnDisk(folderName: "developed")
            }
            for (identifier, image) in images {
                isEditsLoading = false
                guard let image else { continue }
                var result = PhotoStyle(assetId: identifier,
                                        edit: image.scaleImage(toWidth: 256),
                                        intensity: Float(defaultIntensity))
                if let styleID, let ref {
                    result.refId = styleID
                    result.ref = ref.scaleImage(toWidth: 256)
                }
                DispatchQueue.main.async {
                    resultsModel.append(result)
                }
                ImageManager.saveImagesToDisk([result.id.uuidString: image], folderName: "edits")
            }
        }
    }

    /// Brings photos out of the culling screen and into the editor.
    ///
    /// The point of culling is deciding what is worth working on, so the
    /// step straight after it is working on them. Anything already on the
    /// board is skipped rather than duplicated.
    func developFromCull(_ identifiers: [String]) {
        let existing = Set(resultsModel.results.compactMap(\.assetId))
        let wanted = identifiers.filter { !existing.contains($0) }
        guard !wanted.isEmpty else { return }
        isEditsLoading = true
        DispatchQueue.global(qos: .userInitiated).async {
            let images = wanted.map { identifier -> (String, UIImage?) in
                guard let asset = PhotoLibraryManager.shared.asset(id: identifier) else {
                    return (identifier, nil)
                }
                return (identifier, PhotoLibraryManager.shared.fetchOriginal(for: asset))
            }
            develop(images)
        }
    }

    /// Presents the edits picker when an App Intent asked for it (Siri
    /// fallback). Runs the normal authorization flow first — the app is in
    /// the foreground here, so the permission prompt CAN show (unlike in the
    /// background intent, which is exactly why it fell back to opening us).
    func handleEditPickerRequestIfNeeded() {
        guard editPickerRouter.editPickerRequested else { return }
        editPickerRouter.editPickerRequested = false
        PhotoLibraryManager.shared.requestPhotoLibraryAuthorization { authorized in
            if authorized {
                isEditsPickerPresented = true
            } else {
                _ = editPickerRouter.consumePendingStyle()
                alertMessage = String(localized: "Luma is unable to access your Photos Library. Check your devices privacy settings to ensure Luma has access to your photos.")
                showAlert = true
            }
        }
    }

    /// Persists a user rename (or, for an empty name, clears the override so
    /// a fresh Vision title is generated) and keeps Spotlight in sync.
    func renameStyle(id: String, newName: String) {
        ImageManager.setStyleTitle(newName, source: .user, for: id, folderName: "refs")
        if newName.isEmpty {
            Task.detached(priority: .background) {
                StyleTitleGenerator.nameStyles()
                StyleIndexer.reindex()
            }
        } else {
            StyleIndexer.reindex()
        }
    }

    /// Regenerates a style's descriptive name on demand (My Styles action).
    /// An explicit user request, so it replaces even a user-set name with a
    /// fresh Vision-generated title, then keeps Spotlight in sync. The new
    /// title is delivered to `completion` on the main actor (nil on failure).
    func regenerateStyleName(id: String, completion: @escaping (String?) -> Void) {
        Task.detached(priority: .userInitiated) {
            let title = StyleTitleGenerator.regenerateTitle(for: id)
            StyleIndexer.reindex()
            await MainActor.run { completion(title) }
        }
    }

    /// Deletes a style from disk and from the in-memory list, then keeps
    /// the Spotlight index in sync.
    func deleteStyle(id: String) {
        ImageManager.removeImageFromDisk(id: id, folderName: "refs")
        refImages.removeValue(forKey: id)
        StyleIndexer.reindex()
    }

    func prepareRefs(withScores: Bool = true) -> [StylePickerItem] {
        var refs = refImages.map { ($0.key, $0.value, Float(-1.0))}
        if withScores, let photoStyle = resultsModel.getSelected(), let edit = photoStyle.edit {
            refs = ImageMatcher().findMatches(editImage: edit, styleImages: refImages).map { ($0.0, $0.1, $0.2) }
        }
        // Attach descriptive titles (user/generated) with "Style n" fallback
        // numbered in sorted-id order, matching the App Intents entities.
        let metadata = ImageManager.styleMetadata(folderName: "refs")
        let sortedIds = refImages.keys.sorted()
        return refs.map { id, image, score in
            let fallback = String(localized: "Style \((sortedIds.firstIndex(of: id) ?? 0) + 1)")
            return StylePickerItem(id: id, image: image, score: score, title: metadata[id]?.title ?? fallback)
        }
    }
    
    func isDone() -> Bool {
        let doneCount = resultsModel.results.filter({(($0.developed != nil && $0.cantDevelop == false && $0.cantRef == false) || ($0.cantRef == true || $0.cantDevelop == true))}).count
        return ((doneCount == resultsModel.results.count && resultsModel.results.count < selectedAssets.count) || (doneCount >= selectedAssets.count && selectedAssets.count <= resultsModel.results.count)) && resultsModel.results.count > 0
    }
}

#Preview {
    ContentView()
}
