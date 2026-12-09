import AppKit
import Darwin

func hasVisibleContent(_ filename: String) -> Bool {
    guard let source = NSImage(contentsOfFile: filename),
          let data = source.tiffRepresentation,
          let bitmap = NSBitmapImageRep(data: data) else { return false }
    let width = bitmap.pixelsWide
    let height = bitmap.pixelsHigh
    guard min(width, height) >= 1080, max(width, height) >= 2000 else { return false }
    var low: CGFloat = 1
    var high: CGFloat = 0
    for y in stride(from: height / 12, to: height * 11 / 12, by: 7) {
        for x in stride(from: 3, to: width, by: 7) {
            guard let pixel = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
            let luminance = (pixel.redComponent + pixel.greenComponent + pixel.blueComponent) / 3
            low = min(low, luminance)
            high = max(high, luminance)
            if high - low > 0.16 { return true }
        }
    }
    return false
}

exit(CommandLine.arguments.count == 2 && hasVisibleContent(CommandLine.arguments[1]) ? 0 : 1)
