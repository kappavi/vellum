import SwiftUI
#if canImport(UIKit)
import UIKit
typealias PlatformImage = UIImage
#elseif canImport(AppKit)
import AppKit
typealias PlatformImage = NSImage
#endif

/// Loads bundled book images by their `src` (e.g. "images/img_75.jpeg"); the build
/// flattens them to the bundle root, so we match on the filename. Cached.
enum BookImageStore {
    private static let cache = NSCache<NSString, PlatformImage>()

    static func load(_ src: String?) -> PlatformImage? {
        guard let src else { return nil }
        let name = (src as NSString).lastPathComponent
        if let hit = cache.object(forKey: name as NSString) { return hit }
        let base = (name as NSString).deletingPathExtension
        let ext = (name as NSString).pathExtension
        guard let url = Bundle.main.url(forResource: base, withExtension: ext) else { return nil }
        #if canImport(UIKit)
        guard let img = UIImage(contentsOfFile: url.path) else { return nil }
        #else
        guard let img = NSImage(contentsOf: url) else { return nil }
        #endif
        cache.setObject(img, forKey: name as NSString)
        return img
    }
}

private extension Image {
    init(platform: PlatformImage) {
        #if canImport(UIKit)
        self.init(uiImage: platform)
        #else
        self.init(nsImage: platform)
        #endif
    }
}

/// Renders a bundled book image, falling back to a placeholder while/if it's missing.
struct BookImageView<Placeholder: View>: View {
    let src: String?
    var aspect: CGFloat? = nil        // width / height; nil → use the image's own ratio
    var fill: Bool = false
    @ViewBuilder var placeholder: () -> Placeholder

    var body: some View {
        if let platform = BookImageStore.load(src) {
            let image = Image(platform: platform).resizable()
            if let aspect {
                image.aspectRatio(aspect, contentMode: fill ? .fill : .fit)
            } else {
                image.aspectRatio(contentMode: fill ? .fill : .fit)
            }
        } else if let aspect {
            placeholder().aspectRatio(aspect, contentMode: fill ? .fill : .fit)
        } else {
            placeholder()
        }
    }
}
