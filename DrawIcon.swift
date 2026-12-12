import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let destinationURL = URL(fileURLWithPath: CommandLine.arguments[1])
let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!

func icon(at size: Int) -> CGImage {
    let context = CGContext(
        data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
        space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!
    let scale = CGFloat(size) / 1024
    context.scaleBy(x: scale, y: scale)
    let tile = CGPath(roundedRect: CGRect(x: 94, y: 94, width: 836, height: 836),
                      cornerWidth: 185, cornerHeight: 185, transform: nil)

    context.saveGState()
    context.addPath(tile)
    context.clip()
    let colors = [
        CGColor(red: 0.155, green: 0.322, blue: 0.246, alpha: 1),
        CGColor(red: 0.050, green: 0.095, blue: 0.083, alpha: 1)
    ]
    let gradient = CGGradient(colorsSpace: colorSpace, colors: colors as CFArray, locations: nil)!
    context.drawLinearGradient(gradient, start: CGPoint(x: 125, y: 860), end: CGPoint(x: 890, y: 165), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    context.restoreGState()

    context.setStrokeColor(CGColor(red: 0.54, green: 0.82, blue: 0.66, alpha: 0.24))
    context.addPath(tile)
    context.setLineWidth(7)
    context.strokePath()

    context.setStrokeColor(CGColor(red: 0.65, green: 0.95, blue: 0.76, alpha: 1))
    context.setLineWidth(67)
    context.setLineCap(.round)
    context.addArc(center: CGPoint(x: 512, y: 477), radius: 220, startAngle: .pi * 0.72, endAngle: .pi * 2.28, clockwise: false)
    context.strokePath()
    context.move(to: CGPoint(x: 512, y: 732))
    context.addLine(to: CGPoint(x: 512, y: 519))
    context.strokePath()
    return context.makeImage()!
}

func lengthField(_ size: Int) -> Data {
    var encoded = UInt32(size).bigEndian
    return withUnsafeBytes(of: &encoded) { Data($0) }
}

// An ICNS file contains a size followed by entries with four-byte type codes and PNG data.
let sizes = [("icp4", 16), ("icp5", 32), ("ic07", 128), ("ic08", 256), ("ic09", 512), ("ic10", 1024)]
var entries = Data()
for (type, pixels) in sizes {
    let png = NSMutableData()
    let destination = CGImageDestinationCreateWithData(png, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, icon(at: pixels), nil)
    guard CGImageDestinationFinalize(destination) else { exit(EXIT_FAILURE) }
    entries.append(Data(type.utf8))
    entries.append(lengthField(png.length + 8))
    entries.append(png as Data)
}

var file = Data("icns".utf8)
file.append(lengthField(entries.count + 8))
file.append(entries)
try file.write(to: destinationURL)
