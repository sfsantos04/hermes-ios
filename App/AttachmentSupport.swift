import SwiftUI
import PhotosUI
import UIKit

struct PendingAttachment: Identifiable {
    let id = UUID()
    let name: String
    let preview: UIImage
    let dataURL: String
}

enum AttachmentEncoder {
    /// Imagem -> JPEG redimensionado (lado maior <= 1600 px, q=0.75) -> data URL base64.
    static func make(from data: Data, name: String) -> PendingAttachment? {
        guard let image = UIImage(data: data) else { return nil }
        let resized = resize(image, maxSide: 1600)
        guard let jpeg = resized.jpegData(compressionQuality: 0.75) else { return nil }
        let dataURL = "data:image/jpeg;base64," + jpeg.base64EncodedString()
        return PendingAttachment(name: name, preview: resized, dataURL: dataURL)
    }

    static func resize(_ image: UIImage, maxSide: CGFloat) -> UIImage {
        let size = image.size
        let maxDim = max(size.width, size.height)
        guard maxDim > maxSide, maxDim > 0 else { return image }
        let scale = maxSide / maxDim
        let target = CGSize(width: size.width * scale, height: size.height * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: target, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
    }
}
