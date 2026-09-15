//
//  RetouchControls.swift
//  Luma
//
//  Placing and adjusting retouch spots.
//

import SwiftUI

struct RetouchSection: View {
    @ObservedObject var session: EditSession
    var interaction: EditInteraction = .none

    private var spotBinding: Binding<HealSpot>? {
        guard let index = session.selectedSpotIndex else { return nil }
        return Binding(get: { session.recipe.retouch[index] },
                       set: { session.recipe.retouch[index] = $0 })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Tap a blemish on the photo. Luma finds nearby skin or sky to replace it with, and you can drag the green handle to choose somewhere else.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if let spot = spotBinding {
                labelledSlider(String(localized: "Size"),
                               value: Binding(get: { spot.wrappedValue.radius },
                                              set: { spot.wrappedValue.radius = $0 }),
                               range: HealSpot.minimumRadius...HealSpot.maximumRadius,
                               interaction: interaction)
                labelledSlider(String(localized: "Softness"),
                               value: Binding(get: { spot.wrappedValue.feather },
                                              set: { spot.wrappedValue.feather = $0 }),
                               range: 0...1,
                               interaction: interaction)

                HStack {
                    Button {
                        if let id = session.selectedSpotID { session.restoreAutomaticSource(for: id) }
                    } label: {
                        Label("Find Source", systemImage: "wand.and.stars")
                            .font(.caption)
                    }
                    .buttonStyle(.bordered)

                    Spacer()

                    Button(role: .destructive) {
                        if let id = session.selectedSpotID { session.removeSpot(id) }
                    } label: {
                        Label("Remove Spot", systemImage: "trash")
                            .font(.caption)
                    }
                    .buttonStyle(.bordered)
                }
            } else if !session.recipe.retouch.isEmpty {
                Text("Tap a spot on the photo to adjust it.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            if !session.recipe.retouch.isEmpty {
                Divider()
                HStack {
                    Text(spotCountLabel)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button(role: .destructive) {
                        session.clearRetouch()
                    } label: {
                        Text("Clear All").font(.caption)
                    }
                    .buttonStyle(.bordered)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private var spotCountLabel: String {
        let count = session.recipe.retouch.count
        return count == 1
            ? String(localized: "1 spot")
            : String(localized: "\(count) spots")
    }

    private func labelledSlider(_ title: String,
                                value: Binding<Float>,
                                range: ClosedRange<Float>,
                                interaction: EditInteraction) -> some View {
        VStack(spacing: 2) {
            HStack {
                Text(title).font(.subheadline)
                Spacer()
                Text(verbatim: "\(Int((value.wrappedValue / range.upperBound * 100).rounded()))")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Slider(value: Binding(get: { Double(value.wrappedValue) },
                                  set: { value.wrappedValue = Float($0) }),
                   in: Double(range.lowerBound)...Double(range.upperBound),
                   onEditingChanged: { editing in editing ? interaction.began() : interaction.ended() })
        }
    }
}

// MARK: - Preview overlay

/// The photo with its spots marked, and a tap surface for placing new ones.
///
/// The picture shown is the *edited* preview, repairs included, so a spot's
/// result is visible the moment it lands rather than after switching away
/// from the tool.
struct RetouchPreview: View {
    let image: UIImage
    @ObservedObject var session: EditSession
    var interaction: EditInteraction = .none

    /// Radius of the circle drawn for a source handle, in points.
    private let handleRadius: CGFloat = 13

    var body: some View {
        GeometryReader { geometry in
            let rect = fittedRect(in: geometry.size)

            ZStack(alignment: .topLeading) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(width: geometry.size.width, height: geometry.size.height)

                // A tap on bare photo places a spot. Placed under the
                // handles so dragging an existing one never adds another.
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture { location in
                        guard rect.contains(location) else { return }
                        session.addSpot(at: normalized(location, in: rect))
                    }

                ForEach(session.recipe.retouch) { spot in
                    spotOverlay(spot, in: rect)
                }
            }
        }
    }

    @ViewBuilder
    private func spotOverlay(_ spot: HealSpot, in rect: CGRect) -> some View {
        let isSelected = spot.id == session.selectedSpotID
        let centre = point(spot.center, in: rect)
        let radius = CGFloat(spot.radius) * min(rect.width, rect.height)
        let source = CGPoint(x: centre.x + CGFloat(spot.sourceOffset.x) * rect.width,
                             y: centre.y + CGFloat(spot.sourceOffset.y) * rect.height)

        // The repaired area.
        Circle()
            .stroke(Color.white.opacity(isSelected ? 0.95 : 0.55),
                    style: StrokeStyle(lineWidth: isSelected ? 2 : 1.2, dash: [5, 4]))
            .frame(width: radius * 2, height: radius * 2)
            .position(centre)
            .contentShape(Circle())
            .gesture(dragGesture(for: spot.id, in: rect) { value, index in
                session.recipe.retouch[index].center = normalized(value.location, in: rect)
            })

        if isSelected {
            // Where the pixels come from. Only the selected spot shows its
            // source: every spot showing one turns a retouched face into a
            // diagram.
            Path { path in
                path.move(to: centre)
                path.addLine(to: source)
            }
            .stroke(Color.green.opacity(0.85), style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
            .allowsHitTesting(false)

            Circle()
                .stroke(Color.green.opacity(0.95), lineWidth: 2)
                .frame(width: radius * 2, height: radius * 2)
                .position(source)
                .allowsHitTesting(false)

            Circle()
                .fill(Color.green.opacity(0.9))
                .frame(width: handleRadius, height: handleRadius)
                .overlay(Circle().stroke(Color.white, lineWidth: 1.5))
                .frame(width: 44, height: 44)
                .contentShape(Circle())
                .position(source)
                .gesture(dragGesture(for: spot.id, in: rect) { value, index in
                    let centre = point(session.recipe.retouch[index].center, in: rect)
                    session.recipe.retouch[index].sourceOffset = NormalizedPoint(
                        x: Float((value.location.x - centre.x) / rect.width),
                        y: Float((value.location.y - centre.y) / rect.height))
                })
        }
    }

    /// Selecting on touch-down and editing on the same gesture: a tap that
    /// only selects would mean two taps before anything can be dragged.
    private func dragGesture(for id: UUID,
                             in rect: CGRect,
                             moved: @escaping (DragGesture.Value, Int) -> Void) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                if session.selectedSpotID != id { session.selectedSpotID = id }
                guard let index = session.recipe.retouch.firstIndex(where: { $0.id == id }) else { return }
                interaction.began()
                moved(value, index)
            }
            .onEnded { _ in interaction.ended() }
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
                               y: Float((point.y - rect.minY) / rect.height))
    }
}
