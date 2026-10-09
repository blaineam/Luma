//
//  UITestFixtures.swift
//  Luma
//
//  What `-LumaUITestMode` (see UITestMode.swift) sets up and stands in for:
//  the scratch defaults, the seeded style library, the board of finished
//  cards, and the stand-ins for the Photos picker, saving and cull filing.
//
//  DEBUG ONLY — none of this is compiled into a Release build.
//

#if DEBUG
import SwiftUI
import UIKit

enum UITestFixtures {

    /// The seeded styles: id, bundled picture, and a fixed title, so nothing
    /// depends on what Vision makes of a picture on a given machine.
    static let styles: [(id: String, asset: String, title: String)] = [
        ("uitest-style-1", "refs-1", "Golden Hour"),
        ("uitest-style-2", "refs-2", "Blue Dusk"),
        ("uitest-style-3", "refs-3", "Forest Shade"),
    ]

    /// The photos the stand-in picker offers.
    static let photos: [(id: String, asset: String)] = [
        ("uitest-photo-1", "edit-1"),
        ("uitest-photo-2", "edit-2"),
        ("uitest-photo-3", "edit-3"),
    ]

    /// Runs first thing at launch, before any view reads the store.
    static func prepare() {
        guard UITestMode.isActive else { return }
        if UITestMode.resetsState {
            try? FileManager.default.removeItem(at: UITestMode.storageRoot)
            UserDefaults().removePersistentDomain(forName: UITestMode.defaultsSuiteName)
        }
        try? FileManager.default.createDirectory(at: UITestMode.storageRoot, withIntermediateDirectories: true)
        if let defaults = UserDefaults(suiteName: UITestMode.defaultsSuiteName) {
            LumaSettings.defaults = defaults
        }
        UIView.setAnimationsEnabled(false)
        if UITestMode.seedsStyles || UITestMode.opensBoard {
            seedStyles()
        }
        if let style = UITestMode.requestedEditPickerStyle {
            EditPickerRouter.shared.requestEditPicker(styleID: style.isEmpty ? nil : style)
        }
    }

    /// Writes the seeded styles into the scratch library, once.
    static func seedStyles() {
        let present = Set(ImageManager.styleIds(folderName: LumaStorage.styleFolder))
        for style in styles where !present.contains(style.id) {
            guard let image = UIImage(named: style.asset)?.scaleImage(toWidth: 512) else { continue }
            ImageManager.saveImagesToDisk([style.id: image], folderName: LumaStorage.styleFolder)
            ImageManager.setStyleTitle(style.title, source: .user, for: style.id, folderName: LumaStorage.styleFolder)
        }
    }

    /// Gives styles picked through the stand-in picker their fixed titles,
    /// instead of asking Vision (which differs between Simulator and Mac).
    static func titleStyles(_ ids: [String]) {
        for id in ids {
            guard let style = styles.first(where: { $0.id == id }) else { continue }
            ImageManager.setStyleTitle(style.title, source: .user, for: id, folderName: LumaStorage.styleFolder)
        }
    }

    /// A worked recipe, so the cards have sliders to show and something to
    /// export.
    static var boardRecipe: LumaRecipe {
        var base = LumaAdjustments()
        base.exposure = 0.2
        base.contrast = 0.15
        base.vibrance = 0.2
        return LumaRecipe(base: base)
    }

    /// Three finished cards, each with its photo and result on disk so the
    /// editor and the re-render read from the store, never from Photos.
    static func board() -> [PhotoStyle] {
        ImageManager.clearImagesOnDisk(folderName: "edits")
        ImageManager.clearImagesOnDisk(folderName: "developed")
        var cards: [PhotoStyle] = []
        for (index, style) in styles.enumerated() {
            let photo = photos[index]
            guard let edit = UIImage(named: photo.asset),
                  let developed = UIImage(named: "developed-\(index + 1)") else { continue }
            var recipe = boardRecipe
            if index == 1 {
                // One card with a mask, so Export names what it leaves out.
                var layer = MaskedLayer(mask: LumaMask(kind: .linearGradient))
                layer.adjustments.exposure = -0.2
                recipe.layers = [layer]
            }
            let card = PhotoStyle(assetId: nil,
                                  refId: style.id,
                                  ref: UIImage(named: style.asset)?.scaleImage(toWidth: 256),
                                  edit: edit.scaleImage(toWidth: 256),
                                  developed: developed.scaleImage(toWidth: 640),
                                  recipe: recipe,
                                  intensity: 70)
            ImageManager.saveImagesToDisk([card.id.uuidString: edit], folderName: "edits")
            ImageManager.saveImagesToDisk([card.id.uuidString: developed], folderName: "developed")
            cards.append(card)
        }
        return cards
    }

    /// A card's original in UI-test mode: the copy `develop` stored, never
    /// the library.
    static func original(for style: PhotoStyle) -> UIImage? {
        ImageManager.loadImagesFromDisk(folderName: "edits", ids: [style.id.uuidString]).first?.value
    }

    /// The bundled picture behind one of culling's sample-burst ids
    /// (`sample-<subject>-<frame>`; see `CullingModel.measureSampleBurst`).
    static func cullImage(for identifier: String) -> UIImage? {
        let parts = identifier.split(separator: "-")
        guard parts.count == 3, parts[0] == "sample", let subject = Int(parts[1]) else { return nil }
        let sources = ["edit-6", "edit-5"]
        guard sources.indices.contains(subject) else { return nil }
        return UIImage(named: sources[subject])
    }

    /// Error used when `-LumaUITestSaveFails` makes a save fail.
    static let saveError = LumaPhotoEditorError.writeFailed("UI test")

    /// Culling's two library operations, succeeding without a library.
    struct CullLibrary: CullFilingLibrary {
        func favourite(ids: [String], completion: @escaping (Int) -> Void) {
            DispatchQueue.main.async { completion(ids.count) }
        }
        func addPhotos(ids: [String], toAlbum name: String, completion: @escaping (Bool) -> Void) {
            DispatchQueue.main.async { completion(!UITestMode.failsSaves) }
        }
    }
}

/// The stand-in for the system photo picker: bundled pictures, chosen by
/// tapping, handed to the same code the real picker's result goes to.
struct UITestPickerView: View {
    enum Kind { case styles, photos }
    let kind: Kind
    @Binding var isPresented: Bool
    let onPick: ([(String, UIImage?)]) -> Void

    @State private var chosen: Set<String> = []

    private var items: [(id: String, asset: String)] {
        switch kind {
        case .styles: return UITestFixtures.styles.map { ($0.id, $0.asset) }
        case .photos: return UITestFixtures.photos
        }
    }

    var body: some View {
        NavigationStack {
            List {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                    Button {
                        if chosen.contains(item.id) { chosen.remove(item.id) } else { chosen.insert(item.id) }
                    } label: {
                        HStack {
                            Image(uiImage: UIImage(named: item.asset) ?? UIImage())
                                .resizable().scaledToFill()
                                .frame(width: 44, height: 44).clipped()
                            Text(verbatim: "Sample \(index + 1)")
                            Spacer()
                            if chosen.contains(item.id) {
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                    .accessibilityIdentifier("uitestPickerItem-\(index + 1)")
                    .accessibilityValue(chosen.contains(item.id) ? "chosen" : "")
                }
            }
            .navigationTitle(Text(verbatim: "Test Picker"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { isPresented = false } label: { Text(verbatim: "Cancel") }
                        .accessibilityIdentifier("uitestPickerCancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        let picked = items.filter { chosen.contains($0.id) }
                            .map { ($0.id, UIImage(named: $0.asset)) }
                        isPresented = false
                        onPick(picked)
                    } label: { Text(verbatim: "Choose") }
                        .accessibilityIdentifier("uitestPickerChoose")
                }
            }
        }
    }
}
#endif
