import UIKit

enum Benchmark {
    static let directory = URL.documentsDirectory.appending(path: "Results")
    static func run() {
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let engine = try Engine()
            for name in ["beach", "street", "park"] {
                try autoreleasepool { try measure(engine, name) }
            }
            try "complete".write(to: directory.appending(path: "status"), atomically: true, encoding: .utf8)
        } catch {
            try? String(describing: error).write(to: directory.appending(path: "status"), atomically: true, encoding: .utf8)
        }
    }

    static func measure(_ engine: Engine, _ name: String) throws {
        let base = URL.documentsDirectory.appending(path: "Cases")
        let image = try decode(Data(contentsOf: base.appending(path: name + ".jpg")))
        guard let mask = UIImage(contentsOfFile: base.appending(path: name + ".png").path)?.cgImage,
              mask.bitsPerPixel == 8, mask.width == image.width, mask.height == image.height
        else { throw Engine.Failure.format }
        var times = [Double]()
        var last: CGImage?
        for iteration in -5..<50 {
            try autoreleasepool {
                let start = DispatchTime.now().uptimeNanoseconds
                let output = try engine.erase(image, mask: mask)
                let end = DispatchTime.now().uptimeNanoseconds
                if iteration >= 0 { times.append(Double(end - start) / 1e6) }
                if iteration == 49 { last = output }
            }
        }
        guard let result = last, result.width == image.width, result.height == image.height,
              let original = image.dataProvider?.data, let edited = result.dataProvider?.data,
              let hole = mask.dataProvider?.data else { throw Engine.Failure.format }
        let a = CFDataGetBytePtr(original)!, b = CFDataGetBytePtr(edited)!, m = CFDataGetBytePtr(hole)!
        var outside = 0, inside = 0
        for y in 0..<image.height {
            let row = UnsafeRawPointer(a + y * image.bytesPerRow).assumingMemoryBound(to: UInt32.self)
            let other = UnsafeRawPointer(b + y * result.bytesPerRow).assumingMemoryBound(to: UInt32.self)
            for x in 0..<image.width where row[x] != other[x] {
                if m[y * mask.bytesPerRow + x] == 0 { outside += 1 } else { inside += 1 }
            }
        }
        let sorted = times.sorted()
        let stats: [String: Any] = ["milliseconds": times, "p50": (sorted[24]+sorted[25])/2,
            "p95": sorted[47], "changedOutside": outside, "changedInside": inside,
            "width": image.width, "height": image.height, "warmups": 5,
            "os": ProcessInfo.processInfo.operatingSystemVersionString]
        try JSONSerialization.data(withJSONObject: stats, options: [.prettyPrinted, .sortedKeys])
            .write(to: directory.appending(path: name + ".json"))
        for (suffix, img) in [("-source", image), ("", result)] {
            guard let data = UIImage(cgImage: img).pngData() else { throw CocoaError(.fileWriteUnknown) }
            try data.write(to: directory.appending(path: name + suffix + ".png"))
        }
    }
}
