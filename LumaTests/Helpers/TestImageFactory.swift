//
//  TestImageFactory.swift
//  LumaTests
//
//  Test utility for creating programmatic test images
//

import UIKit

struct TestImageFactory {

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
