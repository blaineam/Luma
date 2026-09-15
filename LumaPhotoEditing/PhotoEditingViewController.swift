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
import PhotosUI
import os

private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "com.blainemiller.Luma.PhotoEditing",
                            category: "PhotoEditing")

final class PhotoEditingViewController: UIViewController, PHContentEditingController {

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
    }


    private var input: PHContentEditingInput?
    private var session: EditSession?
    private var hostingController: UIHostingController<AnyView>?
    /// The recipe the extension opened with, so cancel-confirmation can tell
    /// "nothing touched" from "edited and not saved".
    private var openingPayload: LumaEditPayload?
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

        let displayImage = contentEditingInput.displaySizeImage ?? placeholderImage
        let session = EditSession(image: displayImage,
                                  recipe: payload?.recipe ?? .identity,
                                  intensity: payload?.intensity ?? 100,
                                  styleIdentifier: payload?.styleIdentifier,
                                  styleTitle: payload?.styleTitle)
        self.session = session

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

        DispatchQueue.global(qos: .userInitiated).async {
            guard let base = LumaPhotoEditor.baseImage(for: input) else {
                logger.error("Original image unreadable at finish")
                completionHandler(nil)
                return
            }
            let output = PHContentEditingOutput(contentEditingInput: input)
            output.adjustmentData = payload.adjustmentData()

            let preferHEIF = input.uniformTypeIdentifier.map { $0.contains("heic") || $0.contains("heif") } ?? false
            // A fresh mask cache: the full-resolution render works on a
            // different pixel buffer than the preview, so Vision has to look
            // at this one.
            guard let data = LumaRenderer.shared.imageData(payload.effectiveRecipe,
                                                           from: base,
                                                           preferHEIF: preferHEIF,
                                                           masks: MaskCache()) else {
                logger.error("Render failed at finish")
                completionHandler(nil)
                return
            }
            do {
                try data.write(to: output.renderedContentURL, options: .atomic)
                completionHandler(output)
            } catch {
                logger.error("Could not write the rendered photo: \(error.localizedDescription, privacy: .public)")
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
        input = nil
        session = nil
    }
}
