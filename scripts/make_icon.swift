#!/usr/bin/env swift
import AppKit
import ImageIO

// Package the original Mobile Slicer artwork for iOS AppIcon, Android mipmaps
// + Adaptive Icons, and the Flutter in-app brand badge.
// Source artwork and metadata are stored in docs/branding/.
let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let source = root.appendingPathComponent("docs/branding/mobile-slicer-icon-v1.png")
guard let imageSource = CGImageSourceCreateWithURL(source as CFURL, nil),
      let image = CGImageSourceCreateImageAtIndex(imageSource, 0, nil),
      image.width == image.height else {
    fatalError("App icon source must be a readable square image: \(source.path)")
}

let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
let fm = FileManager.default

func writeOpaquePNG(_ img: CGImage, size: Int, to dest: URL) throws {
    try fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
    let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4,
                        space: srgb, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    ctx.interpolationQuality = .high
    ctx.draw(img, in: CGRect(x: 0, y: 0, width: size, height: size))
    let bitmap = NSBitmapImageRep(cgImage: ctx.makeImage()!)
    try bitmap.representation(using: .png, properties: [:])!.write(to: dest, options: .atomic)
}

func writeAdaptiveForegroundPNG(_ img: CGImage, size: Int, to dest: URL) throws {
    try fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
    var pixels = [UInt8](repeating: 0, count: size * size * 4)
    let ctx = CGContext(data: &pixels, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4,
                        space: srgb, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.interpolationQuality = .high
    let inset = CGFloat(size) * 0.18
    let drawRect = CGRect(x: inset, y: inset, width: CGFloat(size) - 2 * inset, height: CGFloat(size) - 2 * inset)
    ctx.draw(img, in: drawRect)
    // Smooth radial edge feather so the dark vignette blends seamlessly into #1B2024 background.
    let center = Double(size) * 0.5
    let innerR = Double(size) * 0.27
    let outerR = Double(size) * 0.33
    for y in 0..<size {
        let dy = Double(y) + 0.5 - center
        for x in 0..<size {
            let dx = Double(x) + 0.5 - center
            let dist = hypot(dx, dy)
            if dist <= innerR { continue }
            let idx = (y * size + x) * 4
            if dist >= outerR {
                pixels[idx] = 0; pixels[idx + 1] = 0; pixels[idx + 2] = 0; pixels[idx + 3] = 0
            } else {
                let t = (dist - innerR) / (outerR - innerR)
                let alpha = 1.0 - (t * t * (3.0 - 2.0 * t)) // smoothstep fade
                pixels[idx] = UInt8(Double(pixels[idx]) * alpha)
                pixels[idx + 1] = UInt8(Double(pixels[idx + 1]) * alpha)
                pixels[idx + 2] = UInt8(Double(pixels[idx + 2]) * alpha)
                pixels[idx + 3] = UInt8(Double(pixels[idx + 3]) * alpha)
            }
        }
    }
    let bitmap = NSBitmapImageRep(cgImage: ctx.makeImage()!)
    try bitmap.representation(using: .png, properties: [:])!.write(to: dest, options: .atomic)
}

// 1. iOS AppIcon catalog (15 unique opaque sRGB PNGs, no alpha channel).
let iosOutput = root.appendingPathComponent("app/ios/Runner/Assets.xcassets/AppIcon.appiconset")
let contents = try JSONSerialization.jsonObject(with: Data(contentsOf: iosOutput.appendingPathComponent("Contents.json"))) as! [String: Any]
let images = contents["images"] as! [[String: String]]
var writtenIOS = Set<String>()
for spec in images {
    let filename = spec["filename"]!
    guard writtenIOS.insert(filename).inserted else { continue }
    let size = Int(Double(spec["size"]!.components(separatedBy: "x")[0])! * Double(spec["scale"]!.dropLast())!)
    try writeOpaquePNG(image, size: size, to: iosOutput.appendingPathComponent(filename))
}

// 2. Android legacy mipmap icons + Adaptive Icon foreground layers (108dp canvas,
//    centered inside the 72dp safe zone so circular/squircle masks never clip).
let androidRes = root.appendingPathComponent("app/android/app/src/main/res")
let androidDensities: [(dir: String, legacyPx: Int, adaptivePx: Int)] = [
    ("mipmap-mdpi", 48, 108),
    ("mipmap-hdpi", 72, 162),
    ("mipmap-xhdpi", 96, 216),
    ("mipmap-xxhdpi", 144, 324),
    ("mipmap-xxxhdpi", 192, 432),
]
for entry in androidDensities {
    let dir = androidRes.appendingPathComponent(entry.dir)
    try writeOpaquePNG(image, size: entry.legacyPx, to: dir.appendingPathComponent("ic_launcher.png"))
    try writeAdaptiveForegroundPNG(image, size: entry.adaptivePx, to: dir.appendingPathComponent("ic_launcher_foreground.png"))
}

// 3. Flutter in-app brand badge (titlebar, wizard header, About dialog).
let brandAsset = root.appendingPathComponent("app/assets/icons/brand/mobile_slicer_icon.png")
try writeOpaquePNG(image, size: 256, to: brandAsset)

print("Packaged \(writtenIOS.count) iOS icons, \(androidDensities.count) Android launcher + adaptive icons, and Flutter brand asset from \(source.lastPathComponent)")
