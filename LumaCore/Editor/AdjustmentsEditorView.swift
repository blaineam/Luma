//
//  AdjustmentsEditorView.swift
//  Luma
//
//  The full editor: the style match arrives as a set of sliders, and from
//  there it is an ordinary photo editor — Light, Color, Detail, Effects,
//  plus curves, an eight-band colour mixer and split toning.
//
//  The layout follows the shape of the screen rather than the device: on a
//  narrow portrait screen the controls sit under the photo, and as soon as
//  there is width to spare (landscape, iPad, a Mac window) they move into a
//  panel beside it so the photo keeps the room it needs.
//

import SwiftUI
import Photos

/// The editor proper: preview and controls. No navigation chrome of its
/// own, because the Photos editing extension supplies its own Cancel and
/// Done — this view is embedded directly there and wrapped in a
/// `NavigationStack` by `AdjustmentsEditorView` inside the app.
struct AdjustmentsEditorContent: View {

    /// The sections along the bottom (or down the side) of the editor.
    enum Section: String, CaseIterable, Identifiable {
        case crop, light, color, detail, effects, curves, mixer, toning, retouch, masks, presets
        var id: String { rawValue }

        var localizedName: String {
            switch self {
            case .light:   return LumaAdjustments.Group.light.localizedName
            case .color:   return LumaAdjustments.Group.color.localizedName
            case .detail:  return LumaAdjustments.Group.detail.localizedName
            case .effects: return LumaAdjustments.Group.effects.localizedName
            case .curves:  return String(localized: "Curves")
            case .mixer:   return String(localized: "Color Mixer")
            case .toning:  return String(localized: "Split Toning")
            case .crop:    return String(localized: "Crop")
            case .retouch: return String(localized: "Retouch")
            case .masks:   return String(localized: "Masks")
            case .presets: return String(localized: "Presets")
            }
        }

        var symbolName: String {
            switch self {
            case .light:   return "sun.max"
            case .color:   return "paintpalette"
            case .detail:  return "sparkle.magnifyingglass"
            case .effects: return "camera.filters"
            case .curves:  return "point.topleft.down.to.point.bottomright.curvepath"
            case .mixer:   return "circle.hexagongrid"
            case .toning:  return "circle.lefthalf.striped.horizontal"
            case .crop:    return "crop.rotate"
            case .retouch: return "bandage"
            case .masks:   return "theatermasks"
            case .presets: return "square.stack"
            }
        }

        var group: LumaAdjustments.Group? {
            switch self {
            case .light:   return .light
            case .color:   return .color
            case .detail:  return .detail
            case .effects: return .effects
            default:       return nil
            }
        }
    }

    @ObservedObject var session: EditSession
    /// The saved styles a new look can be fitted from. Read from the shared
    /// App Group container, so the app and the Photos extension offer the
    /// same library.
    @ObservedObject var styleLibrary: StyleLibraryStore
    /// Miller Suite: the power sections (retouch, masks), the lens sliders and saved presets are gated.
    @ObservedObject private var gate = LumaGate.shared

    private var styles: [StylePickerItem] { styleLibrary.items }

    /// The Detail sliders that are lens tools (the Lens Distortion slider lives in the Crop section).
    private static let lensSliderIDs: Set<String> = ["chromaticAberration", "defringe"]

    /// Width at which the controls earn their own panel beside the photo.
    private static let sidePanelThreshold: CGFloat = 640
    private static let sidePanelWidth: CGFloat = 360

    /// Where a picked style should land.
    private enum StyleTarget { case wholePhoto, selectedMask }

    /// Which section the editor opens on. Only the screenshot rig passes
    /// anything but the default.
    var initialSection: Section = .light
    /// Selects the first retouch spot on appear. Only the screenshot rig sets
    /// this: opening the tool with a spot already selected would point the
    /// sliders at one the person did not choose.
    var selectsFirstSpot = false
    /// False when the host puts the compare control in its own chrome — the
    /// app does, in the navigation bar. The Photos extension has no
    /// navigation bar to put it in, so it keeps the inline control.
    var showsInlineCompareControl = true
    /// Supplied by the app; nil in the Photos extension.
    var photoStudio: PhotoStudioBridge?

    @State private var section: Section = .light
    /// Which style-match is being chosen for, as one value to present on.
    @State private var styleRequest: StyleRequest?

    private struct StyleRequest: Identifiable {
        let id = UUID()
        let target: StyleTarget
    }

    /// True while a gradient mask is selected in the Masks section — the
    /// only time the photo is a drawing surface rather than a viewer.
    private var isPlacingMask: Bool {
        gate.isPro && section == .masks && (session.selectedLayer?.mask.kind.isGeometric ?? false)
    }

    /// One undo step per gesture, not one per emitted value.
    private var interaction: EditInteraction {
        EditInteraction(began: { session.beginInteraction() },
                        ended: { session.endInteraction() })
    }

    var body: some View {
        GeometryReader { geometry in
            let usesSidePanel = geometry.size.width >= Self.sidePanelThreshold
                && geometry.size.width > geometry.size.height

            if usesSidePanel {
                HStack(spacing: 0) {
                    previewArea
                        .frame(maxWidth: .infinity)
                    Divider()
                    controlPanel
                        .frame(width: min(Self.sidePanelWidth, geometry.size.width * 0.45))
                }
            } else {
                VStack(spacing: 0) {
                    previewArea
                    controlPanel
                        .frame(height: min(430, geometry.size.height * 0.52))
                }
            }
        }
        // Presented on the target, not on a Bool beside it.
        //
        // Both callers set `styleTarget` on the line before raising the
        // flag, and this closure is built when the flag changes — so
        // "Match Style Here" on a mask could be built with the previous
        // target and quietly grade the whole photo instead of the mask.
        // The same race that made the first cull of a session report
        // nothing to cull.
        .sheet(item: $styleRequest) { request in
            StyleGridPicker(items: styles) { item in
                switch request.target {
                case .wholePhoto:
                    session.matchStyle(item.image, identifier: item.id, title: item.title)
                case .selectedMask:
                    session.matchStyleInSelectedLayer(item.image, title: item.title)
                }
            }
        }
        .alert("Couldn't Match That Area",
               isPresented: Binding(get: { session.matchFailure != nil },
                                    set: { if !$0 { session.matchFailure = nil } })) {
            Button("OK", role: .cancel) { session.matchFailure = nil }
        } message: {
            Text(session.matchFailure ?? "")
        }
        .task { styleLibrary.load() }
        .onChange(of: section) { _, newValue in
            // The preview is rendered uncropped while the crop tool is open.
            session.isCropping = newValue == .crop
            if newValue != .retouch { session.selectedSpotID = nil }
        }
        .onDisappear { session.isCropping = false }
        .onAppear {
            if selectsFirstSpot { session.selectedSpotID = session.recipe.retouch.first?.id }
            guard section != initialSection else { return }
            section = initialSection
            session.isCropping = initialSection == .crop
        }
    }

    // MARK: - Preview

    @ViewBuilder
    private var previewArea: some View {
        ZStack(alignment: .top) {
            // Neutral dark, and fixed rather than following the appearance:
            // a bright surround makes a photo read darker and flatter than
            // it is, so you over-brighten to compensate and the edit is
            // wrong everywhere else. The reason does not change with the
            // system appearance, so neither does the colour.
            LumaDesign.photoGround

            if session.canRender {
                if section == .crop {
                    CropOverlayPreview(image: session.preview,
                                       geometry: Binding(get: { session.recipe.geometry },
                                                         set: { session.recipe.geometry = $0 }),
                                       interaction: interaction)
                        .padding(6)
                } else if section == .retouch && gate.isPro {
                    // Same reasoning as the mask handles: tapping to place a
                    // spot and pinching to zoom cannot share one surface
                    // without guessing which was meant.
                    RetouchPreview(image: session.preview,
                                   session: session,
                                   interaction: interaction)
                        .padding(6)
                } else if isPlacingMask {
                    // Direct manipulation wins over pinch-and-pan here:
                    // sharing the surface would mean guessing which gesture
                    // was meant on every touch.
                    MaskHandlePreview(image: session.preview,
                                      mask: Binding(get: { session.selectedMask },
                                                    set: { session.selectedMask = $0 }),
                                      interaction: interaction)
                        .padding(6)
                } else {
                    ZoomablePreview(edited: session.preview,
                                    original: session.comparison,
                                    isComparing: $session.isComparing)
                        .padding(6)
                }
            } else {
                ContentUnavailableView(
                    String(localized: "Can't Open This Photo"),
                    systemImage: "exclamationmark.triangle",
                    description: Text("Luma couldn't read this photo's image data, so there's nothing to adjust.")
                )
            }

            // Only the render spinner floats over the photo now; it is
            // transient, and the compare control that used to sit here was
            // permanently clipping the top of the picture.
            if session.isRendering {
                HStack {
                    Spacer()
                    ProgressView().controlSize(.small)
                }
                .padding(.horizontal, 14)
                .padding(.top, 10)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// A toggle, not a press-and-hold: holding meant you could never look at
    /// the original with both hands free, and a gesture that loses its
    /// `onEnded` leaves you stuck on the original with no way back.
    ///
    /// `CompareButton` is shared by both hosts so the two placements cannot
    /// drift apart in behaviour, labelling or accessibility.
    struct CompareButton: View {
        @ObservedObject var session: EditSession
        /// Icon-only in a navigation bar, which has no room for a word.
        var showsLabel = true

        var body: some View {
            Button {
                session.isComparing.toggle()
            } label: {
                let title = session.isComparing
                    ? String(localized: "Original")
                    : String(localized: "Edited")
                let symbol = session.isComparing ? "photo" : "wand.and.stars"
                if showsLabel {
                    Label(title, systemImage: symbol)
                        .font(.footnote.weight(.medium))
                } else {
                    Image(systemName: symbol)
                }
            }
            .disabled(!session.canRender || !session.hasVisibleEdit)
            .accessibilityIdentifier("editorCompare")
            #if targetEnvironment(macCatalyst)
            // The Mac toolbar drops a button's accessibility value and
            // traits, so the label has to say which one is showing.
            .accessibilityLabel(session.isComparing
                                ? Text("Showing the original")
                                : Text("Compare with the original"))
            #else
            .accessibilityLabel(Text("Compare with the original"))
            #endif
            .accessibilityValue(session.isComparing
                                ? Text("Showing the original")
                                : Text("Showing the edit"))
        }
    }

    // MARK: - Controls

    private var controlPanel: some View {
        VStack(spacing: 0) {
            Divider()
            summaryBar
            if let layer = session.selectedLayer, section != .masks {
                editingTargetBanner(layer)
            }
            Divider()
            ScrollView {
                VStack(spacing: 10) {
                    switch section {
                    case .curves:
                        ToneCurvesEditor(curves: $session.adjustments.curves, interaction: interaction)
                    case .mixer:
                        ColorMixerEditor(mixer: $session.adjustments.colorMixer, interaction: interaction)
                    case .toning:
                        SplitToningEditor(toning: $session.adjustments.splitToning, interaction: interaction)
                    case .crop:
                        CropSection(session: session, interaction: interaction)
                    case .retouch:
                        RetouchSection(session: session, interaction: interaction,
                                       photoStudio: photoStudio)
                            .requiresLumaPro(.retouch)
                    case .presets:
                        PresetsSection(session: session)
                    case .masks:
                        MasksSection(session: session,
                                     interaction: interaction,
                                     onMatchStyleHere: styles.isEmpty ? nil : {
                                         styleRequest = StyleRequest(target: .selectedMask)
                                     })
                            .requiresLumaPro(.masks)
                    default:
                        if section == .color {
                            Toggle(isOn: Binding(get: { session.adjustments.blackAndWhite },
                                                 set: { value in
                                                     interaction.discrete { session.adjustments.blackAndWhite = value }
                                                 })) {
                                Label("Black & White", systemImage: "circle.lefthalf.filled")
                                    .font(.subheadline)
                            }
                            .accessibilityIdentifier("editorBlackAndWhite")
                            if session.adjustments.blackAndWhite {
                                Text("Use the Color Mixer's luminance sliders to set how each colour turns out — the way a coloured filter changes a black-and-white print.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Divider()
                        }
                        if let group = section.group {
                            ForEach(LumaAdjustments.sliders(in: group)) { slider in
                                if !gate.isPro && Self.lensSliderIDs.contains(slider.id) {
                                    // Lens tools are a Miller Suite feature; the row stays visible, locked.
                                    LumaLockedRow(feature: .lensTools, title: slider.localizedName)
                                } else {
                                    AdjustmentSliderRow(slider: slider,
                                                        value: binding(for: slider),
                                                        interaction: interaction)
                                        .disabled(session.adjustments.blackAndWhite
                                                  && (slider.id == "saturation" || slider.id == "vibrance"))
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
            }
            Divider()
            sectionBar
        }
        .background(Color(UIColor.systemBackground))
    }

    /// Undo/redo, the style affordances, and intensity. Intensity scales the
    /// whole recipe rather than fading a rendered image over the original,
    /// so every slider stays meaningful at any setting.
    private var summaryBar: some View {
        VStack(spacing: 6) {
            HStack(spacing: 10) {
                Button {
                    session.undo()
                } label: {
                    Image(systemName: "arrow.uturn.backward")
                }
                .disabled(!session.canUndo)
                .accessibilityLabel(Text("Undo"))
                .accessibilityIdentifier("editorUndo")

                Button {
                    session.redo()
                } label: {
                    Image(systemName: "arrow.uturn.forward")
                }
                .disabled(!session.canRedo)
                .accessibilityLabel(Text("Redo"))
                .accessibilityIdentifier("editorRedo")

                if showsInlineCompareControl {
                    CompareButton(session: session, showsLabel: false)
                }

                if !styles.isEmpty {
                    // Icon-only. As a labelled pill it truncated to "Match a
                    // St…", which is worse than no words at all.
                    Button {
                        styleRequest = StyleRequest(target: .wholePhoto)
                    } label: {
                        Image(systemName: "photo.artframe")
                    }
                    .disabled(session.isSolving)
                    .accessibilityLabel(session.styleTitle == nil
                                        ? Text("Match a style")
                                        : Text("Change style"))
                    .accessibilityIdentifier("editorMatchStyle")
                }

                Spacer(minLength: LumaDesign.Space.hairline)

                Text(changeSummary)
                    .font(LumaDesign.Face.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .accessibilityIdentifier("editorChangeSummary")

                // Not `role: .destructive`. Nothing here is destroyed —
                // every adjustment is a parameter and the photo underneath
                // was never touched — and painting the one control that
                // undoes an experiment bright red discourages experimenting,
                // which is the opposite of what an editor wants.
                Button {
                    session.resetAll()
                } label: {
                    Image(systemName: "arrow.counterclockwise")
                }
                .disabled(session.adjustments.isIdentity && session.recipe.isIdentity)
                .accessibilityLabel(Text("Reset all adjustments"))
                .accessibilityIdentifier("editorResetAll")
            }

            if session.styleTitle != nil {
                HStack(spacing: LumaDesign.Space.snug) {
                    Text("Intensity").font(LumaDesign.Face.caption)
                    Slider(value: Binding(get: { Double(session.intensity) },
                                          set: { session.intensity = Float($0) }), in: 0...100,
                           onEditingChanged: { editing in
                               editing ? session.beginInteraction() : session.endInteraction()
                           })
                    .accessibilityIdentifier("editorIntensity")
                    Text(verbatim: "\(Int(session.intensity))%")
                        .font(LumaDesign.Face.value)
                        .frame(width: 40, alignment: .trailing)
                        .accessibilityIdentifier("editorIntensityValue")
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 8)
    }

    /// When the sliders are pointed at a mask rather than the whole photo,
    /// say so — otherwise a slider that only moves part of the picture looks
    /// broken.
    private func editingTargetBanner(_ layer: MaskedLayer) -> some View {
        HStack(spacing: 8) {
            Image(systemName: layer.mask.kind.symbolName)
            Text("Editing \(layer.displayName)")
                .font(.footnote.weight(.medium))
            Spacer()
            Button("Whole Photo") { session.selectedLayerID = nil }
                .font(.footnote)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 6)
        .background(Color.accentColor.opacity(0.12))
    }

    /// The section strip.
    ///
    /// It scrolls to whatever is selected. With eleven sections the strip is
    /// wider than any phone, so a section chosen by anything other than a tap
    /// on a visible tab — restoring a section, or the screenshot rig — would
    /// otherwise leave the bar parked somewhere unrelated to the panel below
    /// it.
    private var sectionBar: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                sectionButtons
            }
            .onAppear { proxy.scrollTo(section, anchor: .center) }
            .onChange(of: section) { _, newValue in
                withAnimation(.easeOut(duration: 0.2)) {
                    proxy.scrollTo(newValue, anchor: .center)
                }
            }
        }
    }

    private var sectionButtons: some View {
        HStack(spacing: 6) {
                ForEach(Section.allCases) { candidate in
                    Button {
                        section = candidate
                    } label: {
                        VStack(spacing: 3) {
                            Image(systemName: candidate.symbolName).imageScale(.medium)
                            Text(candidate.localizedName).font(.caption2)
                        }
                        .frame(minWidth: 62)
                        .padding(.vertical, 8)
                        .padding(.horizontal, 6)
                        .background(section == candidate ? Color.accentColor.opacity(0.18) : Color.clear,
                                    in: RoundedRectangle(cornerRadius: 10))
                        .foregroundStyle(section == candidate ? Color.accentColor : Color.secondary)
                        .overlay(alignment: .topTrailing) {
                            if !gate.isPro && (candidate == .retouch || candidate == .masks) {
                                Image(systemName: "lock.fill")
                                    .font(.system(size: 9, weight: .bold))
                                    .padding(.top, 4).padding(.trailing, 2)
                                    .accessibilityHidden(true)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("editorSection-\(candidate.rawValue)")
                    .accessibilityAddTraits(section == candidate ? .isSelected : [])
                    .id(candidate)
                }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }

    private var changeSummary: String {
        let count = session.adjustments.changedSliderCount
        let hasDeveloperEdits = !session.adjustments.curves.isIdentity
            || !session.adjustments.colorMixer.isIdentity
            || !session.adjustments.splitToning.isIdentity
        if count == 0 && !hasDeveloperEdits {
            let maskCount = session.recipe.layers.count
            if maskCount > 0 && session.selectedLayerID == nil {
                return String(localized: "\(maskCount) masks")
            }
            return String(localized: "No adjustments")
        }
        if hasDeveloperEdits && count == 0 { return String(localized: "Curves and color") }
        let sliderText = String(localized: "\(count) adjustments")
        return hasDeveloperEdits ? sliderText + " +" : sliderText
    }

    private func binding(for slider: LumaAdjustments.Slider) -> Binding<Float> {
        Binding(get: { session.adjustments[keyPath: slider.keyPath] },
                set: { session.adjustments[keyPath: slider.keyPath] = $0 })
    }
}

/// The in-app presentation: the same editor, wrapped in navigation chrome
/// with Cancel / Done.
struct AdjustmentsEditorView: View {
    @StateObject private var session: EditSession
    @StateObject private var styleLibrary = StyleLibraryStore()
    @Environment(\.dismiss) private var dismiss

    let onSave: (LumaEditPayload) -> Void

    private let initialSection: AdjustmentsEditorContent.Section
    private let selectsFirstSpot: Bool
    private let photoStudio: PhotoStudioBridge?
    /// The photo this editor was last handed. The session is created once,
    /// so a different photo arriving later — one Ari sent back — is noticed
    /// here and swapped in rather than ignored.
    private let image: UIImage

    init(image: UIImage,
         payload: LumaEditPayload? = nil,
         initialSection: AdjustmentsEditorContent.Section = .light,
         selectsFirstSpot: Bool = false,
         photoStudio: PhotoStudioBridge? = nil,
         onSave: @escaping (LumaEditPayload) -> Void) {
        self.initialSection = initialSection
        self.selectsFirstSpot = selectsFirstSpot
        self.photoStudio = photoStudio
        self.image = image
        _session = StateObject(wrappedValue: EditSession(image: image,
                                                         recipe: payload?.recipe ?? .identity,
                                                         intensity: payload?.intensity ?? 100,
                                                         styleIdentifier: payload?.styleIdentifier,
                                                         styleTitle: payload?.styleTitle))
        self.onSave = onSave
    }

    var body: some View {
        NavigationStack {
            AdjustmentsEditorContent(session: session,
                                     styleLibrary: styleLibrary,
                                     initialSection: initialSection,
                                     selectsFirstSpot: selectsFirstSpot,
                                     showsInlineCompareControl: false,
                                     photoStudio: photoStudio)
                .navigationTitle(session.styleTitle ?? String(localized: "Adjust"))
                .navigationBarTitleDisplayMode(.inline)
                .onChange(of: ObjectIdentifier(image)) { _, _ in
                    session.replaceSource(image)
                }
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { dismiss() }
                            .accessibilityIdentifier("editorCancel")
                    }
                    ToolbarItem(placement: .principal) {
                        if session.isSolving {
                            HStack(spacing: 6) {
                                ProgressView().controlSize(.small)
                                Text("Matching style")
                            }
                            .font(.footnote)
                        }
                    }
                    compareToolbarItem
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") {
                            onSave(session.payload)
                            dismiss()
                        }
                        .fontWeight(.semibold)
                        .disabled(session.isSolving)
                        .accessibilityIdentifier("editorDone")
                    }
                }
        }
    }

    /// The compare toggle, on the trailing side before Done.
    ///
    /// From iOS 26 the toolbar fuses adjacent items into a single capsule, so
    /// the icon renders *inside* its neighbour as though it were that
    /// button's glyph; a spacer is what separates them. Earlier versions lay
    /// items out separately and have no spacer to ask for, hence the two
    /// spellings rather than one with a conditional inside it — availability
    /// branches inside a toolbar builder are not reliably honoured.
    @ToolbarContentBuilder
    private var compareToolbarItem: some ToolbarContent {
        if #available(iOS 26.0, *) {
            ToolbarItem(placement: .topBarTrailing) {
                AdjustmentsEditorContent.CompareButton(session: session, showsLabel: false)
            }
            ToolbarSpacer(.fixed, placement: .topBarTrailing)
        } else {
            ToolbarItem(placement: .topBarTrailing) {
                AdjustmentsEditorContent.CompareButton(session: session, showsLabel: false)
            }
        }
    }
}
