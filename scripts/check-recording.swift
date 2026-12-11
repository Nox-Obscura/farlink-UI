import AVFoundation
import Foundation

@main
struct CheckRecording {
    static func main() async throws {
        let file = URL(fileURLWithPath: CommandLine.arguments[1])
        let asset = AVURLAsset(url: file)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        ])
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? CocoaError(.fileReadCorruptFile) }
        var count = 0
        var first: Double?
        var last = 0.0
        var blank: [Double] = []
        while let sample = output.copyNextSampleBuffer(), let picture = CMSampleBufferGetImageBuffer(sample) {
            let time = CMSampleBufferGetPresentationTimeStamp(sample).seconds
            if first == nil { first = time }
            last = time
            count += 1
            CVPixelBufferLockBaseAddress(picture, .readOnly)
            if !visibleText(picture) { blank.append(time) }
            CVPixelBufferUnlockBaseAddress(picture, .readOnly)
        }
        let duration = last - (first ?? last)
        let fps = Double(max(0, count - 1)) / max(0.001, duration)
        print(String(format: "frames=%d duration=%.3f effectiveFPS=%.2f blankFrames=%d", count, duration, fps, blank.count))
        if !blank.isEmpty { print("Blank frame times: \(blank.prefix(40))") }
        if reader.status != .completed || count < 150 || fps < 29.5 || !blank.isEmpty { exit(1) }
    }

    private static func visibleText(_ picture: CVPixelBuffer) -> Bool {
        guard let bytes = CVPixelBufferGetBaseAddress(picture)?.assumingMemoryBound(to: UInt8.self) else { return false }
        let width = CVPixelBufferGetWidth(picture)
        let height = CVPixelBufferGetHeight(picture)
        let strideBytes = CVPixelBufferGetBytesPerRow(picture)
        var ink = 0
        var paper = 0
        var samples = 0
        // Exclude keyboard, composer, banners, navigation and scroll button.
        for y in stride(from: height * 19 / 100, to: height * 78 / 100, by: 4) {
            for x in stride(from: width * 7 / 100, to: width * 93 / 100, by: 4) {
                let i = y * strideBytes + x * 4
                samples += 1
                // Count both black body text and teal user text on a tinted bubble.
                let luminance = (19 * Int(bytes[i]) + 183 * Int(bytes[i + 1]) + 54 * Int(bytes[i + 2])) / 256
                if luminance > 195 { paper += 1 }
                if luminance < 175 { ink += 1 }
            }
        }
        return ink >= 32 && paper > samples / 4
    }
}
