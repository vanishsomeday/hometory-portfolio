import UIKit

enum PhotoEncoder {
  static func encode(_ image: UIImage) -> Data? {
    let scale = min(1, 1800 / max(image.size.width, image.size.height))
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
    let data = UIGraphicsImageRenderer(size: size, format: format).jpegData(
      withCompressionQuality: 0.78
    ) { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
    return data.count <= 2_100_000 ? data : nil
  }
}
