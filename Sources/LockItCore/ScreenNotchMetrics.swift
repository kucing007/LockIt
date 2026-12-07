import Foundation
import CoreGraphics

public struct ScreenNotchMetrics: Sendable, Equatable {
    public let screenWidth: CGFloat
    public let hasNotch: Bool
    public let notchMinX: CGFloat
    public let notchCenterX: CGFloat
    public let notchWidth: CGFloat
    public let notchHeight: CGFloat
    public let topSafeInset: CGFloat
    public let menuBarHeight: CGFloat
    public let idleIslandHeight: CGFloat
    public let hasTopRoundedCorners: Bool

    public init(
        screenFrame: CGRect,
        visibleFrame: CGRect,
        safeAreaTop: CGFloat,
        auxTopLeft: CGRect?,
        auxTopRight: CGRect?
    ) {
        self.screenWidth = screenFrame.width
        let menuBarInset = max(0, screenFrame.maxY - visibleFrame.maxY)
        self.menuBarHeight = menuBarInset

        if safeAreaTop > 0 {
            self.hasNotch = true
            self.hasTopRoundedCorners = true
            self.notchHeight = safeAreaTop
            self.topSafeInset = safeAreaTop
            self.idleIslandHeight = menuBarInset > 0 ? max(safeAreaTop, menuBarInset) : safeAreaTop

            if let left = auxTopLeft, let right = auxTopRight {
                let gap = right.minX - left.maxX
                if gap > 40 {
                    let localMinX = left.maxX - screenFrame.minX
                    self.notchMinX = localMinX
                    self.notchWidth = gap
                    self.notchCenterX = localMinX + gap / 2.0
                    return
                }
            }
            let fallbackWidth: CGFloat = 185
            let localMinX = (screenFrame.width - fallbackWidth) / 2.0
            self.notchMinX = localMinX
            self.notchWidth = fallbackWidth
            self.notchCenterX = screenFrame.width / 2.0
        } else {
            self.hasNotch = false
            self.hasTopRoundedCorners = false
            self.notchMinX = 0
            self.notchCenterX = screenFrame.width / 2.0
            self.notchWidth = 0
            self.notchHeight = 0
            self.topSafeInset = max(safeAreaTop, menuBarInset)
            self.idleIslandHeight = menuBarInset > 0 ? menuBarInset : 32
        }
    }
}
