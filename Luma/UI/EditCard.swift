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
    var id = UUID()
    let image: UIImage
    let payload: LumaEditPayload?
}

/// The width the card's row actually got, reported from a background so the
/// measurement cannot change what it measures.
private struct RowWidthKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

struct EditCard: View {
    var editCardId: UUID
    @ObservedObject var resultsModel: PhotoStyleModel
    @Binding var isRefPickerPresented: Bool
    @Binding var updateOriginals: Bool
    @Binding var intensityAdjustmentIsPresented: Bool
    @State private var rowWidth: CGFloat = 0
    @Binding var isDone: Bool
    @State private var isVisible = false
    @State private var editorRequest: EditorRequest?
    @State private var saveFailure: String?
    @ObservedObject private var studioReturn = PhotoStudioReturn.shared
    @ObservedObject private var recipeInbox = RecipeInbox.shared
    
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
                Color.clear.frame(height: 210)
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
            // Not a button any more. Tapping the photo used to reveal a
            // strip of actions laid over it — actions you could not read,
            // because they were translucent over a photograph, and could not
            // reliably hit, because they overlapped the picture and each
            // other. They live in the caption's menu now, where they are
            // opaque, legible and out of the way.
            Group {
                    // Original and style on the left, the result on the
                    // right — the app's whole proposition in one row. It
                    // survives from the old card; what changes is that the
                    // three are now labelled, sized from the scale rather
                    // than from `width * 1/3 - 20`, and the result is shown
                    // whole instead of centre-cropped to a fixed box.
                    // Height comes from the photo, not from arithmetic.
                    //
                    // This used to compute a row height from
                    // `UIScreen.main.bounds.width`, which is not the width
                    // the pane actually gets — the list insets it — so the
                    // number was always a little wrong. The chips were sized
                    // from that number and the result image from its real
                    // width, so their top and bottom edges never lined up,
                    // and the intensity slider below was positioned against
                    // a height the content did not have, so it drew over the
                    // picture.
                    //
                    // Every size in the row comes from one measurement (the
                    // width the row is offered) and one fact about the photo
                    // (its shape), so the chip column and the result are the
                    // same height by construction. The result pane used to be
                    // a fixed 4:3 box with the photo fitted inside it: any
                    // other shape left bands of photo ground above and below
                    // the picture, which on a dark window read as the chips
                    // being taller than the photo beside them.
                    let metrics = Self.rowMetrics(available: rowWidth,
                                                  aspect: Self.photoAspect(selectedPhotoStyle))
                    HStack(alignment: .top, spacing: LumaDesign.Space.snug) {
                        VStack(spacing: LumaDesign.Space.snug) {
                            sourceChip(selectedPhotoStyle)
                            styleChip(selectedPhotoStyle)
                        }
                        .frame(width: metrics.chipWidth, height: metrics.height)

                        resultPane(selectedPhotoStyle)
                            .frame(width: metrics.paneWidth, height: metrics.height)
                    }
                    // Centred in whatever is left over — past the width cap on
                    // a wide window, or beside a portrait that hit the height
                    // cap — rather than stretched to it. `minWidth: 0`
                    // matters: without it a flexible frame takes its child's
                    // width as the floor, so a row laid out for a wide window
                    // measured its own width back and never shrank with it.
                    .frame(minWidth: 0, maxWidth: .infinity)
                    // Measured from the back of the full-width frame, where it
                    // reports what the row is offered and cannot be changed by
                    // the sizes it drives.
                    .background(
                        GeometryReader { proxy in
                            Color.clear.preference(key: RowWidthKey.self,
                                                   value: proxy.size.width)
                        }
                    )
                    .onPreferenceChange(RowWidthKey.self) { rowWidth = $0 }
                }

                // The one control that has to be inline, because a slider
                // cannot live in a menu.
                if selectedPhotoStyle.isDeveloped {
                    intensityRow(selectedPhotoStyle)
                }
            }
            .onAppear {
                isVisible = true
                adoptReturnedPicture()
                adoptIncomingRecipe()
            }
            .onChange(of: studioReturn.returned?.card) { _, _ in
                adoptReturnedPicture()
            }
            .onChange(of: recipeInbox.delivery?.card) { _, _ in
                adoptIncomingRecipe()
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
                                      photoStudio: PhotoStudioBridge(
                                        isAvailable: PhotoStudioHandoff.isAvailable {
                                            UIApplication.shared.canOpenURL($0)
                                        },
                                        handOff: { _ in handOffToStudio() }),
                                      onSave: { saved in applyEditorResult(saved) })
            }
    }
    

    /// Intensity, inline under the photo.
    ///
    /// Everything else moved into the caption's menu. This stays because a
    /// slider is not a menu item, and because it is the control most likely
    /// to be touched twice in a row.
    private func intensityRow(_ style: PhotoStyle) -> some View {
        HStack(spacing: LumaDesign.Space.snug) {
            Text("Intensity")
                .font(LumaDesign.Face.caption)
                .foregroundStyle(.secondary)
            Slider(value: Binding<Double>(
                get: { Double(resultsModel.get(id: style.id)?.intensity ?? 50) },
                set: { resultsModel.updateIntensity(id: style.id, newIntensity: Float($0)) }),
                   in: 0...100, step: 10) { editing in
                if !editing, let result = resultsModel.get(id: style.id) {
                    rerender(result)
                }
            }
            .accessibilityIdentifier("editCardIntensitySlider")
            Text(verbatim: "\(Int(style.intensity))%")
                .font(LumaDesign.Face.value)
                .foregroundStyle(.secondary)
                .frame(width: 42, alignment: .trailing)
        }
        .padding(.top, LumaDesign.Space.tight)
    }

    private func copyResult(_ style: PhotoStyle) {
        DispatchQueue.global(qos: .userInitiated).async {
            let developed = ImageManager.loadImagesFromDisk(folderName: "developed",
                                                            ids: [style.id.uuidString])
            guard let image = developed.first?.value, let data = image.pngData() else { return }
            DispatchQueue.main.async {
                UIPasteboard.general.setItems([[UTType.png.identifier: data]],
                                              options: [.expirationDate: Date().addingTimeInterval(60)])
            }
        }
    }

    private func saveOne(_ style: PhotoStyle) {
        DispatchQueue.global(qos: .userInitiated).async {
            PhotoLibraryManager.shared.requestPhotoLibraryAuthorization { allowed in
                guard allowed, let result = resultsModel.get(id: style.id) else { return }
                LumaEditSaver.save(result, updateOriginals: updateOriginals) { success, error in
                    if success {
                        if !UITestMode.isActive {
                            AppStoreRatingManager.shared.incrementSignificantActionCount()
                            AppStoreRatingManager.shared.requestReviewIfAppropriate()
                        }
                    } else {
                        // Previously this only wrote to the log, so a failed
                        // save looked exactly like a successful one.
                        DispatchQueue.main.async {
                            saveFailure = error?.localizedDescription
                                ?? String(localized: "Luma couldn't save this edit.")
                        }
                    }
                }
            }
        }
    }

    /// The card's fixed sizes, in one place rather than derived from the
    /// screen width by arithmetic. `geometry.size.width * 1 / 3 - 20` was
    /// three numbers nobody could justify and a layout that changed shape
    /// on every device.
    static let chipWidth: CGFloat = 92

    /// The widest the card's row gets before it stops growing.
    ///
    /// On a Mac the window can be two thousand points across, and a row that
    /// keeps growing with it is not a bigger version of the phone layout —
    /// it is a different one, with a postage stamp on the left and a mural on
    /// the right. Past this width the card centres instead of stretching.
    static let maxRowWidth: CGFloat = 1_100

    /// The chip column, sized to the row it is actually in.
    ///
    /// 92 points is right next to a phone-width result pane — about a third
    /// of it — and absurd next to a desktop one, where it stayed 92 while the
    /// pane grew past 1,500. Scaling keeps the proportion the layout was
    /// designed around at every width; the floor keeps the phone exactly as
    /// it was.
    static func chipWidth(forRow width: CGFloat) -> CGFloat {
        guard width > 0 else { return chipWidth }
        return min(max(width * 0.22, chipWidth), 240)
    }
    /// The tallest the row gets. A portrait on a wide Mac window would
    /// otherwise be well over a thousand points tall; past this the pair
    /// narrows instead, keeping its proportions and its shared edges.
    static let maxRowHeight: CGFloat = 640

    /// The photo's shape, from the original rather than the result, so the
    /// row does not jump when a result arrives. Clamped so that a panorama
    /// or a sliver still makes a usable row; inside the clamp the photo
    /// fills the pane exactly.
    static func photoAspect(_ style: PhotoStyle) -> CGFloat {
        let size = (style.edit ?? style.developed)?.size ?? .zero
        guard size.width > 0, size.height > 0 else { return 4.0 / 3.0 }
        return min(max(size.width / size.height, 0.5), 3.0)
    }

    struct RowMetrics: Equatable {
        var chipWidth: CGFloat
        var paneWidth: CGFloat
        var height: CGFloat
    }

    /// The row's three sizes from the width it is offered and the photo's
    /// shape. The chip column is as tall as the pane, always.
    static func rowMetrics(available: CGFloat, aspect: CGFloat) -> RowMetrics {
        // Before the first measurement lands, lay out at phone width rather
        // than at zero.
        let width = min(available > 0 ? available : 360, maxRowWidth)
        let chip = chipWidth(forRow: width)
        let spacing = LumaDesign.Space.snug
        let room = max(width - chip - spacing, 1)
        let height = min(room / aspect, maxRowHeight)
        return RowMetrics(chipWidth: chip,
                          paneWidth: (height * aspect).rounded(.down),
                          height: height.rounded(.down))
    }
    /// Picks up a picture Ari sent back.
    ///
    /// It replaces the card's *source*, not its result: what came back is
    /// pixels, and Luma's edits are parameters that still apply on top. So
    /// the object is gone and the grade survives — which is the whole point
    /// of going over there and coming back.
    private func adoptReturnedPicture() {
        guard let image = studioReturn.take(for: editCardId) else { return }
        LumaDiagnostics.log("card adopted the returned picture; editor open: \(editorRequest != nil)",
                            category: "studio")
        StudioSource.store(image, for: editCardId)
        resultsModel.updateEdit(id: editCardId, newEdit: image.scaleImage(toWidth: 256))
        if let style = resultsModel.get(id: editCardId) {
            rerender(style)
        }
        // The editor you left is still open underneath. Hand it the new
        // photo; it swaps it in under the sliders you already set.
        if let open = editorRequest {
            editorRequest = EditorRequest(id: open.id, image: image, payload: open.payload)
        }
    }

    /// Takes a recipe that arrived from outside — Ari, a Shortcut — onto
    /// this card and opens the editor with it live on the sliders.
    ///
    /// The card takes the recipe at once, so the board shows the look even
    /// if the editor is then dismissed; the editor opens on top because a
    /// recipe written from a sentence is a starting point, and the sliders
    /// are where it gets finished. The card's own framing stays: a crop
    /// belongs to the photo it was drawn on.
    private func adoptIncomingRecipe() {
        guard let incoming = recipeInbox.take(for: editCardId),
              let style = resultsModel.get(id: editCardId) else { return }
        var recipe = incoming.recipe
        recipe.geometry = style.recipe.geometry
        let payload = LumaEditPayload(recipe: recipe,
                                      styleTitle: incoming.title,
                                      intensity: incoming.intensity)
        LumaDiagnostics.log("card took recipe \(incoming.title): \(recipe.base.changedSliderCount) sliders; editor open: \(editorRequest != nil)",
                            category: "recipe")
        applyEditorResult(payload)
        DispatchQueue.global(qos: .userInitiated).async {
            guard let source = StudioSource.source(for: style,
                                                   targetSize: CGSize(width: 2048, height: 2048))
            else { return }
            DispatchQueue.main.async {
                // A new request, not a mutation of the open one: the editor
                // builds its session once, so a changed recipe has to arrive
                // as a fresh sheet.
                editorRequest = EditorRequest(image: source, payload: payload)
            }
        }
    }

    /// The photo as shot.
    private func sourceChip(_ style: PhotoStyle) -> some View {
        labelledChip(String(localized: "Original")) {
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
            labelledChip(String(localized: "Style")) {
                placeholder("exclamationmark.triangle", spinning: false)
            }
        } else if style.ref == nil {
            labelledChip(String(localized: "Style")) {
                placeholder("magnifyingglass", spinning: true)
            }
        } else {
            labelledChip(String(localized: "Style")) {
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
    /// exists to show, and cropping it misrepresents the edit being judged.
    ///
    /// The pane keeps one shape whatever arrives. It used to take the
    /// result's own proportions, so the row was sized for the 4:3
    /// placeholder and then grew by half again when a portrait finished
    /// developing — the whole list shifted under the reader's thumb. The
    /// photo is fitted inside instead, on the photo ground; Adjust is where
    /// it is seen large.
    @ViewBuilder
    private func resultPane(_ style: PhotoStyle) -> some View {
        Color.clear
            .overlay {
                if style.cantDevelop {
                    placeholder("exclamationmark.triangle", spinning: false)
                } else if style.developed == nil {
                    placeholder("gearshape.fill", spinning: true)
                } else {
                    Image(uiImage: style.developed ?? UIImage())
                        .resizable()
                        .scaledToFit()
                        .opacity(isVisible ? 1 : 0)
                        .animation(.easeInOut(duration: 0.3).delay(0.6), value: isVisible)
                }
            }
            .clipped()
            .lumaPhotoGround()
            .clipShape(RoundedRectangle(cornerRadius: LumaDesign.Radius.medium))
    }


    /// A small tile that says what it is.
    ///
    /// Without the label the two chips are simply two pictures, and which
    /// one is the photo and which is the look being copied is exactly what
    /// a first-time reader cannot work out.
    private func labelledChip(_ title: String,
                              @ViewBuilder content: () -> some View) -> some View {
        // Sized by a clear spacer, not by the picture. `maxWidth: .infinity`
        // cannot clamp a `scaledToFill` image, which proposes its own size —
        // so the chips spilled past the row's leading inset and off the edge
        // of the screen. Color.clear has no size of its own, takes what it is
        // offered, and the image is clipped into it.
        //
        // No explicit height either: the two chips split whatever the row
        // turns out to be, which is what makes their outer edges meet the
        // result's.
        Color.clear
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay { content() }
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
    /// Tall enough to hold a real tap target.
    static let captionHeight = LumaDesign.minimumTarget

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
                    .accessibilityIdentifier("editCardStyleName")
            }

            if selectedPhotoStyle.isDeveloped {
                Text(verbatim: "\(Int(selectedPhotoStyle.intensity))%")
                    .font(LumaDesign.Face.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("editCardIntensityValue")
            }

            Spacer(minLength: LumaDesign.Space.hairline)

            if selectedPhotoStyle.isDeveloped {
                // The way into the editor, said out loud. It was previously
                // reachable only by tapping the card to reveal a tool strip,
                // which is not a thing anyone discovers.
                // Sized as a control, not as a caption. These were drawn at
                // caption size with no padding, which makes a target a few
                // points across on a phone held in one hand.
                Button {
                    openEditor(for: selectedPhotoStyle)
                } label: {
                    Label("Adjust", systemImage: "slider.horizontal.3")
                        .font(LumaDesign.Face.control)
                        .padding(.horizontal, LumaDesign.Space.tight)
                        .frame(height: LumaDesign.minimumTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color.accentColor)
                .accessibilityIdentifier("editCardAdjust")

                Menu {
                    Button {
                        copyResult(selectedPhotoStyle)
                    } label: {
                        Label("Copy Photo", systemImage: "document.on.document")
                    }
                    .accessibilityIdentifier("editCardCopy")
                    Button {
                        saveOne(selectedPhotoStyle)
                    } label: {
                        Label("Save to Photos", systemImage: "square.and.arrow.down")
                    }
                    .accessibilityIdentifier("editCardSave")
                    Button {
                        exportAdjustments(for: selectedPhotoStyle)
                    } label: {
                        Label("Export Adjustments", systemImage: "square.and.arrow.up")
                    }
                    .accessibilityIdentifier("editCardExport")
                    Divider()
                    Button(role: .destructive) {
                        resultsModel.remove(id: selectedPhotoStyle.id)
                    } label: {
                        Label("Remove", systemImage: "trash")
                    }
                    .accessibilityIdentifier("editCardRemove")
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(LumaDesign.Face.control)
                        .frame(width: LumaDesign.minimumTarget,
                               height: LumaDesign.minimumTarget)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(Text("More actions"))
                .accessibilityIdentifier("editCardMore")
            } else {
                Text(statusText(selectedPhotoStyle))
                    .font(LumaDesign.Face.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("editCardStatus")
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
            guard let source = StudioSource.source(for: style,
                                                   targetSize: CGSize(width: 2048, height: 2048))
            else { return }
            let request = EditorRequest(image: source, payload: payload(for: style.id))
            DispatchQueue.main.async {
                editorRequest = request
            }
        }
    }

    /// Sends this card's photo to Ari's Photo Studio.
    ///
    /// The photo as shot, at full size — not the editor's preview. That was
    /// what went before: 1600 pixels with the grade already baked in, which
    /// came back as the new source and was then graded a second time.
    private func handOffToStudio() {
        // Miller Suite gate: the one place a photo leaves for Ari Photo Studio.
        guard LumaGate.shared.require(.photoStudio) else { return }
        guard let style = resultsModel.get(id: editCardId) else { return }
        let card = editCardId
        DispatchQueue.global(qos: .userInitiated).async {
            guard let source = StudioSource.source(for: style),
                  let handoff = try? PhotoStudioHandoff.prepare(source,
                                                                assetIdentifier: style.assetId)
            else { return }
            DispatchQueue.main.async {
                // Remember who sent it, so what comes back lands in this card
                // rather than the library.
                PhotoStudioReturn.shared.willHandOff(handoff: handoff.id, from: card)
                UIApplication.shared.open(handoff.url)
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
        // Not `updateDeveloped(nil)`: a card with no developed image looks
        // unprocessed, and the processing loop (every second) would then
        // re-match it and replace the recipe being rendered — an editor Done
        // or an intensity change came back as a fresh style solve.
        resultsModel.markRerendering(id: style.id)
        DispatchQueue.global(qos: .userInitiated).async {
            autoreleasepool {
                guard let source = StudioSource.source(for: style),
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

    /// What the export sheet says, naming any local edits the formats
    /// cannot carry.
    static func exportMessage(for recipe: LumaRecipe) -> String {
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
        return message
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
        let message = Self.exportMessage(for: recipe)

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
