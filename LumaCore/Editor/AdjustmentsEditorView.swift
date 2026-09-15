//
//  AdjustmentsEditorView.swift
//  Luma
//
//  The full editor: the style match arrives as a set of sliders, and from
//  there it is an ordinary photo editor — Light, Color, Detail, Effects,
//  plus curves, an eight-band colour mixer and split toning.
//

import SwiftUI
import Photos

/// The editor proper: preview on top, controls below. No navigation chrome
/// of its own, because the Photos editing extension supplies its own Cancel
/// and Done — this view is embedded directly there and wrapped in a
/// `NavigationStack` by `AdjustmentsEditorView` inside the app.
struct AdjustmentsEditorContent: View {

    /// The sections along the bottom of the editor.
    enum Section: String, CaseIterable, Identifiable {
        case light, color, detail, effects, curves, mixer, toning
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

    @State private var section: Section = .light
    @State private var isComparing = false
    @State private var isStylePickerPresented = false

    var body: some View {
        VStack(spacing: 0) {
            previewArea
            controlArea
        }
        .sheet(isPresented: $isStylePickerPresented) {
            StyleGridPicker(items: styles) { item in
                session.matchStyle(item.image, identifier: item.id, title: item.title)
            }
        }
        .task { styleLibrary.load() }
    }

    // MARK: - Preview

    private var previewArea: some View {
        ZStack {
            Color(UIColor.systemBackground)
            Image(uiImage: isComparing ? session.original : session.preview)
                .resizable()
                .scaledToFit()
                .padding(8)
                // Press and hold anywhere on the photo to see the original —
                // the comparison every editor has and nobody labels.
                .gesture(
                    LongPressGesture(minimumDuration: 0.12)
                        .sequenced(before: DragGesture(minimumDistance: 0))
                        .onChanged { _ in isComparing = true }
                        .onEnded { _ in isComparing = false }
                )
            if isComparing {
                VStack {
                    Spacer()
                    Text("Original")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(.ultraThinMaterial, in: Capsule())
                        .padding(.bottom, 14)
                }
            }
            if session.isRendering {
                VStack {
                    HStack {
                        Spacer()
                        ProgressView().controlSize(.small).padding(10)
                    }
                    Spacer()
                }
            }
        }
        .frame(maxHeight: .infinity)
    }

    // MARK: - Controls

    private var controlArea: some View {
        VStack(spacing: 0) {
            Divider()
            summaryBar
            Divider()
            ScrollView {
                VStack(spacing: 10) {
                    switch section {
                    case .curves:
                        ToneCurvesEditor(curves: $session.adjustments.curves)
                    case .mixer:
                        ColorMixerEditor(mixer: $session.adjustments.colorMixer)
                    case .toning:
                        SplitToningEditor(toning: $session.adjustments.splitToning)
                    default:
                        if let group = section.group {
                            ForEach(LumaAdjustments.sliders(in: group)) { slider in
                                AdjustmentSliderRow(slider: slider,
                                                    value: binding(for: slider))
                            }
                        }
                    }
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
            }
            .frame(height: 280)
            Divider()
            sectionBar
        }
        .background(Color(UIColor.systemBackground))
    }

    /// Intensity plus the style affordances. Intensity scales the whole
    /// recipe rather than fading a rendered image over the original, so
    /// every slider stays meaningful at any setting.
    private var summaryBar: some View {
        VStack(spacing: 6) {
            HStack {
                if !styles.isEmpty {
                    Button {
                        isStylePickerPresented = true
                    } label: {
                        Label(session.styleTitle == nil ? String(localized: "Match a Style") : String(localized: "Change Style"),
                              systemImage: "photo.artframe")
                            .font(.footnote)
                    }
                    .buttonStyle(.bordered)
                    .disabled(session.isSolving)
                }
                Spacer()
                Text(changeSummary)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Button(role: .destructive) {
                    session.resetAll()
                } label: {
                    Image(systemName: "arrow.uturn.backward.circle")
                }
                .disabled(session.adjustments.isIdentity)
                .accessibilityLabel(Text("Reset all adjustments"))
            }

            if session.styleTitle != nil {
                HStack(spacing: 10) {
                    Text("Intensity").font(.footnote)
                    Slider(value: Binding(get: { Double(session.intensity) },
                                          set: { session.intensity = Float($0) }), in: 0...100)
                    Text(verbatim: "\(Int(session.intensity))%")
                        .font(.footnote.monospacedDigit())
                        .frame(width: 40, alignment: .trailing)
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 8)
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
        if count == 0 && !hasDeveloperEdits { return String(localized: "No adjustments") }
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

    init?(image: UIImage,
          payload: LumaEditPayload? = nil,
          onSave: @escaping (LumaEditPayload) -> Void) {
        guard let session = EditSession(image: image,
                                        adjustments: payload?.adjustments ?? .identity,
                                        intensity: payload?.intensity ?? 100,
                                        styleIdentifier: payload?.styleIdentifier,
                                        styleTitle: payload?.styleTitle) else { return nil }
        _session = StateObject(wrappedValue: session)
        self.onSave = onSave
    }

    var body: some View {
        NavigationStack {
            AdjustmentsEditorContent(session: session, styleLibrary: styleLibrary)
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
