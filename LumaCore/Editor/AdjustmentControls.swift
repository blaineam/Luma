//
//  AdjustmentControls.swift
//  Luma
//
//  The individual controls behind the editor: a slider row that reads like
//  the Photos app's, an interactive tone curve, the eight-band colour mixer
//  and split toning.
//

import SwiftUI

/// Brackets a continuous gesture so undo records the whole drag as one step
/// instead of one step per emitted value.
struct EditInteraction {
    var began: () -> Void = {}
    var ended: () -> Void = {}

    static let none = EditInteraction()

    /// Wraps a discrete change (a reset, a swatch tap) as a single step.
    func discrete(_ change: () -> Void) {
        began()
        change()
        ended()
    }
}

// MARK: - Slider row

/// One adjustment. Shows its value the way editors do (0 in the middle for
/// a bipolar control) and resets on a double tap, which is the gesture
/// people already reach for.
struct AdjustmentSliderRow: View {
    let slider: LumaAdjustments.Slider
    @Binding var value: Float
    var interaction: EditInteraction = .none

    private var displayValue: Int { Int((value * 100).rounded()) }

    var body: some View {
        VStack(spacing: 2) {
            HStack {
                Label(slider.localizedName, systemImage: slider.symbolName)
                    .font(.subheadline)
                    .labelStyle(.titleAndIcon)
                Spacer()
                Text(verbatim: displayValue > 0 && slider.isBipolar ? "+\(displayValue)" : "\(displayValue)")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(value == 0 ? .secondary : Color.accentColor)
            }
            Slider(value: Binding(get: { Double(value) },
                                  set: { value = Float($0) }),
                   in: Double(slider.range.lowerBound)...Double(slider.range.upperBound),
                   onEditingChanged: { editing in editing ? interaction.began() : interaction.ended() })
            .tint(.accentColor)
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { interaction.discrete { value = 0 } }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("slider-\(slider.id)")
        .accessibilityLabel(slider.localizedName)
        .accessibilityValue(Text(verbatim: "\(displayValue)"))
        .accessibilityAdjustableAction { direction in
            let step: Float = 0.05
            switch direction {
            case .increment: interaction.discrete { value = min(value + step, slider.range.upperBound) }
            case .decrement: interaction.discrete { value = max(value - step, slider.range.lowerBound) }
            default: break
            }
        }
    }
}

// MARK: - Tone curve

/// A draggable five-point curve. The end points move vertically only, which
/// is what keeps the black and white points where the Light sliders put them.
struct ToneCurveEditor: View {
    @Binding var curve: ToneCurvePoints
    var tint: Color = .primary
    var interaction: EditInteraction = .none

    @State private var draggingIndex: Int?

    private static let xPositions: [Float] = [0, 0.25, 0.5, 0.75, 1]

    var body: some View {
        GeometryReader { geometry in
            let size = min(geometry.size.width, geometry.size.height)
            let rect = CGRect(x: (geometry.size.width - size) / 2, y: 0, width: size, height: size)

            ZStack {
                grid(in: rect)
                curvePath(in: rect)
                    .stroke(tint, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                ForEach(0..<5, id: \.self) { index in
                    let point = position(of: index, in: rect)
                    Circle()
                        .fill(tint)
                        .frame(width: draggingIndex == index ? 16 : 11)
                        .position(point)
                        .animation(.easeOut(duration: 0.12), value: draggingIndex)
                }
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { drag in
                        if draggingIndex == nil { interaction.began() }
                        let index = draggingIndex ?? nearestIndex(to: drag.startLocation, in: rect)
                        draggingIndex = index
                        let normalized = Float(1 - (drag.location.y - rect.minY) / rect.height)
                        curve.values[index] = min(max(normalized, 0), 1)
                    }
                    .onEnded { _ in
                        draggingIndex = nil
                        interaction.ended()
                    }
            )
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityLabel(Text("Tone curve"))
    }

    private func position(of index: Int, in rect: CGRect) -> CGPoint {
        CGPoint(x: rect.minX + CGFloat(Self.xPositions[index]) * rect.width,
                y: rect.minY + (1 - CGFloat(curve.values[index])) * rect.height)
    }

    private func nearestIndex(to point: CGPoint, in rect: CGRect) -> Int {
        let x = Float((point.x - rect.minX) / max(rect.width, 1))
        return Self.xPositions.enumerated().min { abs($0.element - x) < abs($1.element - x) }?.offset ?? 0
    }

    private func curvePath(in rect: CGRect) -> Path {
        var path = Path()
        let steps = 64
        for step in 0...steps {
            let x = Float(step) / Float(steps)
            let y = curve.value(at: x)
            let point = CGPoint(x: rect.minX + CGFloat(x) * rect.width,
                                y: rect.minY + (1 - CGFloat(y)) * rect.height)
            if step == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        return path
    }

    private func grid(in rect: CGRect) -> some View {
        ZStack {
            Rectangle()
                .fill(Color(UIColor.secondarySystemBackground))
                .frame(width: rect.width, height: rect.height)
                .position(x: rect.midX, y: rect.midY)
            Path { path in
                for i in 1..<4 {
                    let t = CGFloat(i) / 4
                    path.move(to: CGPoint(x: rect.minX + t * rect.width, y: rect.minY))
                    path.addLine(to: CGPoint(x: rect.minX + t * rect.width, y: rect.maxY))
                    path.move(to: CGPoint(x: rect.minX, y: rect.minY + t * rect.height))
                    path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + t * rect.height))
                }
            }
            .stroke(Color.secondary.opacity(0.25), lineWidth: 0.5)
            Path { path in
                path.move(to: CGPoint(x: rect.minX, y: rect.maxY))
                path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
            }
            .stroke(Color.secondary.opacity(0.4), style: StrokeStyle(lineWidth: 0.5, dash: [3, 3]))
        }
    }
}

/// The four curves with a channel picker.
struct ToneCurvesEditor: View {
    @Binding var curves: ToneCurves
    var interaction: EditInteraction = .none
    @State private var channel = Channel.master

    enum Channel: String, CaseIterable, Identifiable {
        case master, red, green, blue
        var id: String { rawValue }

        var localizedName: String {
            switch self {
            case .master: return String(localized: "RGB")
            case .red:    return String(localized: "Red")
            case .green:  return String(localized: "Green")
            case .blue:   return String(localized: "Blue")
            }
        }

        var tint: Color {
            switch self {
            case .master: return .primary
            case .red:    return .red
            case .green:  return .green
            case .blue:   return .blue
            }
        }
    }

    private var binding: Binding<ToneCurvePoints> {
        switch channel {
        case .master: return $curves.master
        case .red:    return $curves.red
        case .green:  return $curves.green
        case .blue:   return $curves.blue
        }
    }

    var body: some View {
        VStack(spacing: 12) {
            Picker("Channel", selection: $channel) {
                ForEach(Channel.allCases) { Text($0.localizedName).tag($0) }
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("curvesChannel")

            ToneCurveEditor(curve: binding, tint: channel.tint, interaction: interaction)
                .frame(maxHeight: 240)

            Button(role: .destructive) {
                interaction.discrete { binding.wrappedValue = ToneCurvePoints() }
            } label: {
                Label("Reset \(channel.localizedName) Curve", systemImage: "arrow.uturn.backward")
            }
            .buttonStyle(.bordered)
            .accessibilityIdentifier("curvesReset")
            .disabled(binding.wrappedValue.isIdentity)
        }
    }
}

// MARK: - Colour mixer

/// Eight hue families, three sliders each. Picking a band by its own colour
/// keeps it obvious which pixels a slider is about to move.
struct ColorMixerEditor: View {
    @Binding var mixer: ColorMixer
    var interaction: EditInteraction = .none
    @State private var band: HueBand = .red

    var body: some View {
        VStack(spacing: 14) {
            HStack(spacing: 8) {
                ForEach(HueBand.allCases, id: \.rawValue) { candidate in
                    Button {
                        band = candidate
                    } label: {
                        Circle()
                            .fill(color(for: candidate))
                            .frame(width: 26, height: 26)
                            .overlay(
                                Circle().stroke(Color.primary, lineWidth: band == candidate ? 2.5 : 0)
                            )
                            .overlay(alignment: .bottomTrailing) {
                                if !mixer[candidate].isIdentity {
                                    Circle()
                                        .fill(Color.primary)
                                        .frame(width: 6, height: 6)
                                }
                            }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(candidate.localizedName)
                    .accessibilityIdentifier("mixerBand-\(candidate.rawValue)")
                    .accessibilityAddTraits(band == candidate ? .isSelected : [])
                }
            }
            .frame(maxWidth: .infinity)

            Text(band.localizedName).font(.headline)
                .accessibilityIdentifier("mixerBandName")

            mixerSlider(String(localized: "Hue"), value: Binding(
                get: { mixer[band].hue },
                set: { mixer[band].hue = $0 }))
            mixerSlider(String(localized: "Saturation"), value: Binding(
                get: { mixer[band].saturation },
                set: { mixer[band].saturation = $0 }))
            mixerSlider(String(localized: "Luminance"), value: Binding(
                get: { mixer[band].luminance },
                set: { mixer[band].luminance = $0 }))

            Button(role: .destructive) {
                interaction.discrete { mixer[band] = ColorMixerBand() }
            } label: {
                Label("Reset \(band.localizedName)", systemImage: "arrow.uturn.backward")
            }
            .buttonStyle(.bordered)
            .accessibilityIdentifier("mixerReset")
            .disabled(mixer[band].isIdentity)
        }
    }

    private func mixerSlider(_ title: String, value: Binding<Float>) -> some View {
        VStack(spacing: 2) {
            HStack {
                Text(title).font(.subheadline)
                Spacer()
                Text(verbatim: "\(Int((value.wrappedValue * 100).rounded()))")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(value.wrappedValue == 0 ? .secondary : Color.accentColor)
                    .accessibilityIdentifier("mixerValue-\(title)")
            }
            Slider(value: Binding(get: { Double(value.wrappedValue) },
                                  set: { value.wrappedValue = Float($0) }), in: -1...1,
                   onEditingChanged: { editing in editing ? interaction.began() : interaction.ended() })
                .accessibilityIdentifier("mixerSlider-\(title)")
        }
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { interaction.discrete { value.wrappedValue = 0 } }
    }

    private func color(for band: HueBand) -> Color {
        let rgb = LumaColorCube.hslToRGB(band.centerDegrees, 0.85, 0.5)
        return Color(red: Double(rgb.r), green: Double(rgb.g), blue: Double(rgb.b))
    }
}

// MARK: - Split toning

struct SplitToningEditor: View {
    @Binding var toning: SplitToning
    var interaction: EditInteraction = .none

    var body: some View {
        VStack(spacing: 16) {
            toneSection(title: String(localized: "Shadows"),
                        hue: $toning.shadowHue,
                        strength: $toning.shadowStrength)
            toneSection(title: String(localized: "Highlights"),
                        hue: $toning.highlightHue,
                        strength: $toning.highlightStrength)

            VStack(spacing: 2) {
                HStack {
                    Text("Balance").font(.subheadline)
                    Spacer()
                    Text(verbatim: "\(Int((toning.balance * 100).rounded()))")
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(toning.balance == 0 ? .secondary : Color.accentColor)
                        .accessibilityIdentifier("toningBalanceValue")
                }
                Slider(value: Binding(get: { Double(toning.balance) },
                                      set: { toning.balance = Float($0) }), in: -1...1,
                       onEditingChanged: { editing in editing ? interaction.began() : interaction.ended() })
                    .accessibilityIdentifier("toningBalance")
            }
            .contentShape(Rectangle())
            .onTapGesture(count: 2) { interaction.discrete { toning.balance = 0 } }
        }
    }

    private func toneSection(title: String, hue: Binding<Float>, strength: Binding<Float>) -> some View {
        VStack(spacing: 6) {
            HStack {
                Text(title).font(.headline)
                Spacer()
                Circle()
                    .fill(color(forHue: hue.wrappedValue))
                    .frame(width: 22, height: 22)
                    .opacity(Double(0.25 + strength.wrappedValue * 0.75))
            }
            Slider(value: Binding(get: { Double(hue.wrappedValue) },
                                  set: { hue.wrappedValue = Float($0) }), in: 0...360,
                   onEditingChanged: { editing in editing ? interaction.began() : interaction.ended() })
            .background(
                LinearGradient(colors: stride(from: 0, through: 360, by: 30).map { color(forHue: Float($0)) },
                               startPoint: .leading, endPoint: .trailing)
                .frame(height: 4)
                .clipShape(Capsule())
            )
            HStack {
                Text("Strength").font(.subheadline)
                Slider(value: Binding(get: { Double(strength.wrappedValue) },
                                      set: { strength.wrappedValue = Float($0) }), in: 0...1,
                       onEditingChanged: { editing in editing ? interaction.began() : interaction.ended() })
            }
        }
    }

    private func color(forHue hue: Float) -> Color {
        let rgb = LumaColorCube.hslToRGB(hue, 0.9, 0.5)
        return Color(red: Double(rgb.r), green: Double(rgb.g), blue: Double(rgb.b))
    }
}
