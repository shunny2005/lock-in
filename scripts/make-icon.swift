// Draws the Lock In app icon (1024x1024 PNG). Usage: swift scripts/make-icon.swift out.png
import AppKit

let size: CGFloat = 1024
let image = NSImage(size: NSSize(width: size, height: size))
image.lockFocus()
let ctx = NSGraphicsContext.current!.cgContext

// macOS icon grid: the tile is 824pt inside the 1024pt canvas.
let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
let tilePath = CGPath(roundedRect: tile, cornerWidth: 184, cornerHeight: 184, transform: nil)
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -14), blur: 30, color: NSColor.black.withAlphaComponent(0.45).cgColor)
ctx.addPath(tilePath); ctx.setFillColor(NSColor(red: 0.07, green: 0.08, blue: 0.10, alpha: 1).cgColor); ctx.fillPath()
ctx.restoreGState()

ctx.saveGState()
ctx.addPath(tilePath); ctx.clip()
let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [
    NSColor(red: 0.13, green: 0.15, blue: 0.19, alpha: 1).cgColor,
    NSColor(red: 0.05, green: 0.06, blue: 0.08, alpha: 1).cgColor] as CFArray, locations: [0, 1])!
ctx.drawLinearGradient(gradient, start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: [])
ctx.restoreGState()

// Thin inner edge
ctx.addPath(tilePath); ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.08).cgColor); ctx.setLineWidth(3); ctx.strokePath()

// Lock: shackle first, then body over it.
let white = NSColor(white: 0.96, alpha: 1).cgColor
let accent = NSColor(red: 0.30, green: 0.85, blue: 0.62, alpha: 1).cgColor
ctx.setStrokeColor(white); ctx.setLineWidth(58); ctx.setLineCap(.round)
let shackle = CGMutablePath()
shackle.move(to: CGPoint(x: 400, y: 520))
shackle.addLine(to: CGPoint(x: 400, y: 600))
shackle.addArc(center: CGPoint(x: 512, y: 600), radius: 112, startAngle: .pi, endAngle: 0, clockwise: true)
shackle.addLine(to: CGPoint(x: 624, y: 520))
ctx.addPath(shackle); ctx.strokePath()

let body = CGRect(x: 322, y: 300, width: 380, height: 270)
ctx.addPath(CGPath(roundedRect: body, cornerWidth: 62, cornerHeight: 62, transform: nil))
ctx.setFillColor(white); ctx.fillPath()

// Keyhole
ctx.setFillColor(NSColor(red: 0.07, green: 0.08, blue: 0.10, alpha: 1).cgColor)
ctx.fillEllipse(in: CGRect(x: 512 - 38, y: 405, width: 76, height: 76))
ctx.addPath(CGPath(roundedRect: CGRect(x: 512 - 17, y: 340, width: 34, height: 80), cornerWidth: 12, cornerHeight: 12, transform: nil))
ctx.fillPath()
// Accent dot: "locked in"
ctx.setFillColor(accent)
ctx.fillEllipse(in: CGRect(x: 512 - 14, y: 438, width: 28, height: 28))

image.unlockFocus()
let rep = NSBitmapImageRep(data: image.tiffRepresentation!)!
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
