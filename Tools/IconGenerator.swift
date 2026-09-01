import AppKit
import Foundation

guard CommandLine.arguments.count == 2 else { exit(2) }
let output = CommandLine.arguments[1]
let size = NSSize(width: 1024, height: 1024)
let image = NSImage(size: size)

image.lockFocus()
guard let context = NSGraphicsContext.current?.cgContext else { exit(3) }

let outer = NSBezierPath(roundedRect: NSRect(x: 52, y: 52, width: 920, height: 920), xRadius: 220, yRadius: 220)
let background = NSGradient(colors: [
    NSColor(red: 0.025, green: 0.035, blue: 0.065, alpha: 1),
    NSColor(red: 0.075, green: 0.055, blue: 0.15, alpha: 1)
])!
background.draw(in: outer, angle: -55)

context.saveGState()
outer.addClip()
let glow = NSGradient(colors: [
    NSColor(red: 0.22, green: 0.86, blue: 1, alpha: 0.46),
    NSColor(red: 0.4, green: 0.2, blue: 1, alpha: 0)
])!
glow.draw(fromCenter: NSPoint(x: 780, y: 810), radius: 0, toCenter: NSPoint(x: 780, y: 810), radius: 620, options: [])
context.restoreGState()

let border = outer.copy() as! NSBezierPath
NSColor.white.withAlphaComponent(0.15).setStroke()
border.lineWidth = 12
border.stroke()

let graph = NSBezierPath()
graph.move(to: NSPoint(x: 165, y: 330))
graph.line(to: NSPoint(x: 320, y: 430))
graph.line(to: NSPoint(x: 435, y: 395))
graph.line(to: NSPoint(x: 560, y: 585))
graph.line(to: NSPoint(x: 700, y: 530))
graph.line(to: NSPoint(x: 850, y: 700))
graph.lineCapStyle = .round
graph.lineJoinStyle = .round
graph.lineWidth = 34
NSColor(red: 0.36, green: 0.88, blue: 1, alpha: 0.95).setStroke()
graph.stroke()

let bolt = NSBezierPath()
bolt.move(to: NSPoint(x: 553, y: 835))
bolt.line(to: NSPoint(x: 386, y: 570))
bolt.line(to: NSPoint(x: 528, y: 585))
bolt.line(to: NSPoint(x: 450, y: 348))
bolt.line(to: NSPoint(x: 685, y: 662))
bolt.line(to: NSPoint(x: 540, y: 645))
bolt.close()
NSColor.white.setFill()
bolt.fill()

image.unlockFocus()
guard let tiff = image.tiffRepresentation,
      let bitmap = NSBitmapImageRep(data: tiff),
      let png = bitmap.representation(using: .png, properties: [:]) else { exit(4) }
try png.write(to: URL(fileURLWithPath: output), options: .atomic)
