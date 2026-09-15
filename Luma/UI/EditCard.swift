//
//  EditCard.swift
//  Luma
//
//  Created by Blaine Miller on 1/26/25.
//

import SwiftUI
import Photos
import UIKit
import os
import UniformTypeIdentifiers

private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "com.blainemiller.Luma", category: "EditCard")

/// What the editor sheet needs, as one value. Presenting on the value
/// itself is what keeps the sheet from being built before the photo is
/// ready — see the `.sheet(item:)` below.
private struct EditorRequest: Identifiable {
    let id = UUID()
    let image: UIImage
    let payload: LumaEditPayload?
}

struct EditCard: View {
    var editCardId: UUID
    @ObservedObject var resultsModel: PhotoStyleModel
    @Binding var isRefPickerPresented: Bool
    @Binding var updateOriginals: Bool
    @Binding var intensityAdjustmentIsPresented: Bool
    @Binding var isDone: Bool
    @State private var isVisible = false
    @State private var showTools: Bool = false
    @State private var editorRequest: EditorRequest?
    @State private var saveFailure: String?
    
    var body: some View {
        // The row modifiers sit on the outside, applying to both branches.
        //
        // They used to be inside the `if let`, and the empty branch was a
        // bare Spacer() carrying none of them. A row whose style is not
        // resolved on the first layout pass rendered that Spacer, the list
        // recorded its (zero) insets, and swapping in the real card later
        // did not re-record them — so the first card sat ~45pt left of
        // every other one and hung off both edges, permanently.
        Group {
            if let selectedPhotoStyle = resultsModel.get(id: editCardId) {
                card(for: selectedPhotoStyle)
            } else {
                Color.clear.frame(height: Self.minimumRowHeight)
            }
        }
        .frame(maxWidth: .infinity)
        .listRowSeparator(.hidden)
        .listRowInsets(EdgeInsets(top: LumaDesign.Space.tight,
                                  leading: LumaDesign.Space.snug,
                                  bottom: LumaDesign.Space.tight,
                                  trailing: LumaDesign.Space.snug))
        .selectionDisabled()
        .listRowBackground(Color.clear)
    }

    private func card(for selectedPhotoStyle: PhotoStyle) -> some View {
            VStack(spacing: 0) {
            // Outside the card's own button: "Adjust" reads as an action, so
            // it has to be one. Nested inside, every tap on it would have
            // gone to the card and toggled the tool strip instead.
            captionRow(selectedPhotoStyle)
            Button {
                if isDone {
                    showTools.toggle()
                }
            } label: {
                VStack(spacing: 0) {
                    // Original and style on the left, the result on the
                    // right — the app's whole proposition in one row. It
                    // survives from the old card; what changes is that the
                    // three are now labelled, sized from the scale rather
                    // than from `width * 1/3 - 20`, and the result is shown
                    // whole instead of centre-cropped to a fixed box.
                    // Measured rather than flexible. A resizable image
                    // proposes its own (very large) ideal size, and
                    // `maxWidth: .infinity` cannot clamp a proposal that is
                    // unbounded — so the list sized each row to its content
                    // and the first card came out 418pt wide on a 393pt
                    // screen, starting at x-8. GeometryReader hands down a
                    // definite width, which leaves nothing to negotiate.
                    GeometryReader { geometry in
                        let paneWidth = max(geometry.size.width - Self.chipWidth
                                            - LumaDesign.Space.snug, 0)
                        HStack(spacing: LumaDesign.Space.snug) {
                            VStack(spacing: LumaDesign.Space.snug) {
                                sourceChip(selectedPhotoStyle)
                                styleChip(selectedPhotoStyle)
                            }
                            .frame(width: Self.chipWidth)
                            .clipped()

                            resultPane(selectedPhotoStyle)
                                .frame(width: paneWidth)
                        }
                    }
                    .frame(height: rowHeight(for: selectedPhotoStyle))

                    if showTools {
                            VStack(spacing: 0) {
                                HStack(spacing: 0) {
                                    Button(action: {
                                        showTools.toggle()
                                        DispatchQueue.global(qos: .userInitiated).async {
                                            let develops = ImageManager.loadImagesFromDisk(folderName: "developed", ids: [selectedPhotoStyle.id.uuidString])
                                            if develops.count > 0, let developed = develops.first{
                                                DispatchQueue.main.async {
                                                    if let imageData = developed.value.pngData() {
                                                        UIPasteboard.general.setItems(
                                                            [[UTType.png.identifier: imageData]],
                                                            options: [.expirationDate: Date().addingTimeInterval(60)]
                                                        )
                                                    }
                                                }
                                            }
                                        }
                                    }) {
                                        VStack {
                                            Image(systemName: "document.on.document").imageScale(.large)
                                            Text("Copy").font(.caption)
                                        }
                                        .frame(width: 42, height: 42)
                                        .padding(.vertical, 4)
                                        .padding(.horizontal, 8)
                                        .background(Color.green)
                                        .foregroundColor(Color(UIColor.systemBackground))
                                        .cornerRadius(8)
                                    }
                                    Spacer()
                                    Button(action: {
                                        showTools.toggle()
                                        DispatchQueue.global(qos: .userInitiated).async {
                                            PhotoLibraryManager.shared.requestPhotoLibraryAuthorization { allowed in
                                                guard allowed, let result = resultsModel.get(id: selectedPhotoStyle.id) else { return }
                                                LumaEditSaver.save(result, updateOriginals: updateOriginals) { success, error in
                                                    if success {
                                                        AppStoreRatingManager.shared.incrementSignificantActionCount()
                                                        AppStoreRatingManager.shared.requestReviewIfAppropriate()
                                                    } else {
                                                        // Previously this only wrote to the log,
                                                        // so a failed save looked exactly like a
                                                        // successful one from the outside.
                                                        DispatchQueue.main.async {
                                                            saveFailure = error?.localizedDescription
                                                                ?? String(localized: "Luma couldn't save this edit.")
                                                        }
                                                    }
                                                }
                                            }
                                        }
                                    }) {
                                        VStack {
                                            Image(systemName: "square.and.arrow.up").imageScale(.large)
                                            Text("Save").font(.caption)
                                        }
                                        .frame(width: 42, height: 42)
                                        .padding(.vertical, 4)
                                        .padding(.horizontal, 8)
                                        .background(Color(UIColor(.accentColor)))
                                        .foregroundColor(Color(.systemBackground))
                                        .cornerRadius(8)
                                    }
                                    Spacer()
                                    Button(action: {
                                        showTools.toggle()
                                        resultsModel.selectedId = selectedPhotoStyle.id
                                        openEditor(for: selectedPhotoStyle)
                                    }) {
                                        VStack {
                                            Image(systemName: "slider.horizontal.below.square.filled.and.square").imageScale(.large)
                                            Text("Adjust").font(.caption)
                                        }
                                        .frame(width: 42, height: 42)
                                        .padding(.vertical, 4)
                                        .padding(.horizontal, 8)
                                        .background(Color.blue)
                                        .foregroundColor(Color(.systemBackground))
                                        .cornerRadius(8)
                                    }
                                    Spacer()
                                    Button(action: {
                                        showTools.toggle()
                                        DispatchQueue.main.async {
                                            exportAdjustments(for: selectedPhotoStyle)
                                        }
                                    }) {
                                        VStack {
                                            Image(systemName: "square.and.arrow.up.on.square").imageScale(.large)
                                            Text("Export").font(.caption)
                                        }
                                        .frame(width: 42, height: 42)
                                        .padding(.vertical, 4)
                                        .padding(.horizontal, 8)
                                        .background(Color.orange)
                                        .foregroundColor(Color(.systemBackground))
                                        .cornerRadius(8)
                                    }
                                    Spacer()
                                    Button(action: {
                                        resultsModel.remove(id: selectedPhotoStyle.id)
                                    }) {
                                        VStack {
                                            Image(systemName:"trash")
                                            Text("Delete").font(.caption)
                                        }
                                        .frame(width: 42, height: 42)
                                        .padding(.vertical, 4)
                                        .padding(.horizontal, 8)
                                        .background(Color.red)
                                        .foregroundColor(Color(.systemBackground))
                                        .cornerRadius(8)
                                    }
                                }
                                Spacer()
                                Text(verbatim: .init(format: "Change Intensity: %.0f%%", selectedPhotoStyle.intensity)).font(.body)
                                Slider(value: Binding<Double>(get: { Double(resultsModel.get(id: selectedPhotoStyle.id)?.intensity ?? 50.0) }, set: { value in
                                    resultsModel.updateIntensity(id: selectedPhotoStyle.id, newIntensity: Float(value))
                                }), in: 0.0...100.0, step: 10.0) { editing in
                                    if !editing, let result = resultsModel.get(id: selectedPhotoStyle.id) {
                                        rerender(result)
                                    }
                                }
                            }
                            .padding(.init(top: 6, leading: 12, bottom: 6, trailing: 12))
                            //.background(Color(UIColor.secondarySystemBackground))
                            .frame(maxWidth: .infinity)
                            .frame(height: Self.toolStripHeight, alignment: .bottom)
                        }
                    }
                }
                .buttonStyle(.plain)
                .frame(height: rowHeight(for: selectedPhotoStyle) + (showTools ? Self.toolStripHeight : 0))
            }
            .onAppear {
                isVisible = true
            }
            // Bound to the value, not to a separate Bool: a
            // `.sheet(isPresented:)` whose content reads a *different* piece
            // of state races it, and SwiftUI builds the sheet body once with
            // the image still nil — which is why the editor came up blank the
            // first time and was fine after.
            .alert("Couldn't Save", isPresented: Binding(get: { saveFailure != nil },
                                                         set: { if !$0 { saveFailure = nil } })) {
                Button("OK", role: .cancel) { saveFailure = nil }
            } message: {
                Text(saveFailure ?? "")
            }
            .sheet(item: $editorRequest) { request in
                AdjustmentsEditorView(image: request.image,
                                      payload: request.payload,
                                      onSave: { saved in applyEditorResult(saved) })
            }
    }
    

    /// The card's fixed sizes, in one place rather than derived from the
    /// screen width by arithmetic. `geometry.size.width * 1 / 3 - 20` was
    /// three numbers nobody could justify and a layout that changed shape
    /// on every device.
    static let chipWidth: CGFloat = 92
    static let toolStripHeight: CGFloat = 140
    /// Bounds on how tall a row may get. A panorama must not collapse to a
    /// slot and a tall portrait must not take the whole screen.
    private static let minimumRowHeight: CGFloat = 210
    private static let maximumRowHeight: CGFloat = 360

    /// The row is as tall as the photo needs.
    ///
    /// A fixed height cannot be right for both a 3:2 landscape and a 4:5
    /// portrait: locking it meant either cropping the result — the one thing
    /// the card exists to show — or letterboxing it into bands of dead black
    /// taller than the photo itself. Neither is acceptable for a picture you
    /// are being asked to judge, so the row gives way instead.
    private func rowHeight(for style: PhotoStyle) -> CGFloat {
        guard let size = style.developed?.size, size.width > 0, size.height > 0 else {
            return Self.minimumRowHeight
        }
        // The pane's width is whatever is left beside the chip column, which
        // is not known here; the screen's width is close enough to pick a
        // height from, and the clamp covers the error either way.
        let paneWidth = UIScreen.main.bounds.width
            - Self.chipWidth - LumaDesign.Space.snug * 3
        let height = paneWidth * (size.height / size.width)
        return min(max(height, Self.minimumRowHeight), Self.maximumRowHeight)
    }

    private func chipHeight(for style: PhotoStyle) -> CGFloat {
        (rowHeight(for: style) - LumaDesign.Space.snug) / 2
    }

    /// The photo as shot.
    private func sourceChip(_ style: PhotoStyle) -> some View {
        labelledChip(String(localized: "Original"), height: chipHeight(for: style)) {
            Image(uiImage: style.edit ?? UIImage())
                .resizable()
                .scaledToFill()
                .opacity(isVisible ? 1 : 0)
                .animation(.easeIn(duration: 0.3), value: isVisible)
        }
    }

    /// The reference its look was fitted from.
    @ViewBuilder
    private func styleChip(_ style: PhotoStyle) -> some View {
        if style.cantRef {
            labelledChip(String(localized: "Style"), height: chipHeight(for: style)) {
                placeholder("exclamationmark.triangle", spinning: false)
            }
        } else if style.ref == nil {
            labelledChip(String(localized: "Style"), height: chipHeight(for: style)) {
                placeholder("magnifyingglass", spinning: true)
            }
        } else {
            labelledChip(String(localized: "Style"), height: chipHeight(for: style)) {
                Image(uiImage: style.ref ?? UIImage())
                    .resizable()
                    .scaledToFill()
                    .opacity(isVisible ? 1 : 0)
                    .animation(.easeInOut(duration: 0.3).delay(0.3), value: isVisible)
            }
        }
    }

    /// The developed photo.
    ///
    /// Shown whole rather than centre-cropped: this is the thing the card
    /// exists to show, and a portrait photo squeezed into a landscape box
    /// misrepresents the edit being judged.
    @ViewBuilder
    private func resultPane(_ style: PhotoStyle) -> some View {
        Group {
            if style.cantDevelop {
                placeholder("exclamationmark.triangle", spinning: false)
            } else if style.developed == nil {
                placeholder("gearshape.fill", spinning: true)
            } else {
                Image(uiImage: style.developed ?? UIImage())
                    .resizable()
                    .scaledToFill()
                    .opacity(isVisible ? 1 : 0)
                    .animation(.easeInOut(duration: 0.3).delay(0.6), value: isVisible)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // clipShape alone clips the drawing but not the layout: a
        // scaledToFill image still proposes its overflowing size, and the
        // row grew wider than the screen with the card hanging off both
        // edges. .clipped() is what stops it participating in layout.
        .clipped()
        .lumaPhotoGround()
        .clipShape(RoundedRectangle(cornerRadius: LumaDesign.Radius.medium))
    }

    /// A small tile that says what it is.
    ///
    /// Without the label the two chips are simply two pictures, and which
    /// one is the photo and which is the look being copied is exactly what
    /// a first-time reader cannot work out.
    private func labelledChip(_ title: String, height: CGFloat,
                              @ViewBuilder content: () -> some View) -> some View {
        content()
            .frame(width: Self.chipWidth, height: height)
            .clipped()
            .overlay(alignment: .bottomLeading) {
                Text(title)
                    .font(.caption2.weight(.medium))
                    .padding(.horizontal, LumaDesign.Space.hairline + 2)
                    .padding(.vertical, 2)
                    .background(.ultraThinMaterial, in: Capsule())
                    .padding(LumaDesign.Space.hairline)
            }
            .clipShape(RoundedRectangle(cornerRadius: LumaDesign.Radius.small))
    }

    private func placeholder(_ symbol: String, spinning: Bool) -> some View {
        Image(systemName: symbol)
            .imageScale(.large)
            .foregroundStyle(.secondary)
            .symbolEffect(.rotate.clockwise.wholeSymbol, options: .repeat(.continuous), isActive: spinning)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(UIColor.secondarySystemBackground))
    }

    /// Height of the caption row, so the card's fixed frame can account for
    /// it in one place rather than two numbers drifting apart.
    static let captionHeight: CGFloat = 34

    /// What this shot is and where it has got to.
    ///
    /// The card used to be three unlabelled thumbnails: the original, the
    /// style it was matched against, and the result, with nothing saying
    /// which was which or whether it had finished. Naming them is most of
    /// the difference between a row you can read at a glance and one you
    /// have to decode.
    private func captionRow(_ selectedPhotoStyle: PhotoStyle) -> some View {
        HStack(spacing: LumaDesign.Space.tight) {
            Image(systemName: statusSymbol(selectedPhotoStyle))
                .font(.footnote)
                .foregroundStyle(statusTint(selectedPhotoStyle))
                .symbolEffect(.pulse, options: .repeat(.continuous), isActive: !isFinished(selectedPhotoStyle))

            if let name = styleName(selectedPhotoStyle) {
                Text(name)
                    .font(LumaDesign.Face.section)
                    .lineLimit(1)
            }

            if selectedPhotoStyle.isDeveloped {
                Text(verbatim: "\(Int(selectedPhotoStyle.intensity))%")
                    .font(LumaDesign.Face.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: LumaDesign.Space.hairline)

            if selectedPhotoStyle.isDeveloped {
                // The way into the editor, said out loud. It was previously
                // reachable only by tapping the card to reveal a tool strip,
                // which is not a thing anyone discovers.
                Button {
                    openEditor(for: selectedPhotoStyle)
                } label: {
                    Label("Adjust", systemImage: "slider.horizontal.3")
                        .font(LumaDesign.Face.caption)
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color.accentColor)
            } else {
                Text(statusText(selectedPhotoStyle))
                    .font(LumaDesign.Face.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(height: Self.captionHeight)
    }

    private func isFinished(_ selectedPhotoStyle: PhotoStyle) -> Bool {
        selectedPhotoStyle.isDeveloped || selectedPhotoStyle.cantDevelop
    }

    /// The style's name, when it has one worth showing.
    ///
    /// Returns nil rather than a generic stand-in: "Matched style" repeated
    /// down eighteen rows is noise wearing the costume of information, and
    /// the status symbol beside it already says the same thing.
    private func styleName(_ selectedPhotoStyle: PhotoStyle) -> String? {
        if let refId = selectedPhotoStyle.refId,
           let title = ImageManager.styleMetadata(folderName: "refs")[refId]?.title,
           !title.isEmpty {
            return title
        }
        if selectedPhotoStyle.cantRef { return String(localized: "No matching style") }
        return nil
    }

    private func statusSymbol(_ selectedPhotoStyle: PhotoStyle) -> String {
        if selectedPhotoStyle.cantDevelop || selectedPhotoStyle.cantRef { return "exclamationmark.triangle" }
        if selectedPhotoStyle.isDeveloped { return "checkmark.circle.fill" }
        return "circle.dotted"
    }

    private func statusTint(_ selectedPhotoStyle: PhotoStyle) -> Color {
        if selectedPhotoStyle.cantDevelop || selectedPhotoStyle.cantRef { return .orange }
        if selectedPhotoStyle.isDeveloped { return .accentColor }
        return .secondary
    }

    private func statusText(_ selectedPhotoStyle: PhotoStyle) -> String {
        if selectedPhotoStyle.cantDevelop { return String(localized: "Couldn't develop") }
        if selectedPhotoStyle.cantRef { return String(localized: "No style matched") }
        if selectedPhotoStyle.ref == nil { return String(localized: "Matching…") }
        return String(localized: "Developing…")
    }

    // MARK: - Editor

    /// The recipe currently on this card, packaged for the editor.
    private func payload(for id: UUID) -> LumaEditPayload? {
        guard let style = resultsModel.get(id: id) else { return nil }
        return LumaEditPayload(recipe: style.recipe,
                               styleIdentifier: style.refId,
                               styleTitle: ImageManager.styleMetadata(folderName: "refs")[style.refId ?? ""]?.title,
                               intensity: style.intensity)
    }

    /// Opens the slider editor. The original is fetched at a working size
    /// rather than full resolution — the editor previews at 1600px and
    /// re-renders the full image only when the edit is saved.
    private func openEditor(for style: PhotoStyle) {
        DispatchQueue.global(qos: .userInitiated).async {
            let source: UIImage?
            if let asset = PhotoLibraryManager.shared.asset(id: style.assetId ?? "") {
                source = PhotoLibraryManager.shared.fetchOriginal(for: asset,
                                                                  targetSize: CGSize(width: 2048, height: 2048))
            } else {
                source = ImageManager.loadImagesFromDisk(folderName: "edits", ids: [style.id.uuidString]).first?.value
                    ?? style.edit
            }
            guard let source else { return }
            let request = EditorRequest(image: source, payload: payload(for: style.id))
            DispatchQueue.main.async {
                editorRequest = request
            }
        }
    }

    /// Takes the editor's result back into the card and re-renders the
    /// thumbnail from the new recipe.
    private func applyEditorResult(_ payload: LumaEditPayload) {
        resultsModel.updateRecipe(id: editCardId, payload.recipe, intensity: payload.intensity)
        if let refId = payload.styleIdentifier,
           let refImage = ImageManager.loadImagesFromDisk(folderName: "refs", ids: [refId]).first?.value {
            resultsModel.updateRef(id: editCardId, newRef: refImage.scaleImage(toWidth: 256), refId: refId)
        }
        guard var updated = resultsModel.get(id: editCardId) else { return }
        updated.recipe = payload.recipe
        updated.intensity = payload.intensity
        rerender(updated)
    }

    /// Re-renders the developed image for a card from its current recipe.
    /// Nothing about this is a re-match: the sliders are the state, so a new
    /// intensity is a new render of the same numbers.
    private func rerender(_ style: PhotoStyle) {
        DispatchQueue.main.async {
            resultsModel.updateDeveloped(id: style.id, newDeveloped: nil, cantDevelop: false)
        }
        DispatchQueue.global(qos: .userInitiated).async {
            autoreleasepool {
                let source: UIImage?
                if let asset = PhotoLibraryManager.shared.asset(id: style.assetId ?? "") {
                    source = PhotoLibraryManager.shared.fetchOriginal(for: asset)
                } else {
                    source = ImageManager.loadImagesFromDisk(folderName: "edits", ids: [style.id.uuidString]).first?.value
                }
                guard let source,
                      let developed = LumaRenderer.shared.render(style.recipe.scaled(by: style.intensity / 100), on: source, masks: MaskCache()) else {
                    DispatchQueue.main.async {
                        resultsModel.updateDeveloped(id: style.id, newDeveloped: nil, cantDevelop: true)
                    }
                    return
                }
                ImageManager.saveImagesToDisk([style.id.uuidString: developed], folderName: "developed")
                DispatchQueue.main.async {
                    resultsModel.updateDeveloped(id: style.id, newDeveloped: developed.scaleImage(toWidth: 640))
                }
            }
        }
    }

    /// Exports the fitted recipe. These are real interchange formats, not a
    /// screenshot of the sliders: the XMP drops straight into Lightroom, and
    /// the .cube is generated by running an identity lattice through Luma's
    /// own renderer so it matches what is on screen.
    private func exportAdjustments(for photoStyle: PhotoStyle) {
        let recipe = photoStyle.recipe.scaled(by: photoStyle.intensity / 100)
        let adjustments = recipe.base
        guard !adjustments.isIdentity else { return }
        let styleTitle = ImageManager.styleMetadata(folderName: "refs")[photoStyle.refId ?? ""]?.title
            ?? String(localized: "Luma Style")

        // Neither Camera Raw settings nor a LUT can express "only here":
        // say so rather than handing over an export that quietly isn't the
        // edit on screen.
        // Neither format has anywhere to put a local edit, so name what is
        // being left behind rather than exporting a quiet half-edit.
        let maskCount = recipe.activeLayers.count
        let spotCount = recipe.activeRetouch.count
        let message: String
        switch (maskCount, spotCount) {
        case (0, 0):
            message = String(localized: "Choose export format:")
        case (0, _):
            message = String(localized: "Choose export format. These formats can't carry retouching, so the \(spotCount) repaired spots in this edit won't be included.")
        case (_, 0):
            message = String(localized: "Choose export format. These formats can't carry masks, so the \(maskCount) masked adjustments in this edit won't be included.")
        default:
            message = String(localized: "Choose export format. These formats can't carry masks or retouching, so the \(maskCount) masked adjustments and \(spotCount) repaired spots in this edit won't be included.")
        }

        let alert = UIAlertController(title: String(localized: "Export Adjustments"),
                                      message: message,
                                      preferredStyle: .actionSheet)

        alert.addAction(UIAlertAction(title: String(localized: "Adobe Lightroom (XMP)"), style: .default) { _ in
            shareText(adjustments.toCameraRawXMP(), filename: "luma-adjustments.xmp")
        })
        alert.addAction(UIAlertAction(title: String(localized: "3D LUT (.cube)"), style: .default) { _ in
            DispatchQueue.global(qos: .userInitiated).async {
                let cube = adjustments.toCubeLUT(title: styleTitle)
                DispatchQueue.main.async {
                    guard let cube else { return }
                    shareText(cube, filename: "luma-style.cube")
                }
            }
        })
        alert.addAction(UIAlertAction(title: String(localized: "JSON Parameters"), style: .default) { _ in
            if let json = adjustments.toJSONString() {
                shareText(json, filename: "luma-parameters.json")
            }
        })
        alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))

        if let windowScene = UIApplication.shared.connectedScenes.first as? UIWindowScene,
           let window = windowScene.windows.first {
            if let popover = alert.popoverPresentationController {
                popover.sourceView = window.rootViewController?.view
                popover.sourceRect = CGRect(x: window.bounds.midX, y: window.bounds.midY, width: 0, height: 0)
            }
            window.rootViewController?.present(alert, animated: true)
        }
    }

    private func shareText(_ text: String, filename: String) {
        let uniqueFilename = "\(UUID().uuidString)_\(filename)"
        let tempURL = FileManager.default.temporaryDirectory.appendingPathComponent(uniqueFilename)

        do {
            try text.write(to: tempURL, atomically: true, encoding: .utf8)
            try (tempURL as NSURL).setResourceValue(URLFileProtection.complete, forKey: .fileProtectionKey)

            let activityVC = UIActivityViewController(activityItems: [tempURL], applicationActivities: nil)
            activityVC.completionWithItemsHandler = { _, _, _, _ in
                try? FileManager.default.removeItem(at: tempURL)
            }

            if let windowScene = UIApplication.shared.connectedScenes.first as? UIWindowScene,
               let window = windowScene.windows.first {

                // For iPad compatibility
                if let popover = activityVC.popoverPresentationController {
                    popover.sourceView = window.rootViewController?.view
                    popover.sourceRect = CGRect(x: window.bounds.midX, y: window.bounds.midY, width: 0, height: 0)
                }

                window.rootViewController?.present(activityVC, animated: true)
            }
        } catch {
            logger.error("Failed to create export file: \(error.localizedDescription, privacy: .public)")
        }
    }
}

#Preview {
    struct PreviewWrapper: View {
        @State var id = UUID()
        @StateObject var model = PhotoStyleModel()
        var body: some View {
            List {
                ForEach(model.results) { result in
                    EditCard(editCardId: result.id, resultsModel: model, isRefPickerPresented: .constant(false), updateOriginals: .constant(true), intensityAdjustmentIsPresented: .constant(false), isDone: .constant(true))
                }
            }.onAppear() {
                model.append(PhotoStyle(id: id, ref: UIImage(named: "refs-1"), edit: UIImage(named: "edit-1"), developed: UIImage(named: "developed-1"), intensity: 100.0))
            }
        }
    }
    return PreviewWrapper()
}
