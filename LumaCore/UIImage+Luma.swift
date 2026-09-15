//
//  UIImage+Luma.swift
//  Luma
//
//  Image helpers shared by the app and the Photos editing extension.
//

import UIKit

extension UIImage {
    /// Returns an image whose pixels are already in reading order, with
    /// `imageOrientation == .up`.
    ///
    /// Core Image and raw bitmap contexts both ignore `imageOrientation`, so
    /// anything that reads pixels directly has to bake the rotation in first
    /// or a portrait photo comes out sideways.
    func fixOrientation() -> UIImage {
        if imageOrientation == .up {
            return self
        }

        let format = UIGraphicsImageRendererFormat()
        format.scale = self.scale

        let renderer = UIGraphicsImageRenderer(bounds: CGRect(origin: .zero, size: self.size), format: format)

        return renderer.image { _ in
            self.draw(in: CGRect(origin: .zero, size: self.size))
        }
    }
}
