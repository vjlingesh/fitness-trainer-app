import Foundation
import UIKit

/// Meal photos, which are never kept.
///
/// A photo exists for the length of one estimate: it is downscaled, sent, answered, and
/// dropped. Nothing is written to disk, so there is no archive to accumulate, no directory
/// to sweep, and nothing to leak from a lost phone. What survives instead is the model's
/// `described` sentence, its item breakdown and its numbers — all text, all in the row, and
/// all of it more useful three months later than a photograph of a plate.
///
/// This type used to be `MealPhotoStore` and did store them, on the reasoning that an image
/// was worth keeping until the estimate was confirmed. It isn't: within a capture the photo
/// is still in memory, and after it the description does the job at a fraction of the size.
enum MealPhoto {

    // MARK: - Upload

    /// Downscale and re-encode for upload.
    ///
    /// A full-resolution phone photo is several megabytes, and base64 in a JSON body makes
    /// it a third larger again — on a free model that's the difference between an answer
    /// and a timeout. 1024px on the long edge is comfortably enough to judge a portion.
    static func prepareForUpload(_ image: UIImage, maxEdge: CGFloat = 1024, quality: CGFloat = 0.7) -> Data? {
        let longest = max(image.size.width, image.size.height)
        let scale = longest > maxEdge ? maxEdge / longest : 1
        guard scale < 1 else { return image.jpegData(compressionQuality: quality) }

        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let renderer = UIGraphicsImageRenderer(size: size, format: {
            let format = UIGraphicsImageRendererFormat.default()
            format.scale = 1        // points are pixels here; the source is already at scale
            return format
        }())
        let resized = renderer.image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
        return resized.jpegData(compressionQuality: quality)
    }

    // MARK: - Clearing up after the build that did store them

    /// Where an earlier build wrote them.
    static var legacyDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MealPhotos", isDirectory: true)
    }

    /// Whether any are still on disk from a build that kept them.
    static var hasLegacyFiles: Bool {
        let contents = try? FileManager.default.contentsOfDirectory(atPath: legacyDirectory.path)
        return (contents?.isEmpty == false)
    }

    /// Delete the lot, directory included.
    ///
    /// Runs on every launch and costs nothing once the folder is gone. Deliberately not a
    /// migration: a photo left behind by an older build is exactly the data this design
    /// exists to not have, so the cleanup shouldn't be conditional on a version number
    /// anyone could forget to bump.
    @discardableResult
    static func purgeLegacyFiles() -> Bool {
        guard hasLegacyFiles else { return false }
        try? FileManager.default.removeItem(at: legacyDirectory)
        return true
    }
}
