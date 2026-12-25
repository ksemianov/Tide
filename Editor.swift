import CoreGraphics
import Foundation

// Store paths in source pixels. The first bitmap row is the top of the photo.
struct BrushStroke {
    let width: CGFloat
    let path = CGMutablePath()

    init(width: CGFloat, start: CGPoint) {
        self.width = width
        path.move(to: start)
        path.addLine(to: CGPoint(x: start.x + 0.01, y: start.y))
    }

    static func mask(_ strokes: [BrushStroke], width: Int, height: Int) -> CGImage? {
        guard let context = CGContext(data: nil, width: width, height: height,
                                      bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)
        else { return nil }
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 1, y: -1)
        context.clear(CGRect(x: 0, y: 0, width: width, height: height))
        context.setShouldAntialias(false)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        context.setStrokeColor(gray: 1, alpha: 1)
        for stroke in strokes {
            context.setLineWidth(stroke.width)
            context.addPath(stroke.path)
            context.strokePath()
        }
        return context.makeImage()
    }
}

#if os(iOS)
import UIKit
import PhotosUI
import UniformTypeIdentifiers
import Photos

private final class Canvas: UIImageView {
    let ink = CALayer()
    var diameter: CGFloat = 24
    var onChange: (() -> Void)?
    private(set) var strokes = [BrushStroke]()
    private var active: UITouch?

    override init(frame: CGRect) {
        super.init(frame: frame)
        clipsToBounds = true
        isUserInteractionEnabled = true
        isMultipleTouchEnabled = true
        ink.opacity = 0.55
        ink.anchorPoint = .zero
        layer.addSublayer(ink)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let image, image.size.width > 0 else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        ink.bounds = CGRect(origin: .zero, size: image.size)
        let scale = bounds.width / image.size.width
        ink.setAffineTransform(CGAffineTransform(scaleX: scale, y: scale))
        CATransaction.commit()
    }

    private func point(_ touch: UITouch) -> CGPoint {
        let p = touch.location(in: self)
        let scale = ink.bounds.width / bounds.width
        return CGPoint(x: p.x * scale, y: p.y * scale)
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard event?.allTouches?.count == 1, let touch = touches.first, !ink.isHidden else {
            if active != nil { undo() }
            return
        }
        active = touch
        let stroke = BrushStroke(width: diameter * ink.bounds.width / frame.width, start: point(touch))
        strokes.append(stroke)
        let line = CAShapeLayer()
        line.lineWidth = stroke.width
        line.lineJoin = .round
        line.lineCap = .round
        line.strokeColor = UIColor.systemPink.cgColor
        line.fillColor = nil
        line.path = stroke.path
        ink.addSublayer(line)
        onChange?()
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let active, touches.contains(active), let stroke = strokes.last else { return }
        for sample in event?.coalescedTouches(for: active) ?? [active] {
            stroke.path.addLine(to: point(sample))
        }
        (ink.sublayers?.last as? CAShapeLayer)?.path = stroke.path
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        touchesMoved(touches, with: event)
        active = nil
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        if active != nil { undo() }
    }

    func undo() {
        active = nil
        guard !strokes.isEmpty else { return }
        strokes.removeLast()
        ink.sublayers?.last?.removeFromSuperlayer()
        onChange?()
    }

    func clear() {
        active = nil
        strokes.removeAll()
        ink.sublayers = nil
        onChange?()
    }
}

private actor Renderer {
    private lazy var engine = Result { try Engine() }

    func render(_ original: CGImage, strokes: [BrushStroke]) throws -> CGImage {
        guard let mask = BrushStroke.mask(strokes, width: original.width, height: original.height)
        else { throw CocoaError(.fileReadTooLarge) }
        return try engine.get().erase(original, mask: mask)
    }
}

final class Editor: UIViewController, UIScrollViewDelegate, PHPickerViewControllerDelegate {
    private let renderer = Renderer()
    private let empty = UIButton()
    private let scroll = UIScrollView()
    private let canvas = Canvas(frame: .zero)
    private let status = UILabel()
    private let slider = UISlider()
    private let tools = UIStackView()
    private let actions = UIStackView()
    private let spinner = UIActivityIndicatorView(style: .large)
    private let titleLabel = UILabel()
    private let pick = UIButton()
    private let undo = UIButton()
    private let clear = UIButton()
    private let erase = UIButton()
    private let save = UIButton()
    private let compare = UIButton()
    private let edit = UIButton()
    private var original: CGImage?
    private var result: CGImage?
    private var lastBounds = CGSize.zero
    private var saved = false
    private let accent = UIColor(red: 0.53, green: 0.94, blue: 0.79, alpha: 1)

    override func viewDidLoad() {
        super.viewDidLoad()
        overrideUserInterfaceStyle = .dark
        view.backgroundColor = UIColor(white: 0.065, alpha: 1)
        view.tintColor = accent

        func button(_ button: UIButton, _ id: String, _ text: String, _ icon: String,
                    _ action: Selector, primary: Bool = false) {
            var config: UIButton.Configuration = primary ? .filled() : .tinted()
            config.title = text
            config.image = UIImage(systemName: icon)
            config.imagePadding = 7
            config.cornerStyle = .capsule
            config.baseForegroundColor = primary ? .black : accent
            config.baseBackgroundColor = accent
            button.configuration = config
            button.accessibilityIdentifier = id
            button.addTarget(self, action: action, for: .touchUpInside)
            let height = button.heightAnchor.constraint(greaterThanOrEqualToConstant: 46)
            height.priority = .defaultHigh
            height.isActive = true
        }
        button(pick, "pick", "Choose Photo", "photo.on.rectangle", #selector(choose))
        button(undo, "undo", "", "arrow.uturn.backward", #selector(revert))
        button(clear, "clear", "Clear", "trash", #selector(resetMask))
        button(erase, "erase", "Erase", "eraser.fill", #selector(process), primary: true)
        button(save, "save", "Save Copy", "square.and.arrow.down", #selector(exportCopy), primary: true)
        button(edit, "edit", "Edit", "pencil", #selector(back))
        button(compare, "preview", "Hold for Original", "eye", #selector(releaseOriginal))
        compare.addTarget(self, action: #selector(showOriginal), for: [.touchDown, .touchDragEnter])
        compare.addTarget(self, action: #selector(releaseOriginal), for: [.touchDragExit, .touchUpOutside, .touchCancel])
        undo.accessibilityLabel = "Undo stroke"

        titleLabel.font = .systemFont(ofSize: 24, weight: .bold)
        let header = UIStackView(arrangedSubviews: [titleLabel, pick])
        header.spacing = 8
        header.alignment = .center
        titleLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
        slider.minimumValue = 4
        slider.maximumValue = 80
        slider.value = Float(canvas.diameter)
        slider.accessibilityLabel = "Brush size"
        slider.addTarget(self, action: #selector(changeSize), for: .valueChanged)
        let brush = UIImageView(image: UIImage(systemName: "paintbrush.pointed.fill"))
        brush.tintColor = .systemPink
        brush.setContentHuggingPriority(.required, for: .horizontal)
        [brush, slider, undo, clear].forEach { tools.addArrangedSubview($0) }
        tools.alignment = .center
        tools.spacing = 12
        [erase, edit, save].forEach { actions.addArrangedSubview($0) }
        actions.spacing = 12
        actions.distribution = .fillEqually
        status.font = .preferredFont(forTextStyle: .footnote)
        status.textAlignment = .center
        status.textColor = .secondaryLabel
        status.numberOfLines = 0

        scroll.delegate = self
        scroll.maximumZoomScale = 16
        scroll.panGestureRecognizer.minimumNumberOfTouches = 2
        scroll.delaysContentTouches = false
        scroll.showsHorizontalScrollIndicator = false
        scroll.showsVerticalScrollIndicator = false
        scroll.contentInsetAdjustmentBehavior = .never
        scroll.addSubview(canvas)
        var welcome = UIButton.Configuration.plain()
        welcome.image = UIImage(systemName: "photo.badge.plus", withConfiguration: UIImage.SymbolConfiguration(pointSize: 56))
        welcome.imagePlacement = .top
        welcome.imagePadding = 24
        welcome.title = "Remove an object"
        welcome.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var style = incoming
            style.font = .preferredFont(forTextStyle: .title2)
            return style
        }
        empty.configuration = welcome
        empty.addTarget(self, action: #selector(choose), for: .touchUpInside)
        empty.translatesAutoresizingMaskIntoConstraints = false
        canvas.onChange = { [weak self] in self?.updateButtons() }
        canvas.isAccessibilityElement = true
        canvas.accessibilityIdentifier = "canvas"
        canvas.accessibilityLabel = "Photo"
        canvas.accessibilityTraits = .image
        let stack = UIStackView(arrangedSubviews: [header, scroll, status, tools, compare, actions])
        stack.axis = .vertical
        stack.spacing = 14
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        view.addSubview(empty)
        spinner.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(spinner)
        let safe = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: safe.topAnchor, constant: 8),
            stack.bottomAnchor.constraint(equalTo: safe.bottomAnchor, constant: -12),
            stack.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -16),
            empty.centerXAnchor.constraint(equalTo: scroll.centerXAnchor),
            empty.centerYAnchor.constraint(equalTo: scroll.centerYAnchor),
            empty.widthAnchor.constraint(lessThanOrEqualTo: scroll.widthAnchor),
            spinner.centerXAnchor.constraint(equalTo: scroll.centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: scroll.centerYAnchor)
        ])
        refresh()
    }

    private func updateButtons() {
        undo.isEnabled = !canvas.strokes.isEmpty
        clear.isEnabled = undo.isEnabled
        erase.isEnabled = undo.isEnabled
    }

    private func refresh() {
        let preview = result != nil
        titleLabel.text = preview ? "Preview" : "Tide"
        empty.isHidden = original != nil
        canvas.isHidden = original == nil
        tools.isHidden = preview || original == nil
        actions.isHidden = original == nil
        erase.isHidden = preview
        compare.isHidden = !preview
        edit.isHidden = !preview
        save.isHidden = !preview
        save.isEnabled = !saved
        canvas.ink.isHidden = preview
        canvas.image = (result ?? original).map { UIImage(cgImage: $0) }
        status.accessibilityIdentifier = saved ? "saved" : "status"
        if let original {
            status.text = saved ? "Copy saved to Photos" : preview ?
                "\(original.width) × \(original.height)  ·  Full resolution" :
                "Paint with one finger. Zoom or move with two."
        } else {
            status.text = "Choose a photo, then paint over the object to remove."
        }
        updateButtons()
        view.setNeedsLayout()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let size = scroll.bounds.size
        guard size != lastBounds, let image = canvas.image, size.width > 0, size.height > 0 else { return }
        lastBounds = size
        scroll.zoomScale = 1
        let scale = min(size.width / image.size.width, size.height / image.size.height)
        canvas.frame = CGRect(x: 0, y: 0, width: scale * image.size.width, height: scale * image.size.height)
        scroll.contentSize = canvas.bounds.size
        scrollViewDidZoom(scroll)
        scroll.contentOffset = CGPoint(x: -scroll.contentInset.left, y: -scroll.contentInset.top)
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { canvas }

    func scrollViewDidZoom(_ scrollView: UIScrollView) {
        let x = max(0, (scroll.bounds.width - canvas.frame.width) / 2)
        let y = max(0, (scroll.bounds.height - canvas.frame.height) / 2)
        scroll.contentInset = UIEdgeInsets(top: y, left: x, bottom: y, right: x)
    }

    @objc private func changeSize() { canvas.diameter = CGFloat(slider.value) }
    @objc private func revert() { canvas.undo() }
    @objc private func resetMask() { canvas.clear() }
    @objc private func back() {
        result = nil
        saved = false
        refresh()
    }
    @objc private func showOriginal() {
        if let original { canvas.image = UIImage(cgImage: original) }
    }
    @objc private func releaseOriginal() {
        if let result { canvas.image = UIImage(cgImage: result) }
    }

    private func busy(_ active: Bool) {
        view.isUserInteractionEnabled = !active
        active ? spinner.startAnimating() : spinner.stopAnimating()
    }

    private func failure(_ text: String) {
        busy(false)
        let alert = UIAlertController(title: "Could not finish", message: text, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default))
        present(alert, animated: true)
    }

    @objc private func choose() {
        var config = PHPickerConfiguration()
        config.filter = .images
        config.selectionLimit = 1
        config.preferredAssetRepresentationMode = .current
        let picker = PHPickerViewController(configuration: config)
        picker.delegate = self
        present(picker, animated: true)
    }

    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        picker.dismiss(animated: true) { [self] in
            guard let provider = results.first?.itemProvider else { return }
            busy(true)
            provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, error in
                do {
                    if let error { throw error }
                    guard let data else { throw CocoaError(.fileReadCorruptFile) }
                    let image = try decode(data)
                    DispatchQueue.main.async { [self] in
                        original = image
                        canvas.clear()
                        lastBounds = .zero
                        back()
                        busy(false)
                    }
                } catch {
                    DispatchQueue.main.async { self.failure(error.localizedDescription) }
                }
            }
        }
    }

    @objc private func process() {
        guard let original, !canvas.strokes.isEmpty else { return }
        busy(true)
        let strokes = canvas.strokes
        Task {
            do {
                result = try await renderer.render(original, strokes: strokes)
                refresh()
                busy(false)
            } catch {
                failure(error.localizedDescription)
            }
        }
    }

    @objc private func exportCopy() {
        guard let result else { return }
        busy(true)
        Task {
            guard await PHPhotoLibrary.requestAuthorization(for: .addOnly) == .authorized else {
                failure("Allow access to add photos in Settings.")
                return
            }
            do {
                let png = try await Task.detached(priority: .userInitiated) {
                    guard let data = UIImage(cgImage: result).pngData() else { throw CocoaError(.fileWriteUnknown) }
                    return data
                }.value
                try await PHPhotoLibrary.shared().performChanges {
                    let request = PHAssetCreationRequest.forAsset()
                    request.addResource(with: .photo, data: png, options: nil)
                }
                saved = true
                busy(false)
                refresh()
            } catch {
                failure(error.localizedDescription)
            }
        }
    }
}
#endif
