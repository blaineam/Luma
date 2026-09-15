//
//  ZoomablePreview.swift
//  Luma
//
//  The photo under the sliders: pinch to zoom, drag to pan, and a compare
//  toggle that swaps the edited image for the original *without moving* —
//  both images share one transform, so you can zoom into a detail and flip
//  back and forth on it.
//

import SwiftUI

struct ZoomablePreview: View {
    let edited: UIImage
    let original: UIImage
    /// True while the original is showing.
    @Binding var isComparing: Bool

    private static let maxScale: CGFloat = 8
    private static let doubleTapScale: CGFloat = 3

    @State private var committedScale: CGFloat = 1
    @State private var committedOffset: CGSize = .zero
    @GestureState private var pinch: CGFloat = 1
    @GestureState private var drag: CGSize = .zero

    private var scale: CGFloat { committedScale * pinch }

    var body: some View {
        GeometryReader { geometry in
            let displayed = isComparing ? original : edited
            let fitted = fittedSize(for: displayed.size, in: geometry.size)
            let offset = clamped(CGSize(width: committedOffset.width + drag.width,
                                        height: committedOffset.height + drag.height),
                                 fitted: fitted,
                                 container: geometry.size,
                                 scale: scale)

            Image(uiImage: displayed)
                .resizable()
                .interpolation(.high)
                .scaledToFit()
                .frame(width: geometry.size.width, height: geometry.size.height)
                .scaleEffect(scale)
                .offset(offset)
                .clipped()
                .contentShape(Rectangle())
                .gesture(
                    // Both at once: a pinch that drifts should still pan.
                    SimultaneousGesture(
                        MagnifyGesture()
                            .updating($pinch) { value, state, _ in state = value.magnification }
                            .onEnded { value in
                                committedScale = min(max(committedScale * value.magnification, 1), Self.maxScale)
                                committedOffset = clamped(committedOffset, fitted: fitted,
                                                          container: geometry.size, scale: committedScale)
                            },
                        DragGesture()
                            .updating($drag) { value, state, _ in
                                // Panning only means anything once zoomed in.
                                state = committedScale > 1 ? value.translation : .zero
                            }
                            .onEnded { value in
                                guard committedScale > 1 else { return }
                                committedOffset = clamped(CGSize(width: committedOffset.width + value.translation.width,
                                                                 height: committedOffset.height + value.translation.height),
                                                          fitted: fitted, container: geometry.size, scale: committedScale)
                            }
                    )
                )
                .onTapGesture(count: 2) {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                        if committedScale > 1.01 {
                            committedScale = 1
                            committedOffset = .zero
                        } else {
                            committedScale = Self.doubleTapScale
                        }
                    }
                }
                .animation(.easeInOut(duration: 0.12), value: isComparing)
        }
    }

    /// Size the image actually occupies inside the container once fitted.
    private func fittedSize(for imageSize: CGSize, in container: CGSize) -> CGSize {
        guard imageSize.width > 0, imageSize.height > 0,
              container.width > 0, container.height > 0 else { return container }
        let factor = min(container.width / imageSize.width, container.height / imageSize.height)
        return CGSize(width: imageSize.width * factor, height: imageSize.height * factor)
    }

    /// Keeps the photo from being dragged off screen: the pan is bounded by
    /// how much of the scaled image actually overflows the container.
    private func clamped(_ offset: CGSize, fitted: CGSize, container: CGSize, scale: CGFloat) -> CGSize {
        let overflowX = max((fitted.width * scale - container.width) / 2, 0)
        let overflowY = max((fitted.height * scale - container.height) / 2, 0)
        return CGSize(width: min(max(offset.width, -overflowX), overflowX),
                      height: min(max(offset.height, -overflowY), overflowY))
    }
}
