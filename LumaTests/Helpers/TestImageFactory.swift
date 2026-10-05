//
//  TestImageFactory.swift
//  LumaTests
//
//  Test utility for creating programmatic test images
//

import UIKit
import ImageIO
import UniformTypeIdentifiers

struct TestImageFactory {

    /// Encodes `image` with an EXIF orientation tag (1–8, TIFF/EXIF numbering)
    /// into the given container format. Returns nil when the encoder for that
    /// format is unavailable (e.g. HEIC on some simulators).
    static func encodedData(
        image: UIImage,
        type: UTType,
        exifOrientation: CGImagePropertyOrientation = .up
    ) -> Data? {
        guard let cgImage = image.cgImage else { return nil }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            data, type.identifier as CFString, 1, nil
        ) else { return nil }
        let properties: [CFString: Any] = [
            kCGImagePropertyOrientation: exifOrientation.rawValue
        ]
        CGImageDestinationAddImage(destination, cgImage, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }

    /// Creates a solid color test image
    static func createSolidColorImage(color: UIColor, size: CGSize = CGSize(width: 100, height: 100)) -> UIImage {
        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.image { context in
            color.setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }
    }

    /// Creates a gradient test image
    static func createGradientImage(
        startColor: UIColor,
        endColor: UIColor,
        size: CGSize = CGSize(width: 100, height: 100)
    ) -> UIImage {
        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.image { context in
            let colors = [startColor.cgColor, endColor.cgColor]
            let colorSpace = CGColorSpaceCreateDeviceRGB()
            let colorLocations: [CGFloat] = [0.0, 1.0]

            guard let gradient = CGGradient(
                colorsSpace: colorSpace,
                colors: colors as CFArray,
                locations: colorLocations
            ) else { return }

            context.cgContext.drawLinearGradient(
                gradient,
                start: .zero,
                end: CGPoint(x: size.width, y: size.height),
                options: []
            )
        }
    }

    /// A left-to-right gradient whose point size *is* its pixel size
    /// (scale 1), for tests that assert on exact pixel dimensions. The other
    /// factories draw at the screen's scale, so a 300-point image is 900
    /// pixels wide on a 3x simulator and 600 on a 2x Mac.
    static func pixelGradient(width: Int, height: Int,
                              from startColor: UIColor = UIColor(white: 0.3, alpha: 1),
                              to endColor: UIColor = UIColor(white: 0.6, alpha: 1)) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let size = CGSize(width: width, height: height)
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            guard let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                            colors: [startColor.cgColor, endColor.cgColor] as CFArray,
                                            locations: [0, 1]) else { return }
            context.cgContext.drawLinearGradient(gradient, start: .zero,
                                                 end: CGPoint(x: size.width, y: 0), options: [])
        }
    }

    /// Creates a test image with multiple colored quadrants
    static func createMultiColorImage(size: CGSize = CGSize(width: 100, height: 100)) -> UIImage {
        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.image { context in
            let halfWidth = size.width / 2
            let halfHeight = size.height / 2

            // Top-left: Red
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: halfWidth, height: halfHeight))

            // Top-right: Green
            UIColor.green.setFill()
            context.fill(CGRect(x: halfWidth, y: 0, width: halfWidth, height: halfHeight))

            // Bottom-left: Blue
            UIColor.blue.setFill()
            context.fill(CGRect(x: 0, y: halfHeight, width: halfWidth, height: halfHeight))

            // Bottom-right: Yellow
            UIColor.yellow.setFill()
            context.fill(CGRect(x: halfWidth, y: halfHeight, width: halfWidth, height: halfHeight))
        }
    }

    /// Creates a grayscale test image
    static func createGrayscaleImage(brightness: CGFloat = 0.5, size: CGSize = CGSize(width: 100, height: 100)) -> UIImage {
        let color = UIColor(white: brightness, alpha: 1.0)
        return createSolidColorImage(color: color, size: size)
    }
}
