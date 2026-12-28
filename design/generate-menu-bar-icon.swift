// Run from the repository root:
// swift -module-cache-path .build/icon-module-cache design/generate-menu-bar-icon.swift
import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

// A monochrome sheep with a wool crown, floppy ears and an open face.
// Native vector geometry keeps the menu bar icon crisp on Retina displays.
func drawSheep(in context: CGContext) {
    context.setFillColor(CGColor(gray: 0, alpha: 1))

    let leftEar = CGMutablePath()
    leftEar.move(to: CGPoint(x: 5.5, y: 8.7))
    leftEar.addCurve(to: CGPoint(x: 0.7, y: 8.4), control1: CGPoint(x: 3.7, y: 7.6), control2: CGPoint(x: 1.8, y: 7.5))
    leftEar.addCurve(to: CGPoint(x: 5.7, y: 12.8), control1: CGPoint(x: 0.1, y: 11.3), control2: CGPoint(x: 2.8, y: 13.8))
    leftEar.closeSubpath()
    context.addPath(leftEar)
    context.fillPath()
    context.saveGState()
    context.translateBy(x: 20, y: 0)
    context.scaleBy(x: -1, y: 1)
    context.addPath(leftEar)
    context.fillPath()
    context.restoreGState()

    // Join the wool lobes to the forehead without gaps at small sizes.
    context.fill(CGRect(x: 5.2, y: 5.5, width: 9.6, height: 2.3))

    let face = CGMutablePath()
    face.move(to: CGPoint(x: 5.2, y: 7.3))
    face.addCurve(to: CGPoint(x: 10, y: 18.3), control1: CGPoint(x: 5.1, y: 14.5), control2: CGPoint(x: 6.5, y: 18.3))
    face.addCurve(to: CGPoint(x: 14.8, y: 7.3), control1: CGPoint(x: 13.5, y: 18.3), control2: CGPoint(x: 14.9, y: 14.5))
    face.closeSubpath()
    face.addRoundedRect(in: CGRect(x: 6.7, y: 8, width: 6.6, height: 8.6), cornerWidth: 3.3, cornerHeight: 3.3)
    context.addPath(face)
    context.drawPath(using: .eoFill)

    for (x, y, radius) in [(5.7, 7.0, 2.3), (6.5, 4.5, 2.6), (10.0, 3.6, 2.7), (13.5, 4.5, 2.6), (14.3, 7.0, 2.3)] {
        context.fillEllipse(in: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2))
    }
    for x in [7.5, 11.0] {
        context.fillEllipse(in: CGRect(x: x, y: 10.3, width: 1.5, height: 1.8))
    }
    context.fillEllipse(in: CGRect(x: 9.3, y: 13.7, width: 1.4, height: 1.0))
}

let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let pdfURL = root.appendingPathComponent("SheepTune/Assets.xcassets/MenuBarSheep.imageset/menu-bar-sheep.pdf")
var bounds = CGRect(x: 0, y: 0, width: 20, height: 20)
guard let pdf = CGContext(pdfURL as CFURL, mediaBox: &bounds, nil) else { fatalError("Cannot create icon PDF") }
pdf.beginPDFPage(nil)
pdf.translateBy(x: 0, y: 20)
pdf.scaleBy(x: 1, y: -1)
drawSheep(in: pdf)
pdf.endPDFPage()
pdf.closePDF()

let previewURL = root.appendingPathComponent(".build/menu-bar-sheep-preview.png")
guard let bitmap = CGContext(data: nil, width: 200, height: 200, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { fatalError("Cannot create preview") }
bitmap.setFillColor(CGColor(gray: 1, alpha: 1))
bitmap.fill(CGRect(x: 0, y: 0, width: 200, height: 200))
bitmap.translateBy(x: 0, y: 200)
bitmap.scaleBy(x: 10, y: -10)
drawSheep(in: bitmap)
guard let image = bitmap.makeImage(), let output = CGImageDestinationCreateWithURL(previewURL as CFURL, UTType.png.identifier as CFString, 1, nil) else { fatalError("Cannot export preview") }
CGImageDestinationAddImage(output, image, nil)
guard CGImageDestinationFinalize(output) else { fatalError("Cannot save preview") }
print("Created \(pdfURL.path)")
