import UIKit

/// The portrait is only an image. UIKit owns the button, glass and navigation transition.
@MainActor enum ChatAvatarArtwork {
    static func image(_ photo: UIImage?, fallback: String, traits: UITraitCollection) -> UIImage {
        let size = CGSize(width: 36, height: 36)
        return UIGraphicsImageRenderer(size: size).image { context in
            let circle = UIBezierPath(ovalIn: CGRect(origin: .zero, size: size)); circle.addClip()
            if let photo {
                let scale = max(size.width / max(1, photo.size.width), size.height / max(1, photo.size.height))
                let width = photo.size.width * scale, height = photo.size.height * scale
                photo.draw(in: CGRect(x: (36 - width) / 2, y: (36 - height) / 2, width: width, height: height))
            } else {
                UIColor.tertiarySystemFill.resolvedColor(with: traits).setFill(); circle.fill()
                AppSymbol.image(fallback, withConfiguration: UIImage.SymbolConfiguration(pointSize: 20, weight: .medium))?.withTintColor(UIColor.label.resolvedColor(with: traits), renderingMode: .alwaysOriginal).draw(in: CGRect(x: 8, y: 8, width: 20, height: 20))
            }
        }.withRenderingMode(.alwaysOriginal)
    }
}

@MainActor enum ChatReactionArtwork {
    private static var images: [String: UIImage] = [:]
    static func image(_ emoji: String) -> UIImage {
        if let image = images[emoji] { return image }
        let image = UIGraphicsImageRenderer(size: CGSize(width: 26, height: 26)).image { _ in
            let attributes: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 23)]
            let size = (emoji as NSString).size(withAttributes: attributes)
            (emoji as NSString).draw(at: CGPoint(x: (26 - size.width) / 2, y: (26 - size.height) / 2), withAttributes: attributes)
        }.withRenderingMode(.alwaysOriginal)
        images[emoji] = image; return image
    }
}
