//
//  MaskControls.swift
//  Luma
//
//  The masking UI: the layer list, the per-kind mask parameters, and the
//  on-image handles for positioning a gradient.
//

import SwiftUI

// MARK: - Layer list

struct MasksSection: View {
    @ObservedObject var session: EditSession
    var interaction: EditInteraction = .none
    /// Asks the editor to present the style picker aimed at this mask.
    var onMatchStyleHere: (() -> Void)?

    @State private var renamingID: UUID?
    @State private var renameText = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Masks").font(.headline)
                Spacer()
                addMenu
            }

            if session.recipe.layers.count > 1 {
                Group {
                    #if targetEnvironment(macCatalyst)
                    Text("Masks apply from the top down — each one works on what the ones above it produced. Right-click a mask to reorder, duplicate or rename it.")
                    #else
                    Text("Masks apply from the top down — each one works on what the ones above it produced. Touch and hold a mask to reorder, duplicate or rename it.")
                    #endif
                }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if session.recipe.layers.isEmpty {
                Text("A mask limits an adjustment to part of the photo — a gradient across the sky, only the shadows, only the blues, or just the subject.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                VStack(spacing: 6) {
                    globalRow
                    ForEach(session.recipe.layers) { layer in
                        layerRow(layer)
                    }
                }
            }

            if session.selectedLayer != nil {
                Divider()
                selectedLayerControls
            }
        }
        .alert("Rename Mask", isPresented: Binding(get: { renamingID != nil },
                                                   set: { if !$0 { renamingID = nil } })) {
            TextField("Name", text: $renameText)
            Button("Cancel", role: .cancel) { renamingID = nil }
            Button("Rename") {
                if let renamingID { session.renameLayer(renamingID, to: renameText) }
                renamingID = nil
            }
        }
    }

    private var addMenu: some View {
        Menu {
            // Geometry first, then the content-aware ones — the second group
            // can fail (no subject, no people) and shouldn't lead.
            Section {
                ForEach([MaskKind.linearGradient, .radialGradient], id: \.self) { kind in
                    Button { session.addLayer(kind: kind) } label: {
                        Label(kind.localizedName, systemImage: kind.symbolName)
                    }
                }
            }
            Section {
                ForEach([MaskKind.luminanceRange, .colorRange], id: \.self) { kind in
                    Button { session.addLayer(kind: kind) } label: {
                        Label(kind.localizedName, systemImage: kind.symbolName)
                    }
                }
            }
            Section {
                ForEach([MaskKind.subject, .background, .people], id: \.self) { kind in
                    Button { session.addLayer(kind: kind) } label: {
                        Label(kind.localizedName, systemImage: kind.symbolName)
                    }
                }
            }
        } label: {
            Label("Add Mask", systemImage: "plus.circle")
                .font(.footnote)
        }
        .accessibilityIdentifier("maskAdd")
    }

    /// Selecting this points the sliders back at the whole photo.
    private var globalRow: some View {
        Button {
            session.selectedLayerID = nil
        } label: {
            HStack {
                Image(systemName: "photo").frame(width: 22)
                Text("Whole Photo").font(.subheadline)
                Spacer()
                if session.recipe.base.changedSliderCount > 0 {
                    Text(verbatim: "\(session.recipe.base.changedSliderCount)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 7)
            .padding(.horizontal, 10)
            .background(session.selectedLayerID == nil ? Color.accentColor.opacity(0.16) : Color(UIColor.secondarySystemBackground),
                        in: RoundedRectangle(cornerRadius: 9))
        }
        .buttonStyle(.plain)
    }

    private func layerRow(_ layer: MaskedLayer) -> some View {
        let isSelected = session.selectedLayerID == layer.id
        return Button {
            session.selectedLayerID = layer.id
        } label: {
            HStack(spacing: 8) {
                Image(systemName: layer.mask.kind.symbolName).frame(width: 22)
                VStack(alignment: .leading, spacing: 1) {
                    Text(layer.displayName).font(.subheadline)
                    if layer.mask.isInverted {
                        Text("Inverted").font(.caption2).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if layer.adjustments.changedSliderCount > 0 {
                    Text(verbatim: "\(layer.adjustments.changedSliderCount)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Toggle("", isOn: Binding(get: { layer.isEnabled },
                                         set: { session.setLayerEnabled(layer.id, $0) }))
                    .labelsHidden()
                    .scaleEffect(0.8)
                    .accessibilityIdentifier("maskEnabled")
            }
            .padding(.vertical, 5)
            .padding(.horizontal, 10)
            .background(isSelected ? Color.accentColor.opacity(0.16) : Color(UIColor.secondarySystemBackground),
                        in: RoundedRectangle(cornerRadius: 9))
            .opacity(layer.isEnabled ? 1 : 0.5)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("maskRow")
        .contextMenu {
            Button {
                renameText = layer.name ?? ""
                renamingID = layer.id
            } label: {
                Label("Rename", systemImage: "pencil")
            }
            Button {
                session.duplicateLayer(layer.id)
            } label: {
                Label("Duplicate", systemImage: "plus.square.on.square")
            }
            // Order is not cosmetic: layers composite in sequence, so a
            // darkening pass under a warming pass is a different edit.
            Button {
                session.moveLayer(layer.id, by: -1)
            } label: {
                Label("Move Up", systemImage: "arrow.up")
            }
            .disabled(!session.canMoveLayer(layer.id, by: -1))
            Button {
                session.moveLayer(layer.id, by: 1)
            } label: {
                Label("Move Down", systemImage: "arrow.down")
            }
            .disabled(!session.canMoveLayer(layer.id, by: 1))
            Button(role: .destructive) {
                session.removeLayer(layer.id)
            } label: {
                Label("Delete", systemImage: "trash")
            }
        }
    }

    @ViewBuilder
    private var selectedLayerControls: some View {
        VStack(alignment: .leading, spacing: 12) {
            Toggle(isOn: Binding(get: { session.isShowingMask },
                                 set: { session.isShowingMask = $0 })) {
                Label("Show Mask", systemImage: "eye")
                    .font(.subheadline)
            }
            .accessibilityIdentifier("maskShow")

            Toggle(isOn: Binding(get: { session.selectedMask.isInverted },
                                 set: { value in interaction.discrete { session.selectedMask.isInverted = value } })) {
                Label("Invert", systemImage: "circle.righthalf.filled")
                    .font(.subheadline)
            }
            .accessibilityIdentifier("maskInvert")

            MaskParameterControls(mask: Binding(get: { session.selectedMask },
                                                set: { session.selectedMask = $0 }),
                                  interaction: interaction)

            if let onMatchStyleHere {
                Button(action: onMatchStyleHere) {
                    Label("Match a Style Here", systemImage: "photo.artframe")
                        .font(.footnote)
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("maskMatchStyle")
                .disabled(session.isSolving)
                Text("Fits a style to this area alone. For a mask that finds something — the subject, the shadows, a colour — the same area of the style photo is what it matches against.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            labelledSlider(String(localized: "Mask Opacity"),
                           value: Binding(get: { session.selectedLayerOpacity },
                                          set: { session.selectedLayerOpacity = $0 }),
                           range: 0...1,
                           interaction: interaction)

            if let layer = session.selectedLayer {
                Button(role: .destructive) {
                    session.removeLayer(layer.id)
                } label: {
                    Label("Delete Mask", systemImage: "trash")
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("maskDelete")
            }
        }
    }
}

// MARK: - Per-kind parameters

struct MaskParameterControls: View {
    @Binding var mask: LumaMask
    var interaction: EditInteraction = .none

    var body: some View {
        switch mask.kind {
        case .linearGradient:
            Text("Drag the handles on the photo to place the gradient.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

        case .radialGradient:
            VStack(spacing: 10) {
                Text("Drag on the photo to move the centre; use Size to resize.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                labelledSlider(String(localized: "Size"), value: $mask.radius, range: 0.02...1.2, interaction: interaction)
                labelledSlider(String(localized: "Softness"), value: $mask.feather, range: 0...1, interaction: interaction)
            }

        case .luminanceRange:
            VStack(spacing: 10) {
                labelledSlider(String(localized: "From"), value: $mask.rangeLow, range: 0...1, interaction: interaction)
                labelledSlider(String(localized: "To"), value: $mask.rangeHigh, range: 0...1, interaction: interaction)
                labelledSlider(String(localized: "Softness"), value: $mask.rangeFeather, range: 0.01...0.5, interaction: interaction)
                Text("Measured on the photo as it looks now, so the band tracks your other adjustments.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

        case .colorRange:
            VStack(spacing: 10) {
                hueSlider
                labelledSlider(String(localized: "Range"), value: $mask.hueWidth, range: 3...180, unit: "°", interaction: interaction)
                labelledSlider(String(localized: "Minimum Saturation"), value: $mask.minSaturation, range: 0...0.6, interaction: interaction)
            }

        case .subject, .background, .people:
            Text(contentAwareHint)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var contentAwareHint: String {
        switch mask.kind {
        case .subject:    return String(localized: "Found on device, the same way Photos lifts a subject out of a picture. If there's no clear subject, the mask won't apply.")
        case .background: return String(localized: "Everything the subject isn't. If there's no clear subject, the mask won't apply.")
        case .people:     return String(localized: "Everyone in the photo. If nobody is detected, the mask won't apply.")
        default:          return ""
        }
    }

    private var hueSlider: some View {
        VStack(spacing: 4) {
            HStack {
                Text("Hue").font(.subheadline)
                Spacer()
                Circle()
                    .fill(color(forHue: mask.hue))
                    .frame(width: 18, height: 18)
                Text(verbatim: "\(Int(mask.hue))°")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Slider(value: Binding(get: { Double(mask.hue) }, set: { mask.hue = Float($0) }),
                   in: 0...360,
                   onEditingChanged: { editing in editing ? interaction.began() : interaction.ended() })
            .background(
                LinearGradient(colors: stride(from: 0, through: 360, by: 30).map { color(forHue: Float($0)) },
                               startPoint: .leading, endPoint: .trailing)
                .frame(height: 4)
                .clipShape(Capsule())
            )
        }
    }

    private func color(forHue hue: Float) -> Color {
        let rgb = LumaColorCube.hslToRGB(hue, 0.9, 0.5)
        return Color(red: Double(rgb.r), green: Double(rgb.g), blue: Double(rgb.b))
    }
}

// MARK: - Shared slider

@ViewBuilder
func labelledSlider(_ title: String,
                    value: Binding<Float>,
                    range: ClosedRange<Float>,
                    unit: String = "",
                    interaction: EditInteraction = .none) -> some View {
    VStack(spacing: 2) {
        HStack {
            Text(title).font(.subheadline)
            Spacer()
            Text(verbatim: unit.isEmpty
                 ? "\(Int((value.wrappedValue * 100).rounded()))"
                 : "\(Int(value.wrappedValue.rounded()))\(unit)")
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        Slider(value: Binding(get: { Double(value.wrappedValue) },
                              set: { value.wrappedValue = Float($0) }),
               in: Double(range.lowerBound)...Double(range.upperBound),
               onEditingChanged: { editing in editing ? interaction.began() : interaction.ended() })
    }
}

// MARK: - On-image handles

/// The photo with draggable mask handles on top.
///
/// Used instead of the zoomable preview while a gradient mask is selected:
/// placing a gradient is a direct-manipulation job, and sharing the surface
/// with pinch-and-pan would mean guessing which gesture the user meant.
struct MaskHandlePreview: View {
    let image: UIImage
    @Binding var mask: LumaMask
    var interaction: EditInteraction = .none

    var body: some View {
        GeometryReader { geometry in
            let rect = fittedRect(in: geometry.size)

            ZStack(alignment: .topLeading) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(width: geometry.size.width, height: geometry.size.height)

                if mask.kind == .linearGradient {
                    guideLine(from: point(mask.start, in: rect), to: point(mask.end, in: rect))
                    handle(at: point(mask.start, in: rect), symbol: "circle.fill") { location in
                        mask.start = normalized(location, in: rect)
                    }
                    handle(at: point(mask.end, in: rect), symbol: "circle") { location in
                        mask.end = normalized(location, in: rect)
                    }
                } else if mask.kind == .radialGradient {
                    let center = point(mask.center, in: rect)
                    let radius = CGFloat(mask.radius) * min(rect.width, rect.height)
                    Circle()
                        .stroke(Color.white.opacity(0.9), style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                        .frame(width: radius * 2, height: radius * 2)
                        .position(center)
                        .allowsHitTesting(false)
                    handle(at: center, symbol: "plus.circle.fill") { location in
                        mask.center = normalized(location, in: rect)
                    }
                }
            }
        }
    }

    private func fittedRect(in container: CGSize) -> CGRect {
        guard image.size.width > 0, image.size.height > 0 else { return CGRect(origin: .zero, size: container) }
        let factor = min(container.width / image.size.width, container.height / image.size.height)
        let size = CGSize(width: image.size.width * factor, height: image.size.height * factor)
        return CGRect(x: (container.width - size.width) / 2,
                      y: (container.height - size.height) / 2,
                      width: size.width, height: size.height)
    }

    private func point(_ normalized: NormalizedPoint, in rect: CGRect) -> CGPoint {
        CGPoint(x: rect.minX + CGFloat(normalized.x) * rect.width,
                y: rect.minY + CGFloat(normalized.y) * rect.height)
    }

    private func normalized(_ point: CGPoint, in rect: CGRect) -> NormalizedPoint {
        guard rect.width > 0, rect.height > 0 else { return NormalizedPoint(x: 0.5, y: 0.5) }
        return NormalizedPoint(x: Float((point.x - rect.minX) / rect.width),
                               y: Float((point.y - rect.minY) / rect.height)).clamped()
    }

    private func guideLine(from start: CGPoint, to end: CGPoint) -> some View {
        Path { path in
            path.move(to: start)
            path.addLine(to: end)
        }
        .stroke(Color.white.opacity(0.9), style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
        .allowsHitTesting(false)
    }

    private func handle(at position: CGPoint, symbol: String, moved: @escaping (CGPoint) -> Void) -> some View {
        Image(systemName: symbol)
            .font(.title2)
            .foregroundStyle(.white)
            .shadow(radius: 3)
            .frame(width: 44, height: 44)
            .contentShape(Circle())
            .position(position)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        interaction.began()
                        moved(value.location)
                    }
                    .onEnded { _ in interaction.ended() }
            )
    }
}
