// Draws the logo: a thermometer with lines around it, like the height lines on a map.
//
//   swiftc -O scripts/logo.swift -o /tmp/logo
//   /tmp/logo icon AppIcon.png                 the app icon, 1024 px. build.sh does this.
//   /tmp/logo banner docs/images/banner.png    the banner of the README, 1660 x 300 px
//
// Each pixel gets a height: its distance from the thermometer, smoothed, plus a bump that makes
// the lines uneven. A line is drawn where the height is in one of the fixed ranges.
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let black = 0x0A0A0B, edgeGray = 0x2A2C36, cream = 0xF3E8CF
/// Line colors from the outer lines to the thermometer.
let stops = [0x2A2C36, 0x6E4A1C, 0xB07A30, 0xD49A4A, 0xE5B570, cream]

func parts(_ h: Int) -> [Double] { [Double((h >> 16) & 255) / 255, Double((h >> 8) & 255) / 255, Double(h & 255) / 255] }
func rgb(_ h: Int) -> CGColor { let p = parts(h); return CGColor(srgbRed: p[0], green: p[1], blue: p[2], alpha: 1) }
/// The color between the stops, t from 0 to 1.
func ramp(_ t: Double) -> [Double] {
    let x = max(0, min(0.9999, t)) * Double(stops.count - 1)
    let i = Int(x), f = x - Double(i)
    let a = parts(stops[i]), b = parts(stops[i + 1])
    return [a[0] + (b[0] - a[0]) * f, a[1] + (b[1] - a[1]) * f, a[2] + (b[2] - a[2]) * f]
}
func smooth(_ t: Double) -> Double { let c = max(0, min(1, t)); return c * c * (3 - 2 * c) }

// All sizes below are in logo points. The logo is 1024 x 1024 points, y goes up.

/// Distance to the thermometer: a bulb and a tube with a round top. Negative inside.
func thermometer(_ x: Double, _ y: Double) -> Double {
    let t = max(0, min(1, (y - 372) / 328))
    return min(hypot(x - 512, y - 372) - 60, hypot(x - 512, y - 372 - t * 328) - 25)
}
/// Smooth bumps between -1 and 1.
func bumps(_ x: Double, _ y: Double) -> Double {
    0.45 * sin(x * 0.009 + 1.3) * cos(y * 0.0075 + 0.4) + 0.3 * sin((x + y) * 0.0065 + 2.1) + 0.25 * sin(x * 0.014 - y * 0.011 + 0.5)
}
let bumpSize = 65.0, blurRadius = 30.0, gap = 38.0
/// The lines: from which height to which height, and the color. The outer lines are thinner.
/// The color reaches the darkest one at line number `darkAt`.
func makeLines(count: Int, darkAt: Double) -> [(from: Double, to: Double, color: [Double])] {
    var all: [(Double, Double, [Double])] = [], from = gap
    for k in 0..<count {
        let width = max(9, 24 - Double(k) * 1.5)
        all.append((from, from + width, ramp(1 - Double(k + 1) / darkAt)))
        from += width + gap
    }
    return all
}

func context(_ w: Int, _ h: Int) -> CGContext {
    CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
}

/// Averages each value with its neighbors up to `radius` away, three times, in both directions.
func blurred(_ f: [Double], _ w: Int, _ h: Int, radius: Int) -> [Double] {
    var a = f, b = f
    for _ in 0..<3 {
        for horizontal in [true, false] {
            let count = horizontal ? h : w, length = horizontal ? w : h
            for line in 0..<count {
                func at(_ i: Int) -> Double { let j = max(0, min(length - 1, i)); return horizontal ? a[line * w + j] : a[j * w + line] }
                var sum = 0.0
                for i in -radius...radius { sum += at(i) }
                for i in 0..<length {
                    if horizontal { b[line * w + i] = sum / Double(2 * radius + 1) } else { b[i * w + line] = sum / Double(2 * radius + 1) }
                    sum += at(i + radius + 1) - at(i - radius)
                }
            }
            swap(&a, &b)
        }
    }
    return a
}

/// Draws the thermometer and its lines on black, `w` x `h` pixels.
/// Logo point (0, 0) is at pixel (`left`, `bottom`), counted from the bottom left, and one point is `scale` pixels.
func drawing(_ w: Int, _ h: Int, left: Double, bottom: Double, scale: Double,
             lines: [(from: Double, to: Double, color: [Double])]) -> CGImage {
    func point(_ col: Double, _ row: Double) -> (Double, Double) { ((col - left) / scale, (Double(h) - row - bottom) / scale) }
    // Heights on a grid of one value per pixel. Row 0 is the top.
    var height = [Double](repeating: 0, count: w * h)
    for row in 0..<h { for col in 0..<w {
        let p = point(Double(col) + 0.5, Double(row) + 0.5)
        height[row * w + col] = thermometer(p.0, p.1)
    } }
    // Close to the thermometer the lines follow it exactly. Further out the smoothed distance is used.
    let soft = blurred(height, w, h, radius: Int(blurRadius * scale))
    for row in 0..<h { for col in 0..<w {
        let i = row * w + col, v = height[i]
        guard v > 0 else { continue }
        let p = point(Double(col) + 0.5, Double(row) + 0.5)
        height[i] = v + smooth((v - 12) / 110) * (soft[i] - v) + bumpSize * smooth(v / 300) * bumps(p.0, p.1)
    } }
    // Four samples per pixel make the edges smooth.
    let big = context(w * 2, h * 2), bg = parts(black)
    let px = big.data!.bindMemory(to: UInt8.self, capacity: w * h * 16)
    for row in 0..<(h * 2) {
        let fy = max(0, min(Double(h - 1) - 0.001, (Double(row) + 0.5) / 2 - 0.5)), y0 = Int(fy), ty = fy - Double(y0)
        for col in 0..<(w * 2) {
            let fx = max(0, min(Double(w - 1) - 0.001, (Double(col) + 0.5) / 2 - 0.5)), x0 = Int(fx), tx = fx - Double(x0)
            let i = y0 * w + x0
            let v = (height[i] * (1 - tx) + height[i + 1] * tx) * (1 - ty) + (height[i + w] * (1 - tx) + height[i + w + 1] * tx) * ty
            var c = bg
            if v <= 0 {
                c = parts(cream)
            } else if let line = lines.first(where: { v < $0.to }), v >= line.from {
                c = line.color
            }
            let p = (row * w * 2 + col) * 4
            px[p] = UInt8(c[0] * 255); px[p + 1] = UInt8(c[1] * 255); px[p + 2] = UInt8(c[2] * 255); px[p + 3] = 255
        }
    }
    return big.makeImage()!
}

/// The app icon. The rounded square has the size and place of a standard macOS app icon.
func icon() -> CGImage {
    let g = context(1024, 1024)
    g.interpolationQuality = .high
    let square = CGRect(x: 100, y: 100, width: 824, height: 824)
    g.saveGState()
    g.addPath(CGPath(roundedRect: square, cornerWidth: 185, cornerHeight: 185, transform: nil)); g.clip()
    g.draw(drawing(1024, 1024, left: 0, bottom: 0, scale: 1, lines: makeLines(count: 18, darkAt: 11)), in: CGRect(x: 0, y: 0, width: 1024, height: 1024))
    g.restoreGState()
    g.addPath(CGPath(roundedRect: square.insetBy(dx: 2, dy: 2), cornerWidth: 183, cornerHeight: 183, transform: nil))
    g.setStrokeColor(rgb(edgeGray)); g.setLineWidth(4); g.strokePath()
    return g.makeImage()!
}

/// The banner: the logo without the rounded square, with lines up to the left and right edges.
func banner() -> CGImage {
    let w = 1660, h = 300, scale = 0.46
    let g = context(w, h)
    g.interpolationQuality = .high
    let all = CGRect(x: 0, y: 0, width: w, height: h)
    g.addPath(CGPath(roundedRect: all, cornerWidth: 28, cornerHeight: 28, transform: nil)); g.clip()
    g.draw(drawing(w, h, left: Double(w) / 2 - 512 * scale, bottom: Double(h) / 2 - 518 * scale, scale: scale,
                   lines: makeLines(count: 60, darkAt: 30)), in: all)
    return g.makeImage()!
}

let arguments = CommandLine.arguments
guard arguments.count == 3, ["icon", "banner"].contains(arguments[1]) else {
    print("usage: logo icon|banner <file.png>")
    exit(1)
}
let image = arguments[1] == "icon" ? icon() : banner()
let destination = CGImageDestinationCreateWithURL(URL(fileURLWithPath: arguments[2]) as CFURL, UTType.png.identifier as CFString, 1, nil)!
CGImageDestinationAddImage(destination, image, nil)
guard CGImageDestinationFinalize(destination) else { print("could not write \(arguments[2])"); exit(1) }
