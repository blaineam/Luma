//
//  ContentView.swift
//  Luma
//
//  Created by Blaine Miller on 1/24/25.
//

import UIKit
import SwiftUI
import Photos
import MillerSuite
import os

private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "com.blainemiller.Luma", category: "ContentView")

struct ContentView: View {
    @Environment(\.colorScheme) private var colorScheme
    @State private var isConfigurationPresented = false
    /// Miller Suite: re-renders the Cull entry (lock icon) when the entitlement changes.
    @ObservedObject private var suiteGate = LumaGate.shared
    @State private var showingPlans = false
    @AppStorage("defaultIntesnity") private var defaultIntensity: Double = 70.0
    @AppStorage("updateOriginals") private var updateOriginals: Bool = true
    @State private var isRefsPickerPresented = false
    @State private var isEditsPickerPresented = false
    @State private var intensityAdjustmentIsPresented = false
    @State private var refImages: [String:UIImage] = ImageManager.loadImagesFromDisk(folderName: "refs", maxWidth: 512)
    @State private var selectedAssets: [PHAsset] = []
    /// Owned by the view, not re-created with it: `LumaApp.body` re-runs on scene-phase and
    /// entitlement changes, and a default-valued `@ObservedObject` would then be a fresh, empty
    /// model while the develop loop in `.task` kept polling the first one (photos stuck at
    /// "Developing 0 of N").
    @StateObject var resultsModel = PhotoStyleModel()
    @ObservedObject var previousEditsModel = PhotoStyleModel.previousEdits()
    // Siri fallback: Apply Style invoked by voice with no Photos access (or
    // an empty library) opens the app and asks for the edits picker, with
    // the chosen style (if any) carried along.
    @ObservedObject private var editPickerRouter = EditPickerRouter.shared
    /// A recipe from outside — `luma://apply-recipe`, the Edit Recipe
    /// shortcut — waiting for the board to say which card it lands on.
    @ObservedObject private var recipeInbox = RecipeInbox.shared
    /// The card the board should scroll to, so the card the recipe went to
    /// is on screen to take it.
    @State private var recipeCardToShow: UUID?
    @State private var isRefsLoading = false
    @State private var isEditsLoading = false
    @State private var isRefPickerPresented = false
    @State private var isEditingDone = false
    @State private var isDevelopedPickerPresented = false
    @State private var isStylesManagerPresented = false
    @State private var isCullPickerPresented = false
    @State private var cullAssets: [PHAsset] = []
    /// The photos being culled, as one value the sheet can be bound to.
    @State private var cullRequest: CullRequest?
    @State private var cullLoading = false
    @State private var savingToLibrary = false
    @State private var intensitySlider: Float = 70.0
    @State var showAlert: Bool = false
    @State var alertMessage: String?
    
    /// What the culling sheet needs, as one value.
    ///
    /// Identifiable so `.sheet(item:)` can present on it: presenting on a
    /// Bool and reading the assets from separate state is a race that shows
    /// the sheet before the assets arrive.
    private struct CullRequest: Identifiable {
        let id = UUID()
        let assets: [PHAsset]
        /// Cull the bundled sample burst instead (UI tests only).
        var usesSampleBurst = false
    }

    // MARK: - Toolbar

    /// The workflow, as the toolbar.
    ///
    /// Luma's stages are: build a library of styles, cull a shoot down to
    /// what is worth working on, develop those photos, refine them, save
    /// them back. The toolbar says where you are and offers exactly one
    /// accented action — the next step — with everything else in a menu.
    ///
    /// It used to be four buttons in four colours (blue Styles, orange Cull,
    /// green Edit, teal Save) laid out with `geometry.size.width / 2 - 25 -
    /// 8`, which made a navigation link and a commit action look equally
    /// urgent and neither of them look like the thing to do next.
    @ToolbarContentBuilder
    var toolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Menu {
                Button {
                    openStyles()
                } label: {
                    Label(refImages.isEmpty
                          ? String(localized: "Add Styles")
                          : String(localized: "My Styles"),
                          systemImage: "photo.artframe")
                }
                .accessibilityIdentifier("menuStyles")
                Button {
                    openCull()
                } label: {
                    // A locked entry carries the lock; the tap opens the paywall (see `openCull`).
                    Label("Cull a Shoot", systemImage: suiteGate.isPro ? "square.stack.3d.down.right" : "lock.fill")
                }
                .accessibilityIdentifier("menuCull")
                if !refImages.isEmpty {
                    Button {
                        openEdits()
                    } label: {
                        Label("Add Photos", systemImage: "plus.rectangle.on.rectangle")
                    }
                    .accessibilityIdentifier("menuAddPhotos")
                }
                Divider()
                if !refImages.isEmpty {
                    Button {
                        isConfigurationPresented = true
                    } label: {
                        Label("Settings", systemImage: "gearshape")
                    }
                    .accessibilityIdentifier("menuSettings")
                }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .accessibilityLabel(Text("Luma menu"))
            .accessibilityIdentifier("workflowMenu")
        }

        // Without the system's glass, which washes the gem out and clips its tile.
        if #available(iOS 26.0, macOS 26.0, *) {
            plansItem.sharedBackgroundVisibility(.hidden)
        } else {
            plansItem
        }

        ToolbarItem(placement: .principal) {
            VStack(spacing: 0) {
                Text("Luma").font(LumaDesign.Face.title)
                if let stage = stageDescription {
                    Text(stage)
                        .font(LumaDesign.Face.caption)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("stageSubtitle")
                }
            }
        }

        ToolbarItem(placement: .topBarTrailing) {
            primaryAction
        }
    }

    private var plansItem: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            SuitePlansButton(owned: suiteGate.isPro || ProcessInfo.processInfo.arguments.contains("-LumaScreenshotMode"), still: savingToLibrary) {
                showingPlans = true
            }
        }
    }

    /// Where you are, in a phrase. A studio tells you what is on the bench.
    private var stageDescription: String? {
        if savingToLibrary { return String(localized: "Saving…") }
        if isEditsLoading || isRefsLoading { return String(localized: "Loading…") }
        let count = resultsModel.results.count
        guard count > 0 else { return nil }
        let developed = resultsModel.results.filter(\.isDeveloped).count
        if developed < count {
            return String(localized: "Developing \(developed) of \(count)")
        }
        return count == 1
            ? String(localized: "1 photo ready")
            : String(localized: "\(count) photos ready")
    }

    /// Exactly one accented action, and it is whatever comes next: styles
    /// before anything else, then photos, then saving what is finished.
    @ViewBuilder
    private var primaryAction: some View {
        if resultsModel.results.isEmpty {
            // The welcome screen is showing and carries its own accented
            // action. Two buttons doing the same thing on one screen is
            // exactly the "nothing looks like the next step" problem the
            // one-accent rule exists to prevent.
            EmptyView()
        } else if isDone() {
            Button { saveAll() } label: {
                if savingToLibrary {
                    ProgressView().controlSize(.small)
                } else {
                    Text("Save")
                }
            }
            .fontWeight(.semibold)
            .disabled(savingToLibrary)
            .accessibilityIdentifier("primarySave")
        } else {
            Button { openEdits() } label: {
                Image(systemName: "plus")
            }
            .accessibilityLabel(Text("Add photos"))
            .accessibilityIdentifier("primaryAddPhotos")
        }
    }

    // MARK: - Toolbar actions

    /// Every entry point needs the library, and every one of them used to
    /// spell out the same authorization dance inline.
    private func withPhotoLibrary(_ action: @escaping () -> Void) {
        PhotoLibraryManager.shared.requestPhotoLibraryAuthorization { authorized in
            guard authorized else {
                alertMessage = String(localized: "Luma is unable to access your Photos Library. Check your devices privacy settings to ensure Luma has access to your photos.")
                showAlert = true
                return
            }
            action()
        }
    }

    private func openStyles() {
        // With no styles yet this is "pick some"; afterwards it is the
        // library, where they can be renamed, deleted and updated.
        guard refImages.isEmpty else {
            isStylesManagerPresented = true
            return
        }
        withPhotoLibrary { isRefsPickerPresented = true }
    }

    private func openCull() {
        // Miller Suite gate: the one user-facing way into culling and review.
        guard LumaGate.shared.require(.culling) else { return }
        withPhotoLibrary { isCullPickerPresented = true }
    }

    private func openEdits() {
        withPhotoLibrary { isEditsPickerPresented = true }
    }

    /// Saves every finished edit back to the library.
    ///
    /// Lifted out of the button that used to contain it: a hundred lines of
    /// dispatch groups and failure counting inside a `Button(action:)` is
    /// not something anyone can read past to see what the toolbar does.
    private func saveAll() {
        savingToLibrary = true
        DispatchQueue.global(qos: .utility).async {
            withPhotoLibrary {
                let group = DispatchGroup()
                var failures = 0
                let lock = NSLock()
                var firstFailureReason: String?

                for result in resultsModel.results {
                    group.enter()
                    LumaEditSaver.save(result, updateOriginals: updateOriginals) { success, error in
                        if !success {
                            lock.lock()
                            failures += 1
                            // Keep the first reason: a generic "couldn't
                            // save" tells the user nothing and us less.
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
                    } else {
                        Task { @MainActor in PlansOffer.editSaved() }
                        alertMessage = String(localized: "Your style edits have been saved to your Photos Library in the Luma Edits Album.")
                    }
                    showAlert = true
                    resultsModel.results.removeAll()
                }
            }
        }
    }

    var body: some View {
        // Screenshot automation: the editor scenes open the real editor on a
        // bundled sample, so what is captured is the shipping screen rather
        // than a mock-up of it.
        if ScreenshotMode.isActive, ScreenshotMode.scene == "paywall" {
            LumaPaywallSheet()
        } else if ScreenshotMode.isActive, ScreenshotMode.isGuideScene {
            NavigationStack { GuideView() }
        } else if ScreenshotMode.isActive, ScreenshotMode.isCullingScene {
            CullingView(isPresented: .constant(true), assets: [])
        } else if ScreenshotMode.isActive, ScreenshotMode.isSettingsScene {
            ConfigurationView(updateOriginals: $updateOriginals,
                              defaultIntensity: $defaultIntensity,
                              isConfigurationPresented: .constant(true),
                              isRefsPickerPresented: .constant(false))
        } else if ScreenshotMode.isActive,
           let section = ScreenshotMode.editorSection,
           let image = ScreenshotMode.editorImage {
            // The Ari door shows when Ari is installed, as it does on a real card; a
            // capture never hands anything over.
            AdjustmentsEditorView(image: image,
                                  payload: LumaEditPayload(recipe: ScreenshotMode.editorRecipe),
                                  initialSection: section,
                                  selectsFirstSpot: section == .retouch,
                                  photoStudio: PhotoStudioBridge(
                                    isAvailable: PhotoStudioHandoff.isAvailable {
                                        UIApplication.shared.canOpenURL($0)
                                    },
                                    handOff: { _ in }),
                                  onSave: { _ in })
        } else {
            mainContent
        }
    }

    private var mainContent: some View {
        NavigationStack {
            Group {
                if resultsModel.results.count == 0 {
                    WelcomeView(previousEditsModel: previousEditsModel,
                                onAddPhotos: { refImages.isEmpty ? openStyles() : openEdits() },
                                onOpenPrevious: { isDevelopedPickerPresented = true })
                } else {
                    ScrollViewReader { proxy in
                        List(resultsModel.results, id: \.id) { result in
                            EditCard(editCardId: result.id, resultsModel: resultsModel, isRefPickerPresented: $isRefPickerPresented,updateOriginals: $updateOriginals,  intensityAdjustmentIsPresented: $intensityAdjustmentIsPresented, isDone: $isEditingDone)
                        }
                        .accessibilityIdentifier("board")
                        .listStyle(PlainListStyle())
                        // A row the list has not built cannot take a recipe;
                        // bringing it on screen is what makes it exist.
                        .onChange(of: recipeCardToShow) { _, card in
                            guard let card else { return }
                            withAnimation { proxy.scrollTo(card, anchor: .center) }
                            recipeCardToShow = nil
                        }
                    }
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbar }
            .sheet(isPresented: $showingPlans) { LumaPaywallSheet() }
        }
        .onAppear {
            // Screenshot automation: land on the requested scene with bundled
            // sample content (no Photo Library access).
            if ScreenshotMode.isActive, ScreenshotMode.scene == "editor", resultsModel.results.isEmpty {
                resultsModel.results = PhotoStyleModel.placeholder().results
            }
            #if DEBUG
            // UI tests: a board of finished cards, backed by files on disk.
            if UITestMode.opensBoard, resultsModel.results.isEmpty {
                resultsModel.results = UITestFixtures.board()
            }
            #endif
            // Cold launch from the intent fallback: the request may be set
            // before onChange is observing.
            handleEditPickerRequestIfNeeded()
            routeIncomingRecipe()
        }
        .onChange(of: editPickerRouter.editPickerRequested) { _, _ in
            handleEditPickerRequestIfNeeded()
        }
        .onChange(of: recipeInbox.pending) { _, _ in
            routeIncomingRecipe()
        }
        // A recipe that arrived before any photo was developed waits for
        // the first one: the card's own match lands, then the recipe
        // replaces it.
        .onChange(of: developedCardIDs) { _, _ in
            routeIncomingRecipe()
        }
        .alert("Couldn't Read the Recipe",
               isPresented: Binding(get: { recipeInbox.failure != nil },
                                    set: { if !$0 { recipeInbox.failure = nil } })) {
            Button("OK", role: .cancel) { recipeInbox.failure = nil }
        } message: {
            Text(recipeInbox.failure ?? "")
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
            #if DEBUG
            if UITestMode.isActive {
                UITestPickerView(kind: .styles, isPresented: $isRefsPickerPresented) { adoptStyles($0) }
            } else {
                refsPicker
            }
            #else
            refsPicker
            #endif
        }
        .sheet(isPresented: $isCullPickerPresented) {
            #if DEBUG
            if UITestMode.isActive {
                UITestPickerView(kind: .photos, isPresented: $isCullPickerPresented) { picked in
                    guard !picked.isEmpty else { return }
                    // The picked photos stand for a burst: the bundled one.
                    cullRequest = CullRequest(assets: [], usesSampleBurst: true)
                }
            } else {
                cullPicker
            }
            #else
            cullPicker
            #endif
        }
        // Presented on the value, never on a Bool beside it.
        //
        // This was `.sheet(isPresented:)` reading `cullAssets`, which was
        // assigned on the line above the flag. SwiftUI builds the sheet's
        // content when the flag changes, and the assets had not landed yet —
        // so the first cull of a session analysed an empty array and
        // reported "Nothing to Cull". Choosing the same photos again worked,
        // because by then `cullAssets` held the previous selection. Exactly
        // the race the editor sheet already carries a comment about.
        .sheet(item: $cullRequest) { request in
            CullingView(isPresented: Binding(get: { cullRequest != nil },
                                             set: { if !$0 { cullRequest = nil } }),
                        assets: request.assets,
                        usesSampleBurst: request.usesSampleBurst,
                        onEditAsset: { identifier in
                            cullRequest = nil
                            developFromCull([identifier])
                        },
                        onEditKeepers: { identifiers in
                            cullRequest = nil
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
        .onChange(of: showAlert) { _, showing in if !showing { PlansOffer.center.calmMoment() } }
        .onChange(of: resultsModel.results.isEmpty) { _, empty in
            if empty { PlansOffer.center.calmMoment() } else { PlansOffer.center.startedSomething() }
        }
        .sheet(isPresented: $isEditsPickerPresented) {
            #if DEBUG
            if UITestMode.isActive {
                UITestPickerView(kind: .photos, isPresented: $isEditsPickerPresented) { picked in
                    // What the real picker leaves behind: one entry per photo.
                    selectedAssets = picked.map { _ in PHAsset() }
                    developPicked(picked)
                }
            } else {
                editsPicker
            }
            #else
            editsPicker
            #endif
        }
        .task {
            if UITestMode.isActive {
                // UI tests: the processing loop runs (that is the develop
                // flow under test), over the copies `develop` stored rather
                // than the library. No title migration, no Spotlight.
                #if DEBUG
                resultsModel.originalProvider = UITestFixtures.original(for:)
                #endif
            } else {
                // Screenshot automation: skip the background processing loop, which
                // touches the Photo Library (triggers the permission prompt).
                if ScreenshotMode.isActive { return }
                // One-shot migration: name all pre-existing styles with
                // Vision-generated titles (idempotent, background QoS).
                StyleTitleMigrator.runIfNeededInBackground()
                // Donate the current styles to Spotlight (App Intents IndexedEntity).
                StyleIndexer.reindex()
            }
            do {
                for try await _ in Every(.seconds(1)) {
                    resultsModel.processItems()
                }
            } catch {
                logger.error("Processing error: \(error.localizedDescription, privacy: .public)")
            }
        }
    }
    
    /// The photo picker for a cull.
    private var cullPicker: some View {
        PhotoPickerView(selectedImages: $cullAssets, isLoading: $cullLoading) { assets in
            guard !assets.isEmpty else { return }
            cullRequest = CullRequest(assets: assets)
        }
    }

    /// The photo picker for photos to develop.
    private var editsPicker: some View {
        PhotoPickerView(selectedImages: $selectedAssets, isLoading: $isEditsLoading) { assets in
            logger.debug("Assets picked: \(assets.count)")
            let images = assets.map { asset in
                return (asset.localIdentifier, PhotoLibraryManager.shared.fetchOriginal(for: asset))
            }
            developPicked(images)
        }
    }

    /// Develops a picked batch.
    func developPicked(_ images: [(String, UIImage?)]) {
        // Siri fallback: develop this batch with the style the intent
        // carried (instead of auto-match). PHPicker delegates run on
        // the main thread, so consuming here is safe.
        let pendingStyleID = editPickerRouter.consumePendingStyle()
        let pendingRef = pendingStyleID.flatMap {
            ImageManager.loadImagesFromDisk(folderName: "refs", ids: [$0]).first?.value
        }

        develop(images, styleID: pendingStyleID, ref: pendingRef)
    }

    /// The style photo picker.
    private var refsPicker: some View {
        PhotoPickerView(selectedImages: $selectedAssets, isLoading: $isRefsLoading) { assets in
            logger.debug("Assets picked: \(assets.count)")
            let images = assets.map { asset in
                return (asset.localIdentifier, PhotoLibraryManager.shared.fetchCurrent(for: asset, targetSize: CGSize(width: 512, height: 512)))
            }
            adoptStyles(images)
        }
    }

    /// Replaces the style library with freshly picked photos.
    func adoptStyles(_ images: [(String, UIImage?)]) {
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
                #if DEBUG
                // UI tests: fixed titles, not whatever Vision makes of them.
                if UITestMode.isActive {
                    UITestFixtures.titleStyles(Array(refImages.keys))
                    return
                }
                #endif
                // Generate descriptive titles for new styles, then keep
                // the Spotlight index in sync for App Intents.
                Task.detached(priority: .background) {
                    StyleTitleGenerator.nameStyles()
                    StyleIndexer.reindex()
                }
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
                StudioSource.forgetAll()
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
                #if DEBUG
                if UITestMode.isActive {
                    return (identifier, UITestFixtures.cullImage(for: identifier))
                }
                #endif
                guard let asset = PhotoLibraryManager.shared.asset(id: identifier) else {
                    return (identifier, nil)
                }
                return (identifier, PhotoLibraryManager.shared.fetchOriginal(for: asset))
            }
            develop(images)
        }
    }

    /// The cards a recipe could land on, in board order: developed ones,
    /// and ones no style could be found for — a recipe is exactly what
    /// such a card is missing, so it takes one straight away rather than
    /// sitting at "No matching style" while the recipe waits.
    private var developedCardIDs: [UUID] {
        resultsModel.results.filter { $0.isDeveloped || $0.cantRef }.map(\.id)
    }

    /// Chooses the card a waiting recipe belongs on: the selected card when
    /// it is ready, else the newest ready one. With nothing to put it on,
    /// asks for a photo and keeps the recipe for when it is ready.
    func routeIncomingRecipe() {
        guard recipeInbox.pending != nil else { return }
        let developed = resultsModel.results.filter { $0.isDeveloped || $0.cantRef }
        let target = developed.first { $0.id == resultsModel.selectedId } ?? developed.last
        if let target {
            LumaDiagnostics.log("recipe routed to card \(target.id.uuidString.prefix(8))", category: "recipe")
            recipeInbox.assign(to: target.id)
            recipeCardToShow = target.id
            return
        }
        // Nothing developed yet. A board with cards still matching will
        // have one shortly; an empty board needs a photo first, so the
        // picker opens and the recipe lands on whatever is picked once it
        // has developed. No alert in front of it: an alert and a sheet
        // asked for in the same pass fight over presentation, and the
        // sheet lost.
        guard resultsModel.results.isEmpty, !isEditsPickerPresented else { return }
        LumaDiagnostics.log("recipe waiting for a photo", category: "recipe")
        openEdits()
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
