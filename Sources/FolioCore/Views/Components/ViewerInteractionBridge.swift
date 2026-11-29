import AppKit
import SwiftUI

/// Bridges AppKit scroll-wheel zoom, trackpad horizontal swipe page turns, and drag-to-pan onto SwiftUI ScrollViews.
public struct ViewerInteractionBridge: NSViewRepresentable {
    public let isSinglePageMode: Bool
    public let zoomScale: CGFloat
    public let onWheelZoom: @MainActor (CGFloat) -> Void
    public let onTurnPage: @MainActor (Int) -> Void

    public init(
        isSinglePageMode: Bool,
        zoomScale: CGFloat,
        onWheelZoom: @escaping @MainActor (CGFloat) -> Void,
        onTurnPage: @escaping @MainActor (Int) -> Void
    ) {
        self.isSinglePageMode = isSinglePageMode
        self.zoomScale = zoomScale
        self.onWheelZoom = onWheelZoom
        self.onTurnPage = onTurnPage
    }

    public func makeNSView(context: Context) -> BridgeNSView {
        let view = BridgeNSView()
        view.update(
            isSinglePageMode: isSinglePageMode,
            zoomScale: zoomScale,
            onWheelZoom: onWheelZoom,
            onTurnPage: onTurnPage
        )
        return view
    }

    public func updateNSView(_ nsView: BridgeNSView, context: Context) {
        nsView.update(
            isSinglePageMode: isSinglePageMode,
            zoomScale: zoomScale,
            onWheelZoom: onWheelZoom,
            onTurnPage: onTurnPage
        )
    }

    @MainActor
    public final class BridgeNSView: NSView {
        private var isSinglePageMode: Bool = true
        private var zoomScale: CGFloat = 1.0
        private var onWheelZoom: (@MainActor (CGFloat) -> Void)?
        private var onTurnPage: (@MainActor (Int) -> Void)?
        private let swipeAccumulator = ViewerGestureHelper.HorizontalSwipeAccumulator()
        private var monitor: Any?
        private var isPanArmed: Bool = false

        func update(
            isSinglePageMode: Bool,
            zoomScale: CGFloat,
            onWheelZoom: @escaping @MainActor (CGFloat) -> Void,
            onTurnPage: @escaping @MainActor (Int) -> Void
        ) {
            self.isSinglePageMode = isSinglePageMode
            self.zoomScale = zoomScale
            self.onWheelZoom = onWheelZoom
            self.onTurnPage = onTurnPage
        }

        public override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window != nil {
                installMonitorIfNeeded()
            } else {
                removeMonitor()
            }
        }

        isolated deinit {
            if let monitor {
                NSEvent.removeMonitor(monitor)
            }
        }

        private func installMonitorIfNeeded() {
            guard monitor == nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(
                matching: [.scrollWheel, .leftMouseDown, .leftMouseDragged, .leftMouseUp]
            ) { [weak self] event in
                guard let self else { return event }
                return self.handleEvent(event)
            }
        }

        private func removeMonitor() {
            if let monitor {
                NSEvent.removeMonitor(monitor)
                self.monitor = nil
            }
        }

        private func handleEvent(_ event: NSEvent) -> NSEvent? {
            guard let window = self.window,
                  window.isKeyWindow,
                  window.attachedSheet == nil,
                  event.window === window,
                  let scrollView = self.enclosingScrollView,
                  !scrollView.isHiddenOrHasHiddenAncestor else {
                return event
            }

            let pt = scrollView.convert(event.locationInWindow, from: nil)
            let isInside = scrollView.bounds.contains(pt)

            switch event.type {
            case .scrollWheel:
                guard isInside else { return event }
                if event.modifierFlags.contains(.command) {
                    let delta = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY : event.scrollingDeltaY * 20
                    if delta != 0 {
                        onWheelZoom?(delta)
                        return nil
                    }
                    return event
                }

                if isSinglePageMode && zoomScale <= 1.05 {
                    guard event.momentumPhase == [] else { return event }
                    if abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) * 1.15 {
                        let rawDX = event.scrollingDeltaX
                        let normalized = event.isDirectionInvertedFromDevice ? -rawDX : rawDX
                        let dir = swipeAccumulator.feed(delta: normalized, nowMs: Int64(event.timestamp * 1000))
                        if dir != 0 {
                            onTurnPage?(dir)
                            return nil
                        }
                    }
                }
                return event

            case .leftMouseDown:
                // Avoid hijacking clicks on floating HUD controls near the bottom
                if isInside && zoomScale > 1.02 && pt.y > 76 {
                    isPanArmed = true
                } else {
                    isPanArmed = false
                }
                return event

            case .leftMouseDragged:
                guard isPanArmed, zoomScale > 1.02, let docView = scrollView.documentView else {
                    return event
                }
                let clipView = scrollView.contentView
                let clipBounds = clipView.bounds
                let docFrame = docView.frame
                let maxX = max(0, docFrame.width - clipBounds.width)
                let maxY = max(0, docFrame.height - clipBounds.height)
                guard maxX > 0 || maxY > 0 else { return event }

                let dy = clipView.isFlipped ? -event.deltaY : event.deltaY
                let nextX = min(max(0, clipBounds.origin.x - event.deltaX), maxX)
                let nextY = min(max(0, clipBounds.origin.y + dy), maxY)
                clipView.scroll(to: NSPoint(x: nextX, y: nextY))
                scrollView.reflectScrolledClipView(clipView)
                return event

            case .leftMouseUp:
                isPanArmed = false
                return event

            default:
                return event
            }
        }
    }
}
