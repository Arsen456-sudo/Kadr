import UIKit
import ImageIO
import CoreImage

enum PhotoLoader {
    private static let cache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.totalCostLimit = 64 * 1024 * 1024
        return cache
    }()
    static func clearCache() { cache.removeAllObjects() }
    static func image(_ url: URL, maxPixel: CGFloat = 1800) async -> UIImage? {
        let key = (url.absoluteString + "#" + String(Int(maxPixel))) as NSString
        if let image = cache.object(forKey: key) { return image }
        var remoteData: Data?
        if !url.isFileURL {
            guard let (data, response) = try? await URLSession.shared.data(from: url), let response = response as? HTTPURLResponse,
                  (200..<300).contains(response.statusCode) else { return nil }
            remoteData = data
        }
        let downloaded = remoteData
        return await Task.detached(priority: .userInitiated) {
            let source = downloaded.flatMap { CGImageSourceCreateWithData($0 as CFData, nil) } ?? (url.isFileURL ? CGImageSourceCreateWithURL(url as CFURL, nil) : nil)
            guard let source,
                  let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: maxPixel
                  ] as CFDictionary) else { return nil }
            let result = UIImage(cgImage: image)
            cache.setObject(result, forKey: key, cost: image.width * image.height * 4)
            return result
        }.value
    }
}

final class PhotoAlbumController: UIPageViewController, UIPageViewControllerDataSource, UIPageViewControllerDelegate {
    private let media: [PostMedia]
    private let counter = UILabel()
    private var index = 0
    private var immersive = false
    private let compact: Bool
    private let extras: PostExtras

    init(media: [PostMedia], index: Int = 0, compact: Bool = false, extras: PostExtras = PostExtras()) {
        self.extras = extras
        self.compact = compact
        self.media = media
        self.index = min(max(0, index), max(0, media.count - 1))
        super.init(transitionStyle: .scroll, navigationOrientation: .horizontal)
    }

    required init?(coder: NSCoder) { fatalError("Use init(media:)") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        dataSource = self
        delegate = self
        if !media.isEmpty { setViewControllers([page(index)], direction: .forward, animated: false) }
        counter.textAlignment = .center
        counter.font = .preferredFont(forTextStyle: .caption1)
        counter.textColor = .white
        counter.backgroundColor = UIColor.black.withAlphaComponent(0.45)
        counter.layer.cornerRadius = 14
        counter.clipsToBounds = true
        counter.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(counter)
        NSLayoutConstraint.activate([
            counter.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            counter.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: compact ? -12 : -82),
            counter.widthAnchor.constraint(greaterThanOrEqualToConstant: 72),
            counter.heightAnchor.constraint(equalToConstant: 28)
        ])
        updateCounter()
    }

    func setImmersive(_ enabled: Bool) {
        immersive = enabled
        counter.isHidden = enabled || media.count < 2
    }

    private func page(_ index: Int) -> PhotoPage { PhotoPage(url: media[index].url, index: index, caption: extras.photoCaptions[String(index)] ?? "", layout: extras.albumLayout) }
    private func updateCounter() {
        counter.text = "  \(index + 1) / \(media.count)  "
        counter.isHidden = media.count < 2 || immersive
        counter.accessibilityLabel = "Фото \(index + 1) із \(media.count)"
    }
    func pageViewController(_ pageViewController: UIPageViewController, viewControllerBefore controller: UIViewController) -> UIViewController? {
        guard let current = controller as? PhotoPage, current.index > 0 else { return nil }
        return page(current.index - 1)
    }
    func pageViewController(_ pageViewController: UIPageViewController, viewControllerAfter controller: UIViewController) -> UIViewController? {
        guard let current = controller as? PhotoPage, current.index + 1 < media.count else { return nil }
        return page(current.index + 1)
    }
    func pageViewController(_ pageViewController: UIPageViewController, didFinishAnimating finished: Bool,
                            previousViewControllers: [UIViewController], transitionCompleted completed: Bool) {
        guard completed, let current = viewControllers?.first as? PhotoPage else { return }
        index = current.index
        updateCounter()
    }
}

private final class PhotoPage: UIViewController, UIScrollViewDelegate {
    let index: Int
    private let url: URL
    private let captionText: String
    private let layoutStyle: String
    private let scroll = UIScrollView()
    private let image = UIImageView()
    private let backdrop = UIImageView()
    private var task: Task<Void, Never>?
    init(url: URL, index: Int, caption: String, layout: String) {
        captionText = caption; layoutStyle = layout
        self.url = url
        self.index = index
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError("Use init(url:index:)") }
    override func viewDidLoad() {
        super.viewDidLoad()
        backdrop.contentMode = .scaleAspectFill
        backdrop.clipsToBounds = true
        backdrop.pin(to: view)
        backdrop.isHidden = true
        scroll.pin(to: view)
        scroll.backgroundColor = .clear
        scroll.delegate = self
        scroll.maximumZoomScale = 4
        scroll.contentInsetAdjustmentBehavior = .never
        image.contentMode = .scaleAspectFit
        image.isAccessibilityElement = true; image.accessibilityLabel = "Фотографія \(index + 1)" + (captionText.isEmpty ? "" : ". " + captionText)
        scroll.addSubview(image)
        if !captionText.isEmpty {
            let text = makeLabel(.body, text: captionText)
            text.textAlignment = .center; text.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(text)
            NSLayoutConstraint.activate([text.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16), text.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16), text.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -42)])
        }
        task = Task { [weak self, url] in
            let result = await PhotoLoader.image(url)
            guard !Task.isCancelled else { return }
            self?.image.image = result
            let wide = (result?.size.width ?? 0) > (result?.size.height ?? 0)
            self?.backdrop.isHidden = !wide
            if wide, let cgImage = result?.cgImage {
                MediaBackdropRenderer.render(CIImage(cgImage: cgImage)) { [weak self] image in
                    guard let self, let image else { return }
                    self.backdrop.image = UIImage(cgImage: image)
                }
            }
        }
    }
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        if scroll.zoomScale == 1 {
            if layoutStyle == "fit" { image.frame = scroll.bounds }
            else {
                let ratio: CGFloat = layoutStyle == "square" ? 1 : 1.25
                let width = min(scroll.bounds.width, scroll.bounds.height / ratio)
                let height = width * ratio
                image.frame = CGRect(x: scroll.bounds.midX - width / 2, y: scroll.bounds.midY - height / 2, width: width, height: height)
                image.contentMode = .scaleAspectFill; image.clipsToBounds = true
            }
            scroll.contentSize = scroll.bounds.size
        }
    }
    func viewForZooming(in scrollView: UIScrollView) -> UIView? { image }
    deinit { task?.cancel() }
}
