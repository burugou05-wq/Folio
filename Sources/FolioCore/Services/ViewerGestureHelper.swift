import CoreGraphics
import Foundation

/// Math and gesture accumulators for viewer wheel/pinch zoom and horizontal trackpad page swiping.
public enum ViewerGestureHelper {
    public static let minZoomScale: CGFloat = 0.5
    public static let maxZoomScale: CGFloat = 4.0

    public static func computeWheelZoomScale(
        currentScale: CGFloat,
        wheelDelta: CGFloat,
        minScale: CGFloat = minZoomScale,
        maxScale: CGFloat = maxZoomScale
    ) -> CGFloat {
        let clamped = min(max(currentScale, minScale), maxScale)
        guard wheelDelta != 0 else { return clamped }
        let factor = exp(wheelDelta / 120.0 * 0.14)
        return min(max(clamped * factor, minScale), maxScale)
    }

    /// Accumulates continuous horizontal trackpad scroll deltas into discrete page turns (+1 next, -1 prev, 0 none).
    public final class HorizontalSwipeAccumulator {
        private let threshold: CGFloat
        private let resetIdleMs: Int64
        private let cooldownMs: Int64

        private var accumulated: CGFloat = 0
        private var lastEventMs: Int64 = -10_000
        private var lastFlipMs: Int64 = -10_000

        public init(threshold: CGFloat = 65, resetIdleMs: Int64 = 350, cooldownMs: Int64 = 300) {
            self.threshold = threshold
            self.resetIdleMs = resetIdleMs
            self.cooldownMs = cooldownMs
        }

        public func reset() {
            accumulated = 0
        }

        /// Feeds a horizontal scroll delta (positive = swipe left / next page, negative = swipe right / prev page).
        public func feed(delta: CGFloat, nowMs: Int64) -> Int {
            guard delta != 0 else { return 0 }

            if nowMs - lastFlipMs < cooldownMs {
                accumulated = 0
                lastEventMs = nowMs
                return 0
            }

            if nowMs - lastEventMs > resetIdleMs ||
                (accumulated != 0 && (delta > 0) != (accumulated > 0)) {
                accumulated = 0
            }

            accumulated += delta
            lastEventMs = nowMs

            if abs(accumulated) >= threshold {
                let direction = accumulated > 0 ? 1 : -1
                accumulated = 0
                lastFlipMs = nowMs
                return direction
            }

            return 0
        }
    }
}
