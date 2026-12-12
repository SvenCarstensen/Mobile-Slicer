#!/usr/bin/env swift
import AppKit
import ImageIO

// Package the approved desktop-inspired artwork at every catalog size.
// The source and its design attribution are retained in docs/branding.
let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let source = root.appendingPathComponent("docs/branding/orca-slicer-mobile-icon-v2.png")
guard let imageSource = CGImageSourceCreateWithURL(source as CFURL, nil),
      let image = CGImageSourceCreateImageAtIndex(imageSource, 0, nil),
      image.width == image.height else {
    fatalError("App icon source must be a readable square image: \(source.path)")
}
let output = root.appendingPathComponent("app/ios/Runner/Assets.xcassets/AppIcon.appiconset")
let contents = try JSONSerialization.jsonObject(with: Data(contentsOf: output.appendingPathComponent("Contents.json"))) as! [String: Any]
let images = contents["images"] as! [[String: String]]
var written = Set<String>()
for spec in images {
    let filename = spec["filename"]!
    guard written.insert(filename).inserted else { continue }
    let size = Int(Double(spec["size"]!.components(separatedBy: "x")[0])! * Double(spec["scale"]!.dropLast())!)
    let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size*4,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    ctx.interpolationQuality = .high
    ctx.draw(image, in: CGRect(x: 0, y: 0, width: size, height: size))
    let bitmap = NSBitmapImageRep(cgImage: ctx.makeImage()!)
    try bitmap.representation(using: .png, properties: [:])!.write(to: output.appendingPathComponent(filename), options: .atomic)
}
print("Packaged \(written.count) opaque app icons from \(source.lastPathComponent)")
