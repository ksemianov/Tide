import Foundation
import CoreGraphics
import Metal

/// Call from a serial worker. The pipeline and scratch textures live across edits.
final class Engine {
    enum Failure: LocalizedError {
        case format, memory, metal, noSource
        var errorDescription: String? {
            switch self {
            case .format: return "Use a color photo and a grayscale mask of the same size."
            case .memory: return "There is not enough memory for this photo."
            case .metal: return "Metal could not process this photo."
            case .noSource: return "Leave more background around the object."
            }
        }
    }

    private let device: MTLDevice
    private let queue: MTLCommandQueue
    private var kernels = [String: MTLComputePipelineState]()
    private var scratch = [MTLTexture]()

    init() throws {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue(),
              let url = Bundle.main.url(forResource: "Match", withExtension: "metal")
        else { throw Failure.metal }
        self.device = device
        self.queue = queue
        let library = try device.makeLibrary(source: String(contentsOf: url, encoding: .utf8), options: nil)
        for name in ["reducePhoto", "reduceLevel", "initializeFill", "search", "vote", "compose"] {
            guard let function = library.makeFunction(name: name) else { throw Failure.metal }
            kernels[name] = try device.makeComputePipelineState(function: function)
        }
    }

    private func bounds(_ bytes: UnsafePointer<UInt8>, _ mask: CGImage) -> (Int, Int, Int, Int)? {
        var left = mask.width, right = -1, top = mask.height, bottom = -1
        for y in 0..<mask.height {
            let row = bytes.advanced(by: y * mask.bytesPerRow)
            var x = 0
            while x + 16 <= mask.width {
                if UnsafeRawPointer(row + x).loadUnaligned(as: SIMD16<UInt8>.self) != .zero {
                    left = min(left, x)
                    right = max(right, x + 15)
                    top = min(top, y)
                    bottom = y
                }
                x += 16
            }
            for i in x..<mask.width where row[i] != 0 {
                left = min(left, i)
                right = max(right, i)
                top = min(top, y)
                bottom = y
            }
        }
        return right < 0 ? nil : (left, top, right, bottom)
    }

    func erase(_ image: CGImage, mask: CGImage) throws -> CGImage {
        let w = image.width, h = image.height
        guard mask.width == w, mask.height == h, mask.bitsPerPixel == 8,
              image.bitsPerPixel == 32, image.bitsPerComponent == 8,
              let gray = mask.dataProvider?.data, let ink = CFDataGetBytePtr(gray),
              CFDataGetLength(gray) >= h * mask.bytesPerRow else { throw Failure.format }
        guard let (l, t, r, b) = bounds(ink, mask) else { return image }
        let span = max(r - l, b - t)
        let margin = min(1024, max(64, span * 2 / 3))
        let x = max(0, l - margin), y = max(0, t - margin)
        let width = min(w, r + margin + 1) - x, height = min(h, b + margin + 1) - y
        let size = image.bytesPerRow * h
        guard let data = image.dataProvider?.data, let pixels = CFDataGetBytePtr(data),
              CFDataGetLength(data) >= size, let color = image.colorSpace else { throw Failure.format }
        guard let output = device.makeBuffer(bytes: pixels, length: size),
              let stencil = device.makeBuffer(bytes: ink, length: mask.bytesPerRow * h),
              let failed = device.makeBuffer(length: 4),
              let command = queue.makeCommandBuffer(),
              let encoder = command.makeComputeCommandEncoder() else { throw Failure.memory }

        var slot = 0
        func texture(_ width: Int, _ height: Int, _ format: MTLPixelFormat = .rgba8Unorm) throws -> MTLTexture {
            defer { slot += 1 }
            if slot < scratch.count {
                let current = scratch[slot]
                if current.width == width && current.height == height && current.pixelFormat == format {
                    return current
                }
                scratch.removeSubrange(slot...)
            }
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: width,
                                                                       height: height, mipmapped: false)
            descriptor.storageMode = .private
            descriptor.usage = [.shaderRead, .shaderWrite]
            guard let tex = device.makeTexture(descriptor: descriptor) else { throw Failure.memory }
            scratch.append(tex)
            return tex
        }
        encoder.setBuffer(output, offset: 0, index: 0)
        encoder.setBuffer(stencil, offset: 0, index: 1)
        encoder.setBuffer(failed, offset: 0, index: 2)
        var params = SIMD8<UInt32>(UInt32(x), UInt32(y), UInt32(width), UInt32(height),
                                   UInt32(image.bytesPerRow / 4), UInt32(mask.bytesPerRow), 0, 0)
        func run(_ name: String, _ textures: [MTLTexture], _ width: Int, _ height: Int) {
            encoder.setComputePipelineState(kernels[name]!)
            encoder.setBytes(&params, length: 32, index: 3)
            for (index, tex) in textures.enumerated() { encoder.setTexture(tex, index: index) }
            encoder.dispatchThreads(MTLSize(width: width, height: height, depth: 1),
                                    threadsPerThreadgroup: MTLSize(width: 16, height: 8, depth: 1))
        }
        var levels = [MTLTexture]()
        var previous: MTLTexture?
        var a = (width + 1) / 2, d = (height + 1) / 2
        repeat {
            let raw = try texture(a, d)
            if let parent = levels.last { run("reduceLevel", [parent, raw], a, d) }
            else { run("reducePhoto", [raw], a, d) }
            levels.append(raw)
            a = (a + 1) / 2
            d = (d + 1) / 2
        } while min(a, d) >= 16 && (min(r - l, b - t) >> levels.count) > 24

        for raw in levels.reversed() {
            let u = raw.width, v = raw.height
            let fill = try texture(u, v)
            var field = try texture(u, v, .rgba16Float)
            var next = try texture(u, v, .rgba16Float)
            params[6] = previous == nil ? 1 : 0
            run("initializeFill", [raw, previous ?? raw, fill], u, v)
            let passes = previous == nil ? 10 : (raw === levels.first ? 3 : 5)
            for pass in 0..<passes {
                params[7] = UInt32(pass)
                run("search", [fill, pass == 0 ? previous ?? raw : field, next], u, v)
                swap(&field, &next)
                if pass + 1 < passes { run("vote", [raw, field, fill], u, v) }
            }
            previous = field
        }
        run("compose", [previous!], width, height)
        encoder.endEncoding()
        command.commit()
        command.waitUntilCompleted()
        guard command.status == .completed else { throw command.error ?? Failure.metal }
        guard failed.contents().load(as: UInt32.self) == 0 else { throw Failure.noSource }
        let retained = Unmanaged.passRetained(output as AnyObject)
        guard let provider = CGDataProvider(dataInfo: retained.toOpaque(), data: output.contents(), size: size,
                                            releaseData: { info, _, _ in
            Unmanaged<AnyObject>.fromOpaque(info!).release()
        }) else { retained.release(); throw Failure.memory }
        guard let result = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32,
                                   bytesPerRow: image.bytesPerRow, space: color, bitmapInfo: image.bitmapInfo,
                                   provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        else { throw Failure.format }
        return result
    }
}
