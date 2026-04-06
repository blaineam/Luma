//
//  ColorMatchFilter.swift
//  Luma
//
//  Created by Blaine Miller on 1/26/25.
//


import UIKit
import Metal
import MetalPerformanceShaders
import CoreGraphics
import os

private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "com.blainemiller.Luma", category: "ColorMatchFilter")

/// Metal-compatible structure that mirrors the Metal shader ColorGradingParams
private struct MetalColorGradingParams {
    let exposure: Float
    let highlights: Float
    let shadows: Float
    let temperature: Float
    let tint: Float
    let blacks: Float
    let whites: Float
    let contrast: Float
    let saturation: Float
    let vibrance: Float
    let shadowTint: SIMD3<Float>
    let midtoneTint: SIMD3<Float>
    let highlightTint: SIMD3<Float>
}

class ColorMatchFilter {
    private let device: MTLDevice
    private let commandQueue: MTLCommandQueue
    private let pipelineState: MTLComputePipelineState
    private let advancedPipelineState: MTLComputePipelineState
    
    init?() {
        // 1) Get the default device and command queue
        guard let d = MTLCreateSystemDefaultDevice(),
              let cq = d.makeCommandQueue() else {
            return nil
        }
        self.device = d
        self.commandQueue = cq
        
        // 2) Load our default library
        guard let library = device.makeDefaultLibrary() else {
            return nil
        }
        
        // 3) Create pipelines for both basic and advanced color matching
        guard let basicFunction = library.makeFunction(name: "colorMatchShader"),
              let advancedFunction = library.makeFunction(name: "advancedColorGradingShader") else {
            return nil
        }
        
        do {
            self.pipelineState = try device.makeComputePipelineState(function: basicFunction)
            self.advancedPipelineState = try device.makeComputePipelineState(function: advancedFunction)
        } catch {
            logger.error("Failed to create pipeline state: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }
    

    static func getMaxImageWidth() -> Int {
       guard let device = MTLCreateSystemDefaultDevice() else { return 8192 }
       
       // According to the Metal Feature Set Tables there are only two supported maximum resolutions
       // 16384px for macs and the latest iOS devices
       // 8192px for the older iOS devices
       // Older Apple devices used to be limited to 4,096, 2,048 or even 1,024, but are no longer supported
       // https://developer.apple.com/metal/Metal-Feature-Set-Tables.pdf
       
        if device.supportsFamily(MTLGPUFamily.mac2) ||
          device.supportsFamily(MTLGPUFamily.apple3) {
          return 16384
       }
       
       return 8192
    }
    
    /// Advanced color matching that generates compatible parameters for other photo editing software
    func advancedColorMatch(style: UIImage, edit: UIImage) -> (image: UIImage?, parameters: ColorGradingParameters?) {
        // First analyze the images to get color grading parameters
        let parameters = ColorGradingAnalyzer.analyzeColorGrading(referenceImage: style, targetImage: edit)
        
        // Then apply the advanced color grading
        guard let processedImage = applyColorGrading(to: edit, with: parameters) else {
            return (nil, nil)
        }
        
        return (processedImage, parameters)
    }
    
    /// Applies color grading parameters using the advanced Metal shader
    func applyColorGrading(to image: UIImage, with parameters: ColorGradingParameters) -> UIImage? {
        if let cg = image.cgImage, cg.width > ColorMatchFilter.getMaxImageWidth() || cg.height >= ColorMatchFilter.getMaxImageWidth() {
            return nil
        }
        
        guard let inputTexture = texture(from: image.fixOrientation(), device: device),
              let commandBuffer = commandQueue.makeCommandBuffer()
        else {
            return nil
        }
        
        // Create output texture
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: inputTexture.pixelFormat,
            width: inputTexture.width,
            height: inputTexture.height,
            mipmapped: false
        ).configuredForShaderWrite(device: device)
        descriptor.storageMode = .shared
        guard let outputTexture = device.makeTexture(descriptor: descriptor) else {
            return nil
        }
        
        // Encode the advanced color grading shader
        guard let commandEncoder = commandBuffer.makeComputeCommandEncoder() else {
            return nil
        }
        
        commandEncoder.setComputePipelineState(advancedPipelineState)
        commandEncoder.setTexture(inputTexture, index: 0)
        commandEncoder.setTexture(outputTexture, index: 1)
        
        // Convert ColorGradingParameters to Metal-compatible struct
        var metalParams = MetalColorGradingParams(
            exposure: parameters.exposure,
            highlights: parameters.highlights,
            shadows: parameters.shadows,
            temperature: parameters.temperature,
            tint: parameters.tint,
            blacks: parameters.blacks,
            whites: parameters.whites,
            contrast: parameters.contrast,
            saturation: parameters.saturation,
            vibrance: parameters.vibrance,
            shadowTint: parameters.shadowTint,
            midtoneTint: parameters.midtoneTint,
            highlightTint: parameters.highlightTint
        )
        
        let paramsSize = MemoryLayout<MetalColorGradingParams>.size
        let paramsBuffer = device.makeBuffer(bytes: &metalParams, length: paramsSize, options: [])
        commandEncoder.setBuffer(paramsBuffer, offset: 0, index: 0)
        
        // Dispatch threads
        let width = advancedPipelineState.threadExecutionWidth
        let height = advancedPipelineState.maxTotalThreadsPerThreadgroup / width
        let threadsPerGroup = MTLSizeMake(width, height, 1)
        let threadsPerGrid = MTLSizeMake(inputTexture.width, inputTexture.height, 1)
        
        commandEncoder.dispatchThreads(threadsPerGrid, threadsPerThreadgroup: threadsPerGroup)
        commandEncoder.endEncoding()
        
        commandBuffer.commit()
        commandBuffer.waitUntilCompleted()
        
        return uiImage(from: outputTexture)
    }

    /// Matches the color of `edit` image to `style`, returning a new UIImage
    func matchColor(style: UIImage, edit: UIImage) -> UIImage? {
        // 1) Convert both images to MTLTextures
        //return edit.fixOrientation()
        
        if let cg = edit.cgImage, cg.width > ColorMatchFilter.getMaxImageWidth() || cg.height >= ColorMatchFilter.getMaxImageWidth() {
            return nil
        }
        
        guard let refTexture = texture(from: style, device: device),
              let tgtTexture = texture(from: edit.fixOrientation(),   device: device),
              let commandBuffer = commandQueue.makeCommandBuffer()
        else {
            return nil
        }
        
        // 2) Compute the mean & variance for both
        guard var refStats = computeMeanVariance(texture: refTexture,
                                                 device: device,
                                                 commandQueue: commandQueue),
              var tgtStats = computeMeanVariance(texture: tgtTexture,
                                                 device: device,
                                                 commandQueue: commandQueue)
        else {
            return nil
        }
        
        // 3) Encode our custom colorMatchShader
        guard let commandEncoder = commandBuffer.makeComputeCommandEncoder() else {
            return nil
        }
        
        commandEncoder.setComputePipelineState(pipelineState)
        
        // Input = tgtTexture, output = same texture (in-place modification).
        // Alternatively, create a separate output texture if desired.
        commandEncoder.setTexture(tgtTexture, index: 0) // read
        commandEncoder.setTexture(tgtTexture, index: 1) // write
        
        // We pass 4 buffers for refMean, refVar, tgtMean, tgtVar
        // Each is a float4. We'll create small MTLBuffers for them:
        let float4Size = MemoryLayout<SIMD4<Float>>.size
        
        let refMeanBuf = device.makeBuffer(bytes: &refStats.mean,
                                           length: float4Size,
                                           options: [])
        let refVarBuf  = device.makeBuffer(bytes: &refStats.variance,
                                           length: float4Size,
                                           options: [])
        let tgtMeanBuf = device.makeBuffer(bytes: &tgtStats.mean,
                                           length: float4Size,
                                           options: [])
        let tgtVarBuf  = device.makeBuffer(bytes: &tgtStats.variance,
                                           length: float4Size,
                                           options: [])
        
        commandEncoder.setBuffer(refMeanBuf, offset: 0, index: 0)
        commandEncoder.setBuffer(refVarBuf,  offset: 0, index: 1)
        commandEncoder.setBuffer(tgtMeanBuf, offset: 0, index: 2)
        commandEncoder.setBuffer(tgtVarBuf,  offset: 0, index: 3)
        
        // 4) Dispatch threads
        let width  = pipelineState.threadExecutionWidth
        let height = pipelineState.maxTotalThreadsPerThreadgroup / width
        
        let threadsPerGroup = MTLSizeMake(width, height, 1)
        let threadsPerGrid  = MTLSizeMake(tgtTexture.width, tgtTexture.height, 1)
        
        commandEncoder.dispatchThreads(threadsPerGrid,
                                       threadsPerThreadgroup: threadsPerGroup)
        
        commandEncoder.endEncoding()
        
        // 5) Commit and wait
        commandBuffer.commit()
        commandBuffer.waitUntilCompleted()
        
        // 6) Convert the result texture back to a UIImage
        return uiImage(from: tgtTexture)
    }
    
    /// Alpha-blends an `overlay` image over a `base` image at the given intensity (0.0 - 100.0).
    ///
    /// - Parameters:
    ///   - base: Base UIImage (e.g. the original edit).
    ///   - overlay: Color-matched UIImage to be blended on top.
    ///   - intensity: Blend intensity from 0.0 to 100.0
    /// - Returns: A new UIImage with the overlay blended at the given intensity.
    public func blendImages(base: UIImage,
                            overlay: UIImage,
                            intensity: Float) -> UIImage? {
        
        
        if let cg = base.cgImage, cg.width > ColorMatchFilter.getMaxImageWidth() || cg.height >= ColorMatchFilter.getMaxImageWidth() {
            return nil
        }
        
        let alpha = max(0.0, min(intensity, 100.0)) / 100.0
        //autoreleasepool {
            guard let commandBuffer = commandQueue.makeCommandBuffer() else {
                return nil
            }
            commandBuffer.label = "BlendCommandBuffer"
            
            // 1. Create MTLTextures for base and overlay
        guard let baseTexture = texture(from: base.fixOrientation(), device: device),
              let overlayTexture = texture(from: overlay.fixOrientation(), device: device) else {
                return nil
            }
            
            // 2. Prepare output texture
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: baseTexture.pixelFormat,
                width: baseTexture.width,
                height: baseTexture.height,
                mipmapped: false
            ).configuredForShaderWrite(device: device)
            descriptor.storageMode = .shared
            guard let outputTexture = device.makeTexture(descriptor: descriptor) else {
                return nil
            }
            
            // 3. Use MPSImageAdd to do alpha blending:
            //    out = base * (1 - alpha) + overlay * alpha
            let add = MPSImageAdd(device: device)
            add.primaryScale = 1 - alpha
            add.secondaryScale = alpha
            add.bias = 0.0
            
            add.encode(commandBuffer: commandBuffer,
                       primaryTexture: baseTexture,
                       secondaryTexture: overlayTexture,
                       destinationTexture: outputTexture)
            
            commandBuffer.commit()
            commandBuffer.waitUntilCompleted()
            
            // 4. Convert output texture to UIImage
            return uiImage(from: outputTexture)
        //}
    }
    
    /// Holds mean & variance for RGBA channels
    struct ChannelStats {
        var mean: SIMD4<Float>  // (r, g, b, a)
        var variance: SIMD4<Float>  // (r, g, b, a)
    }
    
    /// Computes mean & variance for a given texture using MPS
    func computeMeanVariance(texture: MTLTexture,
                             device: MTLDevice,
                             commandQueue: MTLCommandQueue) -> ChannelStats? {
        
        guard let commandBuffer = commandQueue.makeCommandBuffer() else {
            return nil
        }
        
        let meanVarKernel = MPSImageStatisticsMeanAndVariance(device: device)
        
        // Create a 2x1 RGBA32Float texture.
        //  => Pixel[0] = [meanR, meanG, meanB, meanA]
        //     Pixel[1] = [varR, varG, varB, varA]
        let descriptor = MTLTextureDescriptor()
        descriptor.pixelFormat = .rgba32Float
        descriptor.width = 2   // 2 pixels wide
        descriptor.height = 1  // 1 pixel tall
        descriptor.usage = [.shaderWrite, .shaderRead]
        
        guard let statsTexture = device.makeTexture(descriptor: descriptor) else {
            return nil
        }
        
        // Encode the kernel with sourceTexture and statsTexture
        meanVarKernel.encode(commandBuffer: commandBuffer,
                             sourceTexture: texture,
                             destinationTexture: statsTexture)
        
        commandBuffer.commit()
        commandBuffer.waitUntilCompleted()
        
        // Read back the 8 floats:
        //  result[0..3] = means, result[4..7] = variances
        var result = [Float](repeating: 0, count: 8)
        let bytesPerRow = 2 /*width*/ * 4 /*floats-per-pixel*/ * MemoryLayout<Float>.size
        let region = MTLRegionMake2D(0, 0, 2, 1)
        statsTexture.getBytes(&result,
                              bytesPerRow: bytesPerRow,
                              from: region,
                              mipmapLevel: 0)
        
        let mean = SIMD4<Float>(result[0], result[1], result[2], result[3])
        let var_ = SIMD4<Float>(result[4], result[5], result[6], result[7])
        
        let stats = ChannelStats(mean: mean, variance: var_)
        return stats
    }
    
    
    /// Utility to create a MTLTexture from a UIImage
    func texture(from image: UIImage, device: MTLDevice) -> MTLTexture? {
        guard let cgImage = image.cgImage else { return nil }
        
        let width = cgImage.width
        let height = cgImage.height
        
        let descriptor = MTLTextureDescriptor()
        descriptor.pixelFormat = .rgba8Unorm
        descriptor.width = width
        descriptor.height = height
        descriptor.usage = [.shaderRead, .shaderWrite]
        
        guard let texture = device.makeTexture(descriptor: descriptor) else {
            return nil
        }
        
        // Create a CoreGraphics context and draw the image into the texture
        let bytesPerPixel = 4
        let bytesPerRow = bytesPerPixel * width
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        var rawData = [UInt8](repeating: 0, count: Int(height * width * bytesPerPixel))
        
        guard let context = CGContext(data: &rawData,
                                      width: width,
                                      height: height,
                                      bitsPerComponent: 8,
                                      bytesPerRow: bytesPerRow,
                                      space: colorSpace,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else {
            return nil
        }
        
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
        
        texture.replace(
            region: MTLRegionMake2D(0, 0, width, height),
            mipmapLevel: 0,
            withBytes: &rawData,
            bytesPerRow: bytesPerRow
        )
        
        return texture
    }
    
    /// Utility to create a UIImage from a MTLTexture
    func uiImage(from texture: MTLTexture) -> UIImage? {
        let width = texture.width
        let height = texture.height
        let bytesPerPixel = 4
        let bytesPerRow = bytesPerPixel * width
        let count = width * height * bytesPerPixel
        
        var rawData = [UInt8](repeating: 0, count: count)
        let region = MTLRegionMake2D(0, 0, width, height)
        
        texture.getBytes(&rawData,
                         bytesPerRow: bytesPerRow,
                         from: region,
                         mipmapLevel: 0)
        
        guard let context = CGContext(data: &rawData,
                                      width: width,
                                      height: height,
                                      bitsPerComponent: 8,
                                      bytesPerRow: bytesPerRow,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let cgImage = context.makeImage()
        else {
            return nil
        }
        return UIImage(cgImage: cgImage)
    }
    
}

extension UIImage {
    func fixOrientation() -> UIImage {
        if imageOrientation == .up {
            return self
        }
        
        let format = UIGraphicsImageRendererFormat()
        format.scale = self.scale
        
        let renderer = UIGraphicsImageRenderer(bounds: CGRect(origin: .zero, size: self.size), format: format)
        
        let result = renderer.image { _ in
            self.draw(in: CGRect(origin: .zero, size: self.size))
        }
        
        return result
    }
}

// MARK: - MTLTextureDescriptor Helper
fileprivate extension MTLTextureDescriptor {
    func configuredForShaderWrite(device: MTLDevice) -> MTLTextureDescriptor {
        usage = [.shaderRead, .shaderWrite]
        storageMode = .shared
        return self
    }
}
