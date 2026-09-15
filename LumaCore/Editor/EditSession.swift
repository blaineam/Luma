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

    private let baseImage: CIImage?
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

    /// Never fails. A photo Core Image cannot open still produces a session
    /// so the editor can say so on screen — an editor that silently presents
    /// nothing is the worst of the three outcomes, and it is exactly what a
    /// failable initializer produced in the Photos extension.
    init(image: UIImage,
         adjustments: LumaAdjustments = .identity,
         intensity: Float = 100,
         styleIdentifier: String? = nil,
         styleTitle: String? = nil) {
        let scaled = image.scaleImage(toLongEdge: EditSession.previewLongEdge) ?? image.fixOrientation()
        self.baseImage = LumaImageLoader.ciImage(from: scaled)
        self.original = scaled
        self.preview = scaled
        self.adjustments = adjustments
        self.intensity = intensity
        self.styleIdentifier = styleIdentifier
        self.styleTitle = styleTitle
        if baseImage == nil {
            logger.error("Core Image could not open this photo; the editor will show it as unavailable")
        } else if !adjustments.isIdentity {
            scheduleRender()
        }
    }

    /// False when the photo could not be opened for rendering.
    var canRender: Bool { baseImage != nil }

    // MARK: - Rendering

    private func scheduleRender() {
        guard baseImage != nil else { return }
        renderGeneration += 1
        guard !renderInFlight else {
            pendingRender = true
            return
        }
        startRender()
    }

    private func startRender() {
        guard baseImage != nil else { return }
        renderInFlight = true
        pendingRender = false
        isRendering = true
        let generation = renderGeneration
        let recipe = effectiveAdjustments
        guard let base = baseImage else { return }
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

    // MARK: - Undo / redo

    /// Everything one undo step restores.
    struct Snapshot: Equatable {
        var adjustments: LumaAdjustments
        var intensity: Float
        var styleIdentifier: String?
        var styleTitle: String?
    }

    /// Deep enough to cover a working session, bounded so a long edit cannot
    /// grow without limit.
    private static let historyDepth = 60

    @Published private(set) var canUndo = false
    @Published private(set) var canRedo = false

    private var undoStack: [Snapshot] = []
    private var redoStack: [Snapshot] = []
    /// The state a continuous gesture started from. A slider drag emits
    /// dozens of values; undo should step over the whole drag, not unwind it
    /// one frame at a time.
    private var interactionStart: Snapshot?

    var snapshot: Snapshot {
        Snapshot(adjustments: adjustments,
                 intensity: intensity,
                 styleIdentifier: styleIdentifier,
                 styleTitle: styleTitle)
    }

    private func restore(_ snapshot: Snapshot) {
        styleIdentifier = snapshot.styleIdentifier
        styleTitle = snapshot.styleTitle
        intensity = snapshot.intensity
        adjustments = snapshot.adjustments
    }

    private func pushUndo(_ snapshot: Snapshot) {
        undoStack.append(snapshot)
        if undoStack.count > Self.historyDepth { undoStack.removeFirst() }
        redoStack.removeAll()
        refreshHistoryFlags()
    }

    private func refreshHistoryFlags() {
        canUndo = !undoStack.isEmpty
        canRedo = !redoStack.isEmpty
    }

    /// Call when a continuous gesture starts (a slider grab, a curve drag).
    func beginInteraction() {
        guard interactionStart == nil else { return }
        interactionStart = snapshot
    }

    /// Call when it ends. Records one step if anything actually moved.
    func endInteraction() {
        defer { interactionStart = nil }
        guard let start = interactionStart, start != snapshot else { return }
        pushUndo(start)
    }

    /// Wraps a discrete change (a reset, a style match) as one undo step.
    func commit(_ change: () -> Void) {
        let before = snapshot
        change()
        guard before != snapshot else { return }
        pushUndo(before)
    }

    func undo() {
        guard let previous = undoStack.popLast() else { return }
        redoStack.append(snapshot)
        restore(previous)
        refreshHistoryFlags()
    }

    func redo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(snapshot)
        restore(next)
        refreshHistoryFlags()
    }

    // MARK: - Editing operations

    func reset(_ slider: LumaAdjustments.Slider) {
        commit { adjustments[keyPath: slider.keyPath] = 0 }
    }

    func resetAll() {
        commit {
            adjustments = .identity
            intensity = 100
            styleTitle = nil
            styleIdentifier = nil
        }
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
                self.commit {
                    self.styleIdentifier = identifier
                    self.styleTitle = title
                    self.adjustments = solved
                }
                self.isSolving = false
            }
        }
    }

    /// Renders at full resolution for export or clipboard use.
    func renderFullResolution(from image: UIImage) -> UIImage? {
        renderer.render(effectiveAdjustments, on: image)
    }
}
