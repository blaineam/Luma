//
//  PhotoEditingViewController.swift
//  LumaPhotoEditing
//
//  Luma's editor, running inside the Photos app.
//
//  This is the supported way for a third-party app's adjustments to live in
//  the Photos editing UI: Photos hands the extension the asset's original
//  plus any adjustment payload the extension says it can read, and takes
//  back a rendered image and a new payload. Because the payload is the same
//  `LumaEditPayload` the app writes, an edit started in Luma can be picked
//  up here — and one made here reopens in Luma — with every slider intact.
//

import UIKit
import SwiftUI
import Photos
// PhotosUI is what vends `PHContentEditingController` *and* the extension
// context class `ExtensionFoundation` looks up when Photos opens this
// extension. Importing it is not enough to guarantee a link: with nothing
// from PhotosUI used at runtime beyond a protocol conformance, the framework
// went unlinked and the lookup trapped in
// `+[EXConcreteExtensionContextVendor _extensionContextClass]` — before any
// code here ran, which is why the extension was a black sheet with nothing
// in the logs. The target also passes `-framework PhotosUI` explicitly, so
// the dependency is a link-time fact rather than an inference.
import PhotosUI
import os

private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "com.blainemiller.Luma.PhotoEditing",
                            category: "PhotoEditing")

final class PhotoEditingViewController: UIViewController, PHContentEditingController {

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        // Something on screen before Photos has handed over the photo.
        //
        // The extension came up as a black sheet on device and stayed that
        // way, and an empty view cannot tell you whether the extension never
        // launched, launched and failed, or launched and is still waiting.
        // This does: if the sheet is blank, `startContentEditing` was never
        // called and the problem is upstream of any of this code.
        install(LoadingPlaceholder())
        logger.log("viewDidLoad: placeholder installed")
    }


    private var input: PHContentEditingInput?
    private var session: EditSession?
    private var hostingController: UIHostingController<AnyView>?
    /// The recipe the extension opened with, so cancel-confirmation can tell
    /// "nothing touched" from "edited and not saved".
    private var openingPayload: LumaEditPayload?
    /// The clip, when this is a video rather than a still.
    private var audiovisualAsset: AVAsset?
    private let styleLibrary = StyleLibraryStore()

    // MARK: - PHContentEditingController

    /// Yes for Luma's own payload. Answering yes is what makes Photos hand
    /// back the untouched original plus the stored sliders instead of the
    /// previously rendered result — the difference between re-editing and
    /// editing an edit.
    func canHandle(_ adjustmentData: PHAdjustmentData) -> Bool {
        LumaEditPayload.canDecode(adjustmentData)
    }

    func startContentEditing(with contentEditingInput: PHContentEditingInput, placeholderImage: UIImage) {
        logger.log("startContentEditing: displaySize=\(contentEditingInput.displaySizeImage != nil, privacy: .public) type=\(contentEditingInput.uniformTypeIdentifier ?? "nil", privacy: .public) hasLumaPayload=\(LumaEditPayload.canDecode(contentEditingInput.adjustmentData), privacy: .public)")
        self.input = contentEditingInput

        let payload = LumaEditPayload.decode(contentEditingInput.adjustmentData)
        openingPayload = payload

        audiovisualAsset = contentEditingInput.audiovisualAsset

        let displayImage = contentEditingInput.displaySizeImage ?? placeholderImage
        let session = EditSession(image: displayImage,
                                  recipe: payload?.recipe ?? .identity,
                                  intensity: payload?.intensity ?? 100,
                                  styleIdentifier: payload?.styleIdentifier,
                                  styleTitle: payload?.styleTitle)
        self.session = session

        // A video's `displaySizeImage` is a small poster frame. Editing
        // against a frame from a quarter of the way in — past any fade-up,
        // and at a usable size — is a far better guide to what the clip will
        // look like, so it replaces the preview once it arrives.
        if let clip = contentEditingInput.audiovisualAsset {
            Task { [weak self] in
                guard let frame = await LumaVideoRenderer.previewFrame(for: clip) else { return }
                guard let self, let current = self.session else { return }
                let replacement = EditSession(image: frame,
                                              recipe: current.recipe,
                                              intensity: current.intensity,
                                              styleIdentifier: current.styleIdentifier,
                                              styleTitle: current.styleTitle)
                self.session = replacement
                self.install(AdjustmentsEditorContent(session: replacement, styleLibrary: self.styleLibrary))
            }
        }

        // Match a Style works here because the style library lives in the
        // shared App Group container.
        install(AdjustmentsEditorContent(session: session, styleLibrary: styleLibrary))
        logger.log("startContentEditing: editor installed, canRender=\(session.canRender, privacy: .public)")
    }

    /// Puts a SwiftUI view on screen. Every exit from `startContentEditing`
    /// goes through here — an extension that returns without installing
    /// anything shows the user a blank sheet with no way to tell whether it
    /// is loading, broken, or empty.
    private func install(_ content: some View) {
        hostingController?.willMove(toParent: nil)
        hostingController?.view.removeFromSuperview()
        hostingController?.removeFromParent()

        let host = UIHostingController(rootView: AnyView(content))
        host.view.backgroundColor = .systemBackground
        hostingController = host

        addChild(host)
        host.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(host.view)
        NSLayoutConstraint.activate([
            host.view.topAnchor.constraint(equalTo: view.topAnchor),
            host.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])
        host.didMove(toParent: self)
        view.layoutIfNeeded()
    }

    func finishContentEditing(completionHandler: @escaping (PHContentEditingOutput?) -> Void) {
        guard let input, let session else {
            completionHandler(nil)
            return
        }
        // Read the recipe on the main actor, then do the full-resolution
        // render off it — Photos gives the extension a real deadline here,
        // but blocking the main thread through a large render is what makes
        // the Done button feel stuck.
        let payload = session.payload

        // A clip is rendered frame by frame through the same recipe.
        if let clip = audiovisualAsset {
            let destination = PHContentEditingOutput(contentEditingInput: input)
            destination.adjustmentData = payload.adjustmentData()
            Task {
                do {
                    try await LumaVideoRenderer.export(asset: clip,
                                                       recipe: payload.effectiveRecipe,
                                                       to: destination.renderedContentURL)
                    LumaDiagnostics.log("extension: video rendered, handing back to Photos")
                    completionHandler(destination)
                } catch {
                    LumaDiagnostics.log("extension: video render failed — \(error.localizedDescription)")
                    completionHandler(nil)
                }
            }
            return
        }

        DispatchQueue.global(qos: .userInitiated).async {
            guard let base = LumaPhotoEditor.baseImage(for: input) else {
                LumaDiagnostics.log("extension: original image unreadable")
                completionHandler(nil)
                return
            }
            let output = PHContentEditingOutput(contentEditingInput: input)
            output.adjustmentData = payload.adjustmentData()
            let destination = output.renderedContentURL
            LumaDiagnostics.log("extension: finishing into \(destination.lastPathComponent), source type \(input.uniformTypeIdentifier ?? "unknown"), orientation \(input.fullSizeImageOrientation), base \(Int(base.extent.width))x\(Int(base.extent.height))")

            // Shares the app's save path, including the rotation back into
            // the original's stored layout — a second implementation here is
            // how the two would drift apart.
            let loaded = LoadedEdit(input: input, payload: nil, baseImage: base)
            guard let data = LumaPhotoEditor.renderedData(payload, using: loaded, destination: destination) else {
                LumaDiagnostics.log("extension: render produced no data")
                completionHandler(nil)
                return
            }
            do {
                try LumaPhotoEditor.write(data, to: destination)
                LumaDiagnostics.log("extension: wrote \(data.count) bytes, handing back to Photos")
                completionHandler(output)
            } catch {
                LumaDiagnostics.log("extension: write failed — \(error.localizedDescription)")
                completionHandler(nil)
            }
        }
    }

    /// Only warn about losing work when there is work to lose.
    var shouldShowCancelConfirmation: Bool {
        guard let session else { return false }
        let current = session.payload
        let opening = openingPayload
        return current.recipe != (opening?.recipe ?? .identity)
            || current.intensity != (opening?.intensity ?? 100)
    }

    func cancelContentEditing() {
        audiovisualAsset = nil
        input = nil
        session = nil
    }
}

/// Shown from the moment the extension's view loads, so a blank sheet can
/// only mean the extension itself never got that far.
private struct LoadingPlaceholder: View {
    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "camera.filters")
                .font(.system(size: 42))
                .foregroundStyle(.secondary)
            Text("Luma")
                .font(.title3.weight(.semibold))
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Opening this photo…").font(.footnote)
            }
            .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(UIColor.systemBackground))
    }
}
