import CoreGraphics
import Foundation
import ImageIO
@preconcurrency import Vision

public struct VisualIndexer: Sendable {
    public init() {}

    public func analyzeImage(at url: URL) async -> VisualAnalysis? {
        await Task.detached(priority: .utility) {
            guard let cgImage = Self.loadDownsampledCGImage(at: url, maxPixelSize: 512) else {
                return nil
            }

            let colorProfile = Self.extractColorProfile(from: cgImage)
            let visionResult = Self.runVisionAnalysis(on: cgImage)

            return VisualAnalysis(
                labels: visionResult.labels,
                colorTags: colorProfile.tags,
                averageBrightness: colorProfile.brightness,
                averageSaturation: colorProfile.saturation,
                featurePrintData: visionResult.featurePrintData,
                analyzedAt: Date()
            )
        }.value
    }

    public static func distanceBetween(featurePrintData lhs: Data, and rhs: Data) -> Float? {
        guard let obs1 = try? NSKeyedUnarchiver.unarchivedObject(ofClass: VNFeaturePrintObservation.self, from: lhs),
              let obs2 = try? NSKeyedUnarchiver.unarchivedObject(ofClass: VNFeaturePrintObservation.self, from: rhs) else {
            return nil
        }
        var distance: Float = 0
        do {
            try obs1.computeDistance(&distance, to: obs2)
            return distance
        } catch {
            return nil
        }
    }

    private static func loadDownsampledCGImage(at url: URL, maxPixelSize: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
            return nil
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    private static func runVisionAnalysis(on cgImage: CGImage) -> (labels: [String], featurePrintData: Data?) {
        let classifyRequest = VNClassifyImageRequest()
        let featureRequest = VNGenerateImageFeaturePrintRequest()

        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        do {
            try handler.perform([classifyRequest, featureRequest])
        } catch {
            return ([], nil)
        }

        let labels: [String] = (classifyRequest.results ?? [])
            .filter { $0.confidence >= 0.12 }
            .sorted { $0.confidence > $1.confidence }
            .prefix(12)
            .map { $0.identifier.replacingOccurrences(of: "_", with: " ").lowercased() }

        var archivedFeaturePrint: Data?
        if let featureObservation = featureRequest.results?.first {
            archivedFeaturePrint = try? NSKeyedArchiver.archivedData(
                withRootObject: featureObservation,
                requiringSecureCoding: true
            )
        }

        return (labels, archivedFeaturePrint)
    }

    public struct ColorProfile: Sendable {
        public let tags: [String]
        public let brightness: Double
        public let saturation: Double
    }

    public static func extractColorProfile(from cgImage: CGImage) -> ColorProfile {
        let size = 24
        var buffer = [UInt8](repeating: 0, count: size * size * 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue

        guard let context = CGContext(
            data: &buffer,
            width: size,
            height: size,
            bitsPerComponent: 8,
            bytesPerRow: size * 4,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            return ColorProfile(tags: [], brightness: 0.5, saturation: 0.5)
        }

        context.interpolationQuality = .medium
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: size, height: size))

        var totalBrightness = 0.0
        var totalSaturation = 0.0
        var count = 0

        var hueBuckets: [String: Int] = [:]
        var neutralDark = 0
        var neutralMid = 0
        var neutralLight = 0

        for i in stride(from: 0, to: buffer.count, by: 4) {
            let a = Double(buffer[i + 3]) / 255.0
            if a < 0.15 { continue }

            let r = Double(buffer[i]) / 255.0
            let g = Double(buffer[i + 1]) / 255.0
            let b = Double(buffer[i + 2]) / 255.0

            let maxC = max(r, g, b)
            let minC = min(r, g, b)
            let delta = maxC - minC

            let brightness = maxC
            let saturation = maxC > 0 ? (delta / maxC) : 0

            totalBrightness += brightness
            totalSaturation += saturation
            count += 1

            if saturation < 0.14 {
                if brightness < 0.25 {
                    neutralDark += 1
                } else if brightness > 0.80 {
                    neutralLight += 1
                } else {
                    neutralMid += 1
                }
            } else if delta > 0 {
                var hue: Double
                if maxC == r {
                    hue = ((g - b) / delta).truncatingRemainder(dividingBy: 6)
                } else if maxC == g {
                    hue = (b - r) / delta + 2
                } else {
                    hue = (r - g) / delta + 4
                }
                hue *= 60
                if hue < 0 { hue += 360 }

                let colorName = bucketName(forHue: hue)
                hueBuckets[colorName, default: 0] += 1
            }
        }

        guard count > 0 else {
            return ColorProfile(tags: [], brightness: 0.5, saturation: 0.5)
        }

        let avgBrightness = totalBrightness / Double(count)
        let avgSaturation = totalSaturation / Double(count)
        var tags: [String] = []

        let sortedHues = hueBuckets.sorted { $0.value > $1.value }
        for (name, hits) in sortedHues.prefix(2) {
            if Double(hits) / Double(count) >= 0.10 {
                tags.append(name)
            }
        }

        let neutralRatio = Double(neutralDark + neutralMid + neutralLight) / Double(count)
        if avgSaturation < 0.15 && neutralRatio > 0.72 {
            tags.append("モノクロ")
        }
        if avgBrightness < 0.34 {
            tags.append("暗い")
            tags.append("夜")
        } else if avgBrightness > 0.75 {
            tags.append("明るい")
        }

        if avgSaturation > 0.55 {
            tags.append("鮮やか")
        } else if avgSaturation < 0.25 {
            tags.append("淡い")
        }

        // Warm / Cool hint
        let warmCount = (hueBuckets["赤"] ?? 0) + (hueBuckets["橙"] ?? 0) + (hueBuckets["黄"] ?? 0) + (hueBuckets["桃"] ?? 0)
        let coolCount = (hueBuckets["青"] ?? 0) + (hueBuckets["水色"] ?? 0) + (hueBuckets["紫"] ?? 0)
        if warmCount > coolCount * 2 && Double(warmCount) / Double(count) > 0.18 {
            tags.append("暖色")
        } else if coolCount > warmCount * 2 && Double(coolCount) / Double(count) > 0.18 {
            tags.append("寒色")
        }

        return ColorProfile(
            tags: Array(NSOrderedSet(array: tags)) as? [String] ?? tags,
            brightness: avgBrightness,
            saturation: avgSaturation
        )
    }

    private static func bucketName(forHue hue: Double) -> String {
        switch hue {
        case 0..<18, 342...360: return "赤"
        case 18..<44: return "橙"
        case 44..<72: return "黄"
        case 72..<162: return "緑"
        case 162..<202: return "水色"
        case 202..<255: return "青"
        case 255..<300: return "紫"
        default: return "桃"
        }
    }
}
