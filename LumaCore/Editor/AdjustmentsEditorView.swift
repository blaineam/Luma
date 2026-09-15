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

    private var styles: [StylePickerItem] { styleLibrary.items }

    /// Width at which the controls earn their own panel beside the photo.
    private static let sidePanelThreshold: CGFloat = 640
    private static let sidePanelWidth: CGFloat = 360

    /// Where a picked style should land.
    private enum StyleTarget { case wholePhoto, selectedMask }

    /// Which section the editor opens on. Only the screenshot rig passes
    /// anything but the default.
    var initialSection: Section = .light

    @State private var section: Section = .light
    @State private var isComparing = false
    @State private var isStylePickerPresented = false
    @State private var styleTarget: StyleTarget = .wholePhoto

    /// True while a gradient mask is selected in the Masks section — the
    /// only time the photo is a drawing surface rather than a viewer.
    private var isPlacingMask: Bool {
        section == .masks && (session.selectedLayer?.mask.kind.isGeometric ?? false)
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
        .sheet(isPresented: $isStylePickerPresented) {
            StyleGridPicker(items: styles) { item in
                switch styleTarget {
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
            guard section != initialSection else { return }
            section = initialSection
            session.isCropping = initialSection == .crop
        }
    }

    // MARK: - Preview

    @ViewBuilder
    private var previewArea: some View {
        ZStack(alignment: .top) {
            Color(UIColor.systemBackground)

            if session.canRender {
                if section == .crop {
                    CropOverlayPreview(image: session.preview,
                                       geometry: Binding(get: { session.recipe.geometry },
                                                         set: { session.recipe.geometry = $0 }),
                                       interaction: interaction)
                        .padding(6)
                } else if section == .retouch {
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
                                    isComparing: $isComparing)
                        .padding(6)
                }
            } else {
                ContentUnavailableView(
                    String(localized: "Can't Open This Photo"),
                    systemImage: "exclamationmark.triangle",
                    description: Text("Luma couldn't read this photo's image data, so there's nothing to adjust.")
                )
            }

            HStack(spacing: 8) {
                compareButton
                Spacer()
                if session.isRendering {
                    ProgressView().controlSize(.small)
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 10)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// A toggle, not a press-and-hold: holding meant you could never look at
    /// the original with both hands free, and a gesture that loses its
    /// `onEnded` leaves you stuck on the original with no way back.
    private var compareButton: some View {
        Button {
            isComparing.toggle()
        } label: {
            Label(isComparing ? String(localized: "Original") : String(localized: "Edited"),
                  systemImage: isComparing ? "photo" : "wand.and.stars")
                .font(.footnote.weight(.medium))
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(.ultraThinMaterial, in: Capsule())
        }
        .buttonStyle(.plain)
        .disabled(!session.canRender || !session.hasVisibleEdit)
        .opacity(session.hasVisibleEdit ? 1 : 0.45)
        .accessibilityLabel(Text("Compare with the original"))
        .accessibilityValue(isComparing ? Text("Showing the original") : Text("Showing the edit"))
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
                        RetouchSection(session: session, interaction: interaction)
                    case .presets:
                        PresetsSection(session: session)
                    case .masks:
                        MasksSection(session: session,
                                     interaction: interaction,
                                     onMatchStyleHere: styles.isEmpty ? nil : {
                                         styleTarget = .selectedMask
                                         isStylePickerPresented = true
                                     })
                    default:
                        if section == .color {
                            Toggle(isOn: Binding(get: { session.adjustments.blackAndWhite },
                                                 set: { value in
                                                     interaction.discrete { session.adjustments.blackAndWhite = value }
                                                 })) {
                                Label("Black & White", systemImage: "circle.lefthalf.filled")
                                    .font(.subheadline)
                            }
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
                                AdjustmentSliderRow(slider: slider,
                                                    value: binding(for: slider),
                                                    interaction: interaction)
                                    .disabled(session.adjustments.blackAndWhite
                                              && (slider.id == "saturation" || slider.id == "vibrance"))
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

                Button {
                    session.redo()
                } label: {
                    Image(systemName: "arrow.uturn.forward")
                }
                .disabled(!session.canRedo)
                .accessibilityLabel(Text("Redo"))

                if !styles.isEmpty {
                    Button {
                        styleTarget = .wholePhoto
                        isStylePickerPresented = true
                    } label: {
                        Label(session.styleTitle == nil ? String(localized: "Match a Style") : String(localized: "Change Style"),
                              systemImage: "photo.artframe")
                            .font(.footnote)
                            .lineLimit(1)
                    }
                    .buttonStyle(.bordered)
                    .disabled(session.isSolving)
                }

                Spacer(minLength: 4)

                Text(changeSummary)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                Button(role: .destructive) {
                    session.resetAll()
                } label: {
                    Image(systemName: "arrow.counterclockwise")
                }
                .disabled(session.adjustments.isIdentity && session.recipe.isIdentity)
                .accessibilityLabel(Text("Reset all adjustments"))
            }

            if session.styleTitle != nil {
                HStack(spacing: 10) {
                    Text("Intensity").font(.footnote)
                    Slider(value: Binding(get: { Double(session.intensity) },
                                          set: { session.intensity = Float($0) }), in: 0...100,
                           onEditingChanged: { editing in
                               editing ? session.beginInteraction() : session.endInteraction()
                           })
                    Text(verbatim: "\(Int(session.intensity))%")
                        .font(.footnote.monospacedDigit())
                        .frame(width: 40, alignment: .trailing)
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

    private var sectionBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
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
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
        }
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

    init(image: UIImage,
         payload: LumaEditPayload? = nil,
         initialSection: AdjustmentsEditorContent.Section = .light,
         onSave: @escaping (LumaEditPayload) -> Void) {
        self.initialSection = initialSection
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
                                     initialSection: initialSection)
                .navigationTitle(session.styleTitle ?? String(localized: "Adjust"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { dismiss() }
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
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") {
                            onSave(session.payload)
                            dismiss()
                        }
                        .fontWeight(.semibold)
                        .disabled(session.isSolving)
                    }
                }
        }
    }
}
