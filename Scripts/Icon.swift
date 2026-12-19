#!/usr/bin/env swift
import AppKit
import ImageIO
import UniformTypeIdentifiers

// Build-time only. The two top-level groups in Design/Mark.svg are the
// editable source for every icon size, including the Retina variants.
enum IconError: Error {
    case missingLayer(String), invalidBitmap, writeFailed(String)
}

guard CommandLine.arguments.count == 2 else {
    FileHandle.standardError.write(Data("Usage: swift Scripts/Icon.swift AppIcon.iconset\n".utf8))
    exit(2)
}
let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .deletingLastPathComponent().appendingPathComponent("Design/Mark.svg")
let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let space = CGColorSpace(name: CGColorSpace.sRGB)!

// AppKit's SVG renderer skips some filters. Render the layers separately
// and use Core Graphics for the shadows so the exported tile has depth.
func layer(_ name: String) throws -> NSImage {
    let document = try XMLDocument(contentsOf: source, options: [.nodeLoadExternalEntitiesNever])
    let groups = document.rootElement()?.children?.compactMap { $0 as? XMLElement }
        .filter { $0.localName == "g" } ?? []
    guard let chosen = groups.first(where: { $0.attribute(forName: "id")?.stringValue == name }) else {
        throw IconError.missingLayer(name)
    }
    for group in groups where group !== chosen { group.detach() }
    chosen.removeAttribute(forName: "filter")
    guard let image = NSImage(data: document.xmlData) else { throw IconError.missingLayer(name) }
    image.cacheMode = .never
    return image
}

func bitmap(_ pixels: Int) throws -> CGContext {
    guard let context = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8,
        bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { throw IconError.invalidBitmap }
    context.interpolationQuality = .high
    return context
}

func masterArtwork() throws -> CGImage {
    let side = 2048
    let context = try bitmap(side)
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
    let bounds = CGRect(x: 0, y: 0, width: side, height: side)
    func composite(_ image: NSImage, offset: CGSize, blur: CGFloat, shadow: CGColor) {
        context.saveGState()
        context.setShadow(offset: offset, blur: blur, color: shadow)
        context.beginTransparencyLayer(auxiliaryInfo: nil)
        image.draw(in: bounds)
        context.endTransparencyLayer()
        context.restoreGState()
    }
    try composite(layer("Terracotta"), offset: CGSize(width: 0, height: -26), blur: 64,
        shadow: CGColor(srgbRed: 0.216, green: 0.086, blue: 0.059, alpha: 0.28))
    try composite(layer("Fold"), offset: CGSize(width: 2, height: -24), blur: 52,
        shadow: CGColor(srgbRed: 0.576, green: 0.149, blue: 0, alpha: 0.34))
    guard let result = context.makeImage() else { throw IconError.invalidBitmap }
    return result
}

let master = try masterArtwork()
try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = points * scale
        let context = try bitmap(pixels)
        context.draw(master, in: CGRect(x: 0, y: 0, width: pixels, height: pixels))
        let suffix = scale == 1 ? "" : "@2x"
        let file = output.appendingPathComponent("icon_\(points)x\(points)\(suffix).png")
        guard let result = context.makeImage(), let destination = CGImageDestinationCreateWithURL(
            file as CFURL, UTType.png.identifier as CFString, 1, nil)
        else { throw IconError.writeFailed(file.path) }
        let metadata = [kCGImagePropertyDPIWidth: 72 * scale, kCGImagePropertyDPIHeight: 72 * scale]
        CGImageDestinationAddImage(destination, result, metadata as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw IconError.writeFailed(file.path) }
    }
}
