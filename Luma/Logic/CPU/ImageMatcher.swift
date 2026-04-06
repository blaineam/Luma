//
//  ImageMatcher.swift
//  Luma
//
//  Created by Blaine Miller on 1/26/25.
//


import UIKit
import Foundation

class ImageMatcher {
    
    /// Scales down and blurs an image to 32x32 pixels.
    private func preprocessImage(_ image: UIImage) -> UIImage? {
        let size = CGSize(width: 32, height: 32)
        UIGraphicsBeginImageContextWithOptions(size, false, 1)
        image.draw(in: CGRect(origin: .zero, size: size))
        let scaledImage = UIGraphicsGetImageFromCurrentImageContext()
        UIGraphicsEndImageContext()
        
        guard let scaledImage = scaledImage else { return nil }
        
        // Apply a slight blur for noise reduction
        let blurFilter = CIFilter(name: "CIGaussianBlur")
        blurFilter?.setValue(CIImage(image: scaledImage), forKey: kCIInputImageKey)
        blurFilter?.setValue(1.0, forKey: kCIInputRadiusKey)
        
        if let outputImage = blurFilter?.outputImage {
            let context = CIContext(options: nil)
            if let cgImage = context.createCGImage(outputImage, from: outputImage.extent) {
                return UIImage(cgImage: cgImage)
            }
        }
        return nil
    }

    /// Calculates similarity score using both pixel variance and histogram comparison
    private func compareImages(_ image1: UIImage, _ image2: UIImage) -> Float {
        guard let cgImage1 = image1.cgImage, let cgImage2 = image2.cgImage else { return 0.0 }
        
        let width = 32
        let height = 32
        let bytesPerPixel = 4
        let bytesPerRow = bytesPerPixel * width
        let bitsPerComponent = 8
        
        var buffer1 = [UInt8](repeating: 0, count: width * height * bytesPerPixel)
        var buffer2 = [UInt8](repeating: 0, count: width * height * bytesPerPixel)

        guard let context1 = CGContext(data: &buffer1, width: width, height: height, bitsPerComponent: bitsPerComponent, bytesPerRow: bytesPerRow, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let context2 = CGContext(data: &buffer2, width: width, height: height, bitsPerComponent: bitsPerComponent, bytesPerRow: bytesPerRow, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return 0.0 }
        
        context1.draw(cgImage1, in: CGRect(x: 0, y: 0, width: width, height: height))
        context2.draw(cgImage2, in: CGRect(x: 0, y: 0, width: width, height: height))
        
        // Calculate pixel variance
        var variance: Float = 0.0
        for i in stride(from: 0, to: buffer1.count, by: 4) {
            for j in 0..<3 {
                let diff = Float(buffer1[i + j]) - Float(buffer2[i + j])
                variance += diff * diff
            }
        }
        
        // Calculate histogram similarity for better color distribution matching
        var hist1 = Array(repeating: 0, count: 256 * 3)
        var hist2 = Array(repeating: 0, count: 256 * 3)
        
        for i in stride(from: 0, to: buffer1.count, by: 4) {
            for j in 0..<3 {
                hist1[j * 256 + Int(buffer1[i + j])] += 1
                hist2[j * 256 + Int(buffer2[i + j])] += 1
            }
        }
        
        // Calculate histogram intersection with realistic constraints
        var intersection: Float = 0.0
        var totalBins: Float = 0.0
        for i in 0..<(256 * 3) {
            intersection += Float(min(hist1[i], hist2[i]))
            totalBins += Float(max(hist1[i], hist2[i]))
        }
        
        // Use Jaccard similarity (intersection over union) for more realistic scoring
        let histogramSimilarity = totalBins > 0 ? intersection / totalBins : 0.0
        
        // Combine pixel variance and histogram similarity with more aggressive scaling
        let maxPossibleVariance = Float(3 * 255 * 255 * 1024)
        let normalizedVariance = variance / maxPossibleVariance
        
        // More aggressive exponential decay and realistic weighting
        let pixelSimilarity = exp(-8.0 * normalizedVariance)
        let combinedSimilarity = 0.5 * histogramSimilarity + 0.5 * pixelSimilarity
        
        // Apply realistic maximum cap - even identical photos rarely get perfect scores due to compression/noise
        let realisticScore = combinedSimilarity * 95.0  // Cap at 95% instead of 100%
        
        // Add small random variation to prevent identical scores
        let variation = Float.random(in: -2.0...0.0)  // Subtract 0-2% randomly
        
        return max(min(realisticScore + variation, 95.0), 0)
    }

    func findBestMatch(editImage: UIImage, styleImages: [String:UIImage]) -> (String?, UIImage?, Float) {
        guard !styleImages.isEmpty, let preprocessedEdit = preprocessImage(editImage) else {
            return (nil, nil, 0.0)
        }
        
        var bestMatch: (String?, UIImage?, Float) = (nil, nil, 0.0)
        
        for index in styleImages.keys {
            
            if let image = styleImages[index], let preprocessedImage = preprocessImage(image) {
                let score = compareImages(preprocessedEdit, preprocessedImage)
                if score > bestMatch.2 {
                    bestMatch = (index, image, score)
                }
            }
        }
        
        return bestMatch
    }
    func findMatches(editImage: UIImage, styleImages: [String:UIImage]) -> [(String, UIImage, Float)] {
        guard !styleImages.isEmpty, let preprocessedEdit = preprocessImage(editImage) else {
            return []
        }
        
        var bestMatches: [(String, UIImage, Float)] = []
        
        for index in styleImages.keys {
            if let image = styleImages[index], let preprocessedImage = preprocessImage(image) {
                let score = compareImages(preprocessedEdit, preprocessedImage)
                bestMatches.append((index, image, score))
            }
        }
        
        return bestMatches.sorted { $0.2 > $1.2 }
    }
    
    
}


extension UIImage {
    func scaleImage(toWidth width: CGFloat) -> UIImage? {
        let oldWidth = self.size.width
        let scaleFactor = width / oldWidth

        let newHeight = self.size.height * scaleFactor
        let newWidth = oldWidth * scaleFactor

        UIGraphicsBeginImageContext(CGSize(width: newWidth, height: newHeight))
        self.draw(in: CGRect(x: 0, y: 0, width: newWidth, height: newHeight))

        let newImage = UIGraphicsGetImageFromCurrentImageContext()
        UIGraphicsEndImageContext()

        return newImage
    }
}
