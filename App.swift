import UIKit
import Photos

func decode(_ data: Data) throws -> CGImage {
    guard let source = CGImageSourceCreateWithData(data as CFData, nil),
          let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
          let w = props[kCGImagePropertyPixelWidth] as? Int,
          let h = props[kCGImagePropertyPixelHeight] as? Int,
          let input = CGImageSourceCreateThumbnailAtIndex(source, 0, [
              kCGImageSourceCreateThumbnailFromImageAlways: true,
              kCGImageSourceCreateThumbnailWithTransform: true,
              kCGImageSourceThumbnailMaxPixelSize: max(w,h)
          ] as CFDictionary),
          let context = CGContext(data: nil, width: input.width, height: input.height,
              bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
              bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue)
    else { throw CocoaError(.fileReadCorruptFile) }
    context.draw(input, in: CGRect(x: 0, y: 0, width: input.width, height: input.height))
    guard let image = context.makeImage() else { throw CocoaError(.fileReadCorruptFile) }
    return image
}

@main
final class App: UIResponder, UIApplicationDelegate {
    var window: UIWindow?

    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        let window = UIWindow(frame: UIScreen.main.bounds)
        self.window = window
        let editor = Editor()
        window.rootViewController = editor
        window.makeKeyAndVisible()
        if CommandLine.arguments.contains("-benchmark") {
            application.isIdleTimerDisabled = true
            DispatchQueue.global(qos: .userInitiated).async {
                Benchmark.run()
                DispatchQueue.main.async { application.isIdleTimerDisabled = false }
            }
        } else if CommandLine.arguments.contains("-seedPhoto") {
            let url = URL.documentsDirectory.appending(path: "Cases/beach.jpg")
            Task {
                guard await PHPhotoLibrary.requestAuthorization(for: .addOnly) == .authorized else { return }
                if !UserDefaults.standard.bool(forKey: "seeded") {
                    do {
                        try await PHPhotoLibrary.shared().performChanges {
                            let request = PHAssetCreationRequest.forAsset()
                            request.addResource(with: .photo, fileURL: url, options: nil)
                            request.creationDate = Date()
                        }
                        UserDefaults.standard.set(true, forKey: "seeded")
                    } catch { return }
                }
                let label = UILabel(frame: CGRect(x: 10, y: 80, width: 200, height: 30))
                label.text = "Fixture ready"
                editor.view.addSubview(label)
            }
        }
        return true
    }
}
