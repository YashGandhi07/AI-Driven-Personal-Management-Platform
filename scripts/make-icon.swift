// Draws the app icon and launch mark from the same outline as Avenure/Design/Mark.swift.
// swift scripts/make-icon.swift Avenure/Assets.xcassets
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let out = URL(filePath: CommandLine.arguments[1])
let pieces: [[(Double, Double)]] = [
    [(0.47, 0), (0.55, 0), (1, 1), (0.775, 1), (0.50, 0.34), (0.205, 0.61), (0.225, 0.52)],
    [(0.355, 0.57), (0.455, 0.655), (0.235, 1), (0, 1)],
    [(0.465, 0.70), (0.605, 0.905), (0.385, 0.905)],
]
func draw(_ size: Int, mark: Double, background: CGColor?, color: CGColor, corner: Double = 0, inset: Double = 0) -> CGImage {
    let c = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                      bitmapInfo: (background != nil && corner == 0 ? CGImageAlphaInfo.noneSkipLast : .premultipliedLast).rawValue)!
    let s = Double(size)
    if let background {
        c.setFillColor(background)
        c.addPath(CGPath(roundedRect: CGRect(x: 0, y: 0, width: s, height: s).insetBy(dx: s * inset, dy: s * inset), cornerWidth: s * corner, cornerHeight: s * corner, transform: nil)); c.fillPath()
    }
    let w = s * mark, h = w * 0.87, x0 = (s - w) / 2, y0 = (s + h) / 2
    c.setFillColor(color); c.setStrokeColor(color); c.setLineJoin(.round); c.setLineWidth(w * 0.03)
    for p in pieces {
        let points = p.map { CGPoint(x: x0 + (0.015 + $0.0 * 0.97) * w, y: y0 - (0.015 + $0.1 * 0.97) * h) }
        c.addLines(between: points); c.closePath(); c.drawPath(using: .fillStroke)
    }
    return c.makeImage()!
}
func save(_ i: CGImage, _ path: String) {
    let u = out.appending(path: path)
    try! FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
    let d = CGImageDestinationCreateWithURL(u as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(d, i, nil); CGImageDestinationFinalize(d)
}
func json(_ s: String, _ path: String) { try! FileManager.default.createDirectory(at: out.appending(path: path).deletingLastPathComponent(), withIntermediateDirectories: true); try! s.write(to: out.appending(path: path), atomically: true, encoding: .utf8) }
let red = CGColor(srgbRed: 0.945, green: 0.263, blue: 0.208, alpha: 1), black = CGColor(srgbRed: 0.03, green: 0.03, blue: 0.035, alpha: 1), white = CGColor(gray: 1, alpha: 1)
let info = #""info":{"author":"xcode","version":1}"#
save(draw(1024, mark: 0.56, background: black, color: red), "AppIcon.appiconset/icon.png")
save(draw(1024, mark: 0.56, background: CGColor(gray: 0, alpha: 1), color: white), "AppIcon.appiconset/tinted.png")
var images = [#"{"filename":"icon.png","idiom":"universal","platform":"ios","size":"1024x1024"}"#,
              #"{"appearances":[{"appearance":"luminosity","value":"dark"}],"filename":"icon.png","idiom":"universal","platform":"ios","size":"1024x1024"}"#,
              #"{"appearances":[{"appearance":"luminosity","value":"tinted"}],"filename":"tinted.png","idiom":"universal","platform":"ios","size":"1024x1024"}"#]
for (pt, scale) in [(16, 1), (16, 2), (32, 1), (32, 2), (128, 1), (128, 2), (256, 1), (256, 2), (512, 1), (512, 2)] {
    let f = "mac-\(pt)@\(scale)x.png"
    save(draw(pt * scale, mark: 0.46, background: black, color: red, corner: 0.185, inset: 0.098), "AppIcon.appiconset/" + f)
    images.append(#"{"filename":"\#(f)","idiom":"mac","scale":"\#(scale)x","size":"\#(pt)x\#(pt)"}"#)
}
json(#"{"images":[\#(images.joined(separator: ","))],\#(info)}"#, "AppIcon.appiconset/Contents.json")
save(draw(360, mark: 0.94, background: nil, color: red), "LaunchMark.imageset/mark.png")
json(#"{"images":[{"filename":"mark.png","idiom":"universal","scale":"3x"}],\#(info)}"#, "LaunchMark.imageset/Contents.json")
func color(_ name: String, _ r: Double, _ g: Double, _ b: Double) {
    json(#"{"colors":[{"color":{"color-space":"srgb","components":{"alpha":"1","blue":"\#(b)","green":"\#(g)","red":"\#(r)"}},"idiom":"universal"}],\#(info)}"#, "\(name).colorset/Contents.json")
}
color("AccentColor", 0.859, 0.980, 0.169); color("LaunchBackground", 0, 0, 0)
json("{\(info)}", "Contents.json")
