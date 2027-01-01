import SwiftUI
import ImageIO

/// Loads the pictures of apps and sources, from the web or from a file, and remembers them.
///
/// AsyncImage is not used on purpose: when scrolling cuts a download short it counts as failed and never tries again,
/// which left icons blank.
enum Pictures {
    private static let known: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 400
        cache.totalCostLimit = 160_000_000
        return cache
    }()

    /// The longest side of an icon in pixels. Screenshots ask for more.
    nonisolated static let icon = 320

    private static func key(_ address: URL, _ size: Int) -> NSString { "\(size) \(address.absoluteString)" as NSString }

    static func find(_ address: URL, size: Int = icon) -> UIImage? { known.object(forKey: key(address, size)) }

    /// Tries three times. Nil when there really is no picture, or when the task was cancelled.
    static func load(_ address: URL, size: Int = icon) async -> UIImage? {
        for attempt in 0..<3 {
            if let picture = find(address, size: size) { return picture }
            if attempt > 0 { try? await Task.sleep(for: .seconds(attempt)) }
            if Task.isCancelled { return nil }
            if let picture = await read(address, size) {
                known.setObject(picture, forKey: key(address, size), cost: Int(picture.size.width * picture.size.height * 4))
                return picture
            }
            // A file does not change by waiting.
            if address.isFileURL { return nil }
        }
        return nil
    }

    /// Off the main thread, and no larger than it is shown.
    @concurrent private nonisolated static func read(_ address: URL, _ size: Int) async -> UIImage? {
        let data: Data? = address.isFileURL ? try? Data(contentsOf: address) : try? await URLSession.shared.data(from: address).0
        guard let data else { return nil }
        let options = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: size
        ] as CFDictionary
        if let source = CGImageSourceCreateWithData(data as CFData, nil),
           let small = CGImageSourceCreateThumbnailAtIndex(source, 0, options) { return UIImage(cgImage: small) }
        return UIImage(data: data)
    }
}
