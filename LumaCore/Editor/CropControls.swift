//
//  CropControls.swift
//  Luma
//
//  Reframing: the crop rectangle on the photo, and the straighten,
//  perspective and rotation controls beside it.
//

import SwiftUI

struct CropSection: View {
    @ObservedObject var session: EditSession
    var interaction: EditInteraction = .none
    /// Miller Suite: the Lens Distortion slider is a lens tool.
    @ObservedObject private var gate = LumaGate.shared

    private var geometry: Binding<LumaGeometry> {
        Binding(get: { session.recipe.geometry },
                set: { session.recipe.geometry = $0 })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Drag the corners on the photo to crop.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            aspectRow
            rotateRow

            VStack(spacing: 2) {
                HStack {
                    Text("Straighten").font(.subheadline)
                    Spacer()
                    Button {
                        session.autoStraighten()
                    } label: {
                        Label("Auto", systemImage: "wand.and.stars")
                            .font(.caption)
                    }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("cropAutoStraighten")
                    .disabled(session.isStraightening)
                    Text(verbatim: "\(Int(geometry.wrappedValue.straighten))°")
                        .accessibilityIdentifier("cropStraightenValue")
                        .font(.subheadline.monospacedDigit())
                        .frame(width: 42, alignment: .trailing)
                        .foregroundStyle(geometry.wrappedValue.straighten == 0 ? .secondary : Color.accentColor)
                }
                Slider(value: Binding(get: { Double(geometry.wrappedValue.straighten) },
                                      set: { geometry.wrappedValue.straighten = Float($0) }),
                       in: -45...45,
                       onEditingChanged: { editing in editing ? interaction.began() : interaction.ended() })
                    .accessibilityIdentifier("cropStraighten")
            }
            .contentShape(Rectangle())
            .onTapGesture(count: 2) { interaction.discrete { geometry.wrappedValue.straighten = 0 } }

            labelledSlider(String(localized: "Vertical"),
                           value: Binding(get: { geometry.wrappedValue.verticalPerspective },
                                          set: { geometry.wrappedValue.verticalPerspective = $0 }),
                           range: -1...1, interaction: interaction)
            labelledSlider(String(localized: "Horizontal"),
                           value: Binding(get: { geometry.wrappedValue.horizontalPerspective },
                                          set: { geometry.wrappedValue.horizontalPerspective = $0 }),
                           range: -1...1, interaction: interaction)
            if LensDistortion.isAvailable && !gate.isPro {
                LumaLockedRow(feature: .lensTools, title: String(localized: "Lens Distortion"))
            } else if LensDistortion.isAvailable {
                labelledSlider(String(localized: "Lens Distortion"),
                               value: Binding(get: { geometry.wrappedValue.distortion },
                                              set: { geometry.wrappedValue.distortion = $0 }),
                               range: -1...1, interaction: interaction)
            }
            Text("Vertical corrects a photo taken looking up or down at something tall. Horizontal corrects one taken from off to the side. Lens Distortion straightens lines a wide lens has bowed outward.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Button(role: .destructive) {
                interaction.discrete { geometry.wrappedValue = LumaGeometry() }
            } label: {
                Label("Reset Framing", systemImage: "arrow.uturn.backward")
            }
            .buttonStyle(.bordered)
            .accessibilityIdentifier("cropReset")
            .disabled(geometry.wrappedValue.isIdentity)
        }
        .alert("Couldn't Straighten", isPresented: Binding(get: { session.straightenFailure != nil },
                                                          set: { if !$0 { session.straightenFailure = nil } })) {
            Button("OK", role: .cancel) { session.straightenFailure = nil }
        } message: {
            Text(session.straightenFailure ?? "")
        }
    }

    private var aspectRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(LumaGeometry.AspectPreset.allCases) { preset in
                    Button {
                        interaction.discrete {
                            if preset == .freeform {
                                geometry.wrappedValue.setCropRect(CGRect(x: 0, y: 0, width: 1, height: 1))
                            } else {
                                geometry.wrappedValue.applyAspect(preset, sourceAspect: session.sourceAspect)
                            }
                        }
                    } label: {
                        Text(preset.localizedName)
                            .font(.caption)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Color(UIColor.secondarySystemBackground), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("cropAspect-\(preset.rawValue)")
                }
            }
            .padding(.vertical, 2)
        }
    }

    private var rotateRow: some View {
        HStack(spacing: 10) {
            Button {
                interaction.discrete { geometry.wrappedValue.quarterTurns = (geometry.wrappedValue.quarterTurns + 3) % 4 }
            } label: {
                Label("Rotate Left", systemImage: "rotate.left")
            }
            .accessibilityIdentifier("cropRotateLeft")
            Button {
                interaction.discrete { geometry.wrappedValue.quarterTurns = (geometry.wrappedValue.quarterTurns + 1) % 4 }
            } label: {
                Label("Rotate Right", systemImage: "rotate.right")
            }
            .accessibilityIdentifier("cropRotateRight")
            Toggle(isOn: Binding(get: { geometry.wrappedValue.isMirrored },
                                 set: { value in interaction.discrete { geometry.wrappedValue.isMirrored = value } })) {
                Label("Flip", systemImage: "arrow.left.and.right.righttriangle.left.righttriangle.right")
            }
            .accessibilityIdentifier("cropFlip")
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.bordered)
        .toggleStyle(.button)
    }
}

/// The photo with the crop rectangle drawn on it.
///
/// The image behind the overlay is rendered with the straighten and
/// perspective applied but the crop opened to the full frame, so what is
/// being cropped away stays visible — dimmed — while the handles move.
struct CropOverlayPreview: View {
    let image: UIImage
    @Binding var geometry: LumaGeometry
    var interaction: EditInteraction = .none

    private enum Handle { case topLeft, topRight, bottomLeft, bottomRight, whole }

    @State private var active: Handle?
    @State private var startRect: CGRect?

    var body: some View {
        GeometryReader { proxy in
            let frame = fittedRect(in: proxy.size)
            let crop = pixelRect(geometry.cropRect, in: frame)

            ZStack(alignment: .topLeading) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(width: proxy.size.width, height: proxy.size.height)

                // Everything outside the crop, dimmed.
                Path { path in
                    path.addRect(frame)
                    path.addRect(crop)
                }
                .fill(Color.black.opacity(0.55), style: FillStyle(eoFill: true))
                .allowsHitTesting(false)

                thirdsGrid(in: crop)

                Rectangle()
                    .stroke(Color.white, lineWidth: 1.5)
                    .frame(width: crop.width, height: crop.height)
                    .position(x: crop.midX, y: crop.midY)
                    .allowsHitTesting(false)

                corner(at: CGPoint(x: crop.minX, y: crop.minY), handle: .topLeft, frame: frame)
                corner(at: CGPoint(x: crop.maxX, y: crop.minY), handle: .topRight, frame: frame)
                corner(at: CGPoint(x: crop.minX, y: crop.maxY), handle: .bottomLeft, frame: frame)
                corner(at: CGPoint(x: crop.maxX, y: crop.maxY), handle: .bottomRight, frame: frame)
            }
        }
    }

    private func thirdsGrid(in rect: CGRect) -> some View {
        Path { path in
            for i in 1..<3 {
                let x = rect.minX + rect.width * CGFloat(i) / 3
                path.move(to: CGPoint(x: x, y: rect.minY))
                path.addLine(to: CGPoint(x: x, y: rect.maxY))
                let y = rect.minY + rect.height * CGFloat(i) / 3
                path.move(to: CGPoint(x: rect.minX, y: y))
                path.addLine(to: CGPoint(x: rect.maxX, y: y))
            }
        }
        .stroke(Color.white.opacity(0.35), lineWidth: 0.5)
        .allowsHitTesting(false)
    }

    private func corner(at point: CGPoint, handle: Handle, frame: CGRect) -> some View {
        Rectangle()
            .fill(Color.white)
            .frame(width: 22, height: 3)
            .overlay(Rectangle().fill(Color.white).frame(width: 3, height: 22))
            .shadow(radius: 2)
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
            .position(point)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        if active == nil {
                            active = handle
                            startRect = geometry.cropRect
                            interaction.began()
                        }
                        drag(handle, to: value.location, in: frame)
                    }
                    .onEnded { _ in
                        active = nil
                        startRect = nil
                        interaction.ended()
                    }
            )
    }

    private func drag(_ handle: Handle, to location: CGPoint, in frame: CGRect) {
        guard frame.width > 0, frame.height > 0 else { return }
        let x = min(max((location.x - frame.minX) / frame.width, 0), 1)
        let y = min(max((location.y - frame.minY) / frame.height, 0), 1)
        var rect = geometry.cropRect
        let minimum = CGFloat(LumaGeometry.minimumCropFraction)

        switch handle {
        case .topLeft:
            let maxX = rect.maxX - minimum, maxY = rect.maxY - minimum
            rect = CGRect(x: min(x, maxX), y: min(y, maxY),
                          width: rect.maxX - min(x, maxX), height: rect.maxY - min(y, maxY))
        case .topRight:
            let minX = rect.minX + minimum, maxY = rect.maxY - minimum
            rect = CGRect(x: rect.minX, y: min(y, maxY),
                          width: max(x, minX) - rect.minX, height: rect.maxY - min(y, maxY))
        case .bottomLeft:
            let maxX = rect.maxX - minimum, minY = rect.minY + minimum
            rect = CGRect(x: min(x, maxX), y: rect.minY,
                          width: rect.maxX - min(x, maxX), height: max(y, minY) - rect.minY)
        case .bottomRight:
            let minX = rect.minX + minimum, minY = rect.minY + minimum
            rect = CGRect(x: rect.minX, y: rect.minY,
                          width: max(x, minX) - rect.minX, height: max(y, minY) - rect.minY)
        case .whole:
            return
        }
        geometry.setCropRect(rect)
    }

    private func fittedRect(in container: CGSize) -> CGRect {
        guard image.size.width > 0, image.size.height > 0 else { return CGRect(origin: .zero, size: container) }
        let factor = min(container.width / image.size.width, container.height / image.size.height)
        let size = CGSize(width: image.size.width * factor, height: image.size.height * factor)
        return CGRect(x: (container.width - size.width) / 2,
                      y: (container.height - size.height) / 2,
                      width: size.width, height: size.height)
    }

    private func pixelRect(_ normalized: CGRect, in frame: CGRect) -> CGRect {
        CGRect(x: frame.minX + normalized.minX * frame.width,
               y: frame.minY + normalized.minY * frame.height,
               width: normalized.width * frame.width,
               height: normalized.height * frame.height)
    }
}
