// Compile together with Sources/Shared/DriftGlyph.swift. Run from the project root.
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

@main
enum RenderIcon {
    static func main() throws {
        for platform in ["Viewer", "Host"] {
            let root = URL(filePath: "Sources/\(platform)/Assets.xcassets")
            let icons = root.appending(path: "AppIcon.appiconset")
            let mac = platform == "Host"
            try FileManager.default.createDirectory(at: icons, withIntermediateDirectories: true)
            let info: [String: Any] = ["author":"xcode","version":1]
            try write(["info":info], to: root.appending(path: "Contents.json"))
            var entries: [[String: String]] = []
            for size in mac ? [16, 32, 128, 256, 512] : [1024] {
                for scale in mac ? [1,2] : [1] {
                    let file = "Drift-\(size)@\(scale)x.png"
                    var metadata = ["idiom":mac ? "mac":"universal", "size":"\(size)x\(size)", "filename":file]
                    if mac { metadata["scale"] = "\(scale)x" } else { metadata["platform"] = "ios" }
                    entries.append(metadata)
                    try render(path: icons.appending(path: file), mac: mac, pixels: size * scale)
                }
            }
            try write(["info":info,"images":entries], to: icons.appending(path: "Contents.json"))
        }
    }

    static func write(_ dictionary: [String: Any], to file: URL) throws {
        try JSONSerialization.data(withJSONObject: dictionary, options: [.prettyPrinted, .sortedKeys]).write(to: file)
    }

    static func render(path: URL, mac: Bool, pixels: Int) throws {
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let alpha: CGImageAlphaInfo = mac ? .premultipliedLast : .noneSkipLast
        let ctx = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                            space: space, bitmapInfo: alpha.rawValue)!
        ctx.translateBy(x: 0, y: CGFloat(pixels))
        ctx.scaleBy(x: CGFloat(pixels) / 1024, y: -CGFloat(pixels) / 1024)
        if mac {
            let rect = CGRect(x: 100, y: 100, width: 824, height: 824)
            let square = CGPath(roundedRect: rect, cornerWidth: 184, cornerHeight: 184, transform: nil)
            ctx.saveGState()
            ctx.setShadow(offset: .init(width: 0, height: -16), blur: 27, color: CGColor(gray: 0, alpha: 0.35))
            ctx.addPath(square)
            ctx.fillPath()
            ctx.restoreGState()
            ctx.addPath(square)
            ctx.clip()
            ctx.translateBy(x: 100, y: 100)
            ctx.scaleBy(x: 824/1024, y: 824/1024)
        }
        let gradient = CGGradient(colorsSpace: space, colors: [
            CGColor(red: 0.08, green: 0.24, blue: 0.29, alpha: 1),
            CGColor(red: 0.027, green: 0.086, blue: 0.138, alpha: 1),
            CGColor(red: 0.015, green: 0.049, blue: 0.091, alpha: 1)
        ] as CFArray, locations: [0,0.53,1])!
        ctx.drawLinearGradient(gradient, start: .zero, end: .init(x: 630, y: 1024), options: [.drawsAfterEndLocation])
        ctx.translateBy(x: 130, y: 130)
        DriftGlyph.draw(in: ctx, edge: 764)
        let file = CGImageDestinationCreateWithURL(path as CFURL, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(file, ctx.makeImage()!, nil)
        precondition(CGImageDestinationFinalize(file))
    }
}
