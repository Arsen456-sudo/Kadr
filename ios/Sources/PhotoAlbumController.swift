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

final class PhotoAlbumController: UIViewController, UICollectionViewDataSource, UICollectionViewDelegate, UICollectionViewDataSourcePrefetching {
    private let media: [PostMedia]
    private let dots = UIPageControl()
    private let layout = UICollectionViewFlowLayout()
    private lazy var pager = UICollectionView(frame: .zero, collectionViewLayout: layout)
    private var pages: [Int: PhotoPage] = [:]
    private var index: Int
    private var immersive = false
    private let compact: Bool
    private let extras: PostExtras
    private var pageSize = CGSize.zero
    private var arrangingPages = false

    init(media: [PostMedia], index: Int = 0, compact: Bool = false, extras: PostExtras = PostExtras()) {
        self.media = media; self.extras = extras; self.compact = compact
        self.index = min(max(0, index), max(0, media.count - 1))
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError("Use init(media:)") }
    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        layout.scrollDirection = .horizontal; layout.minimumLineSpacing = 0; layout.minimumInteritemSpacing = 0
        pager.dataSource = self; pager.delegate = self; pager.prefetchDataSource = self
        pager.isPagingEnabled = true; pager.alwaysBounceHorizontal = media.count > 1
        pager.showsHorizontalScrollIndicator = false; pager.showsVerticalScrollIndicator = false
        pager.contentInsetAdjustmentBehavior = .never; pager.backgroundColor = .clear
        pager.semanticContentAttribute = .forceLeftToRight
        pager.register(PhotoPageCell.self, forCellWithReuseIdentifier: "photo.page")
        pager.pin(to: view)
        dots.numberOfPages = media.count; dots.hidesForSinglePage = true
        dots.currentPageIndicatorTintColor = .white; dots.pageIndicatorTintColor = UIColor.white.withAlphaComponent(0.45)
        dots.preferredIndicatorImage = Self.dot(diameter: 4)
        dots.preferredCurrentPageIndicatorImage = Self.dot(diameter: 8)
        dots.backgroundStyle = .minimal; dots.allowsContinuousInteraction = true
        dots.semanticContentAttribute = .forceLeftToRight
        dots.addAction(UIAction { [weak self] _ in
            guard let self, self.media.indices.contains(self.dots.currentPage) else { return }
            self.index = self.dots.currentPage
            self.pager.scrollToItem(at: IndexPath(item: self.index, section: 0), at: .centeredHorizontally, animated: false)
            self.updateIndicator(); self.trimPages()
        }, for: .valueChanged)
        dots.translatesAutoresizingMaskIntoConstraints = false; view.addSubview(dots)
        NSLayoutConstraint.activate([
            dots.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            dots.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 16),
            dots.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -16),
            dots.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: compact ? -12 : -82),
            dots.heightAnchor.constraint(equalToConstant: 28)
        ])
        updateIndicator()
    }
    private static func dot(diameter: CGFloat) -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 10, height: 10)).image { _ in
            UIColor.white.setFill()
            UIBezierPath(ovalIn: CGRect(x: (10 - diameter) / 2, y: (10 - diameter) / 2, width: diameter, height: diameter)).fill()
        }.withRenderingMode(.alwaysTemplate)
    }
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let size = pager.bounds.size
        guard size.width > 0, size.height > 0, size != pageSize else { return }
        arrangingPages = true
        pageSize = size; layout.itemSize = size; layout.invalidateLayout(); pager.layoutIfNeeded()
        if media.indices.contains(index) { pager.scrollToItem(at: IndexPath(item: index, section: 0), at: .centeredHorizontally, animated: false) }
        arrangingPages = false; updateIndicator(); trimPages()
    }
    func setImmersive(_ enabled: Bool) { immersive = enabled; if isViewLoaded { updateIndicator() } }
    private func page(_ index: Int) -> PhotoPage {
        if let page = pages[index] { return page }
        let page = PhotoPage(url: media[index].url, index: index, caption: extras.photoCaptions[String(index)] ?? "", layout: extras.albumLayout)
        pages[index] = page; return page
    }
    private func updateIndicator() {
        dots.currentPage = index; dots.isHidden = immersive || media.count < 2
        dots.accessibilityLabel = L("Фотографії")
        dots.accessibilityValue = L("Фото %1$@ із %2$@", index + 1, media.count)
    }
    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int { media.count }
    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: "photo.page", for: indexPath) as! PhotoPageCell
        cell.show(page(indexPath.item), parent: self); return cell
    }
    func collectionView(_ collectionView: UICollectionView, didEndDisplaying cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
        (cell as? PhotoPageCell)?.detach(index: indexPath.item)
    }
    func collectionView(_ collectionView: UICollectionView, prefetchItemsAt indexPaths: [IndexPath]) {
        for path in indexPaths where abs(path.item - index) <= 1 { page(path.item).loadViewIfNeeded() }
    }
    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard !arrangingPages, scrollView.bounds.width > 0, !media.isEmpty else { return }
        let current = min(media.count - 1, max(0, Int((scrollView.contentOffset.x / scrollView.bounds.width).rounded())))
        guard current != index else { return }
        index = current; updateIndicator()
    }
    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) { trimPages() }
    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) { if !decelerate { trimPages() } }
    private func trimPages() {
        for key in Array(pages.keys) where abs(key - index) > 1 && pages[key]?.parent == nil { pages.removeValue(forKey: key) }
    }
}

private final class PhotoPageCell: UICollectionViewCell {
    private var page: PhotoPage?
    func show(_ page: PhotoPage, parent: UIViewController) {
        guard self.page !== page else { return }
        detach(); self.page = page
        parent.addChild(page); page.view.pin(to: contentView); page.didMove(toParent: parent)
    }
    func detach(index: Int? = nil) {
        guard let page, index == nil || page.index == index else { return }
        page.willMove(toParent: nil); page.view.removeFromSuperview(); page.removeFromParent(); self.page = nil
    }
    override func prepareForReuse() { super.prepareForReuse(); detach() }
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
        image.isAccessibilityElement = true; image.accessibilityLabel = L("Фотографія %1$@", index + 1) + (captionText.isEmpty ? "" : ". " + captionText)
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
            // Every fitted photo can leave uncovered space, including portraits
            // and square images. The foreground obscures the blur when it fills.
            if let cgImage = result?.cgImage {
                MediaBackdropRenderer.render(CIImage(cgImage: cgImage)) { [weak self] image in
                    guard let self, let image else { return }
                    self.backdrop.image = UIImage(cgImage: image)
                    self.backdrop.isHidden = false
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
