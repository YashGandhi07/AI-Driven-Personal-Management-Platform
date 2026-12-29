import AvenureKit
import Foundation
import ImageIO
import Vision

// Reads picture paths, one per line, and writes what the app would suggest for each: the same request and the same rules.
while let path = readLine() {
    guard let source = CGImageSourceCreateWithURL(URL(filePath: path) as CFURL, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { fatalError("can't read \(path)") }
    let start = ContinuousClock.now
    let seen = try await ClassifyImageRequest().perform(on: image)
    let took = (ContinuousClock.now - start) / .milliseconds(1)
    let s = PhotoFood.suggestions(seen.map { ($0.identifier, $0.confidence) })
    print(String(decoding: try JSONSerialization.data(withJSONObject: ["foods": s.foods, "maybe": s.maybe, "generic": s.genericFoodOnly, "ms": took]), as: UTF8.self))
}
