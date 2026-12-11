import SwiftUI
import CoreImage
import CoreImage.CIFilterBuiltins

/// 生成二维码图片。内容为付款码字符串，纠错等级 M。
enum Qr {

    private static let ctx = CIContext()

    static func raster(_ content: String, scale: CGFloat = 10) -> CGImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(content.utf8)
        filter.correctionLevel = "M"
        guard let out = filter.outputImage else { return nil }
        let scaled = out.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        return ctx.createCGImage(scaled, from: scaled.extent)
    }

    static func image(_ content: String) -> UIImage? {
        raster(content).map { UIImage(cgImage: $0) }
    }
}

/// 二维码视图：不做插值，保证码点锐利
struct QrView: View {
    let content: String

    var body: some View {
        if let img = Qr.image(content) {
            Image(uiImage: img)
                .interpolation(.none)
                .resizable()
                .scaledToFit()
        } else {
            Color.clear
        }
    }
}
