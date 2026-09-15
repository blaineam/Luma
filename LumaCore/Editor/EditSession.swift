//
//  EditSession.swift
//  Luma
//
//  The live state behind the adjustment editor: one base image, one recipe,
//  and a preview that keeps up with a finger on a slider.
//
//  Renders are coalesced rather than queued — while a slider is moving the
//  only frame worth producing is the latest one, so a drag that outruns the
//  GPU drops the frames in between instead of falling further behind.
//

import SwiftUI
import CoreImage
import Photos
import UIKit
import os

private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "com.blainemiller.Luma", category: "EditSession")

@MainActor
final class EditSession: ObservableObject {

    /// Long edge the on-screen preview renders at. Big enough that detail
    /// adjustments are honest, small enough to stay interactive.
    static let previewLongEdge: CGFloat = 1600

    @Published private(set) var preview: UIImage
    @Published private(set) var original: UIImage
    @Published var adjustments: LumaAdjustments {
        didSet { if adjustments != oldValue { scheduleRender() } }
    }
    /// 0…100. Scales the whole recipe toward "no edit".
    @Published var intensity: Float {
        didSet { if intensity != oldValue { scheduleRender() } }
    }
    @Published private(set) var isRendering = false
    @Published private(set) var isSolving = false
    /// Name of the style the current recipe was fitted from, when there is one.
    @Published var styleTitle: String?
    @Published var styleIdentifier: String?

    private let baseImage: CIImage
    private let renderer = LumaRenderer.shared
    private let renderQueue = DispatchQueue(label: "com.blainemiller.Luma.preview", qos: .userInitiated)
    /// Bumped on every request; a finished render that is not the newest is
    /// thrown away rather than shown.
    private var renderGeneration = 0
    private var renderInFlight = false
    private var pendingRender = false

    /// The recipe as rendered — the sliders scaled by the intensity control.
    var effectiveAdjustments: LumaAdjustments {
        adjustments.scaled(by: intensity / 100)
    }

    var payload: LumaEditPayload {
        LumaEditPayload(adjustments: adjustments,
                        styleIdentifier: styleIdentifier,
                        styleTitle: styleTitle,
                        intensity: intensity)
    }

    init?(image: UIImage,
          adjustments: LumaAdjustments = .identity,
          intensity: Float = 100,
          styleIdentifier: String? = nil,
          styleTitle: String? = nil) {
        guard let scaled = image.scaleImage(toLongEdge: EditSession.previewLongEdge) ?? image.fixOrientation() as UIImage?,
              let ci = LumaImageLoader.ciImage(from: scaled) else { return nil }
        self.baseImage = ci
        self.original = scaled
        self.preview = scaled
        self.adjustments = adjustments
        self.intensity = intensity
        self.styleIdentifier = styleIdentifier
        self.styleTitle = styleTitle
        if !adjustments.isIdentity { scheduleRender() }
    }

    // MARK: - Rendering

    private func scheduleRender() {
        renderGeneration += 1
        guard !renderInFlight else {
            pendingRender = true
            return
        }
        startRender()
    }

    private func startRender() {
        renderInFlight = true
        pendingRender = false
        isRendering = true
        let generation = renderGeneration
        let recipe = effectiveAdjustments
        let base = baseImage
        let renderer = self.renderer

        renderQueue.async { [weak self] in
            let rendered = renderer.cgImage(recipe, from: base)
            Task { @MainActor in
                guard let self else { return }
                self.renderInFlight = false
                if generation == self.renderGeneration, let rendered {
                    self.preview = UIImage(cgImage: rendered, scale: self.original.scale, orientation: .up)
                }
                if self.pendingRender || generation != self.renderGeneration {
                    self.startRender()
                } else {
                    self.isRendering = false
                }
            }
        }
    }

    // MARK: - Editing operations

    func reset(_ slider: LumaAdjustments.Slider) {
        adjustments[keyPath: slider.keyPath] = 0
    }

    func resetAll() {
        adjustments = .identity
        intensity = 100
        styleTitle = nil
        styleIdentifier = nil
    }

    /// Fits a fresh recipe from a style photo. Runs off the main actor: a
    /// solve renders the photo a hundred-odd times at thumbnail size.
    func matchStyle(_ style: UIImage, identifier: String?, title: String?) {
        guard !isSolving else { return }
        isSolving = true
        let source = original
        Task.detached(priority: .userInitiated) {
            let solved = StyleSolver.solve(reference: style, target: source)
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.styleIdentifier = identifier
                self.styleTitle = title
                self.adjustments = solved
                self.isSolving = false
            }
        }
    }

    /// Renders at full resolution for export or clipboard use.
    func renderFullResolution(from image: UIImage) -> UIImage? {
        renderer.render(effectiveAdjustments, on: image)
    }
}
