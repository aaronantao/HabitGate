// Turns Icon/source.webp (a tile on a white background) into a macOS icon:
// crops the tile, clips it to a squircle with a transparent surround, and places it on the 1024 icon grid.
// Usage: swift Icon/fit-icon.swift Icon/source.webp Icon/icon-1024.png
import AppKit
let src = NSImage(contentsOfFile: CommandLine.arguments[1])!
var r = CGRect(origin: .zero, size: src.size)
let cg = src.cgImage(forProposedRect: &r, context: nil, hints: nil)!
// Tile bounds measured in the 1254px source (top-left origin), inset slightly to drop its baked-in edge shadow.
let tile = cg.cropping(to: CGRect(x: 167, y: 170, width: 917, height: 917))!

let S = 1024, cs = CGColorSpace(name: CGColorSpace.sRGB)!
let ctx = CGContext(data: nil, width: S, height: S, bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
ctx.interpolationQuality = .high
let dst = CGRect(x: 100, y: 100, width: 824, height: 824)
let shape = CGPath(roundedRect: dst, cornerWidth: 185, cornerHeight: 185, transform: nil)
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 26, color: CGColor(gray: 0, alpha: 0.28))
ctx.addPath(shape); ctx.setFillColor(CGColor(gray: 0.97, alpha: 1)); ctx.fillPath()
ctx.restoreGState()
ctx.addPath(shape); ctx.clip()
ctx.draw(tile, in: dst.insetBy(dx: -4, dy: -4))
let rep = NSBitmapImageRep(cgImage: ctx.makeImage()!)
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[2]))
print("wrote", CommandLine.arguments[2])
