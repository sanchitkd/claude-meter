import Foundation

/// Where the pill and its hover card go on one screen. Pure arithmetic, no AppKit.
///
/// Coordinates are AppKit's: origin bottom-left, so the menu bar is at `screen.maxY`.
struct PillGeometry: Equatable {
    static let pill = CGSize(width: 128, height: 26)
    static let card = CGSize(width: 520, height: 186)
    /// Gap between the top of the screen and the pill.
    static let topInset: CGFloat = 1
    /// Room for the pulse and shake effects. Kept small: this margin also catches clicks.
    static let pillMargin = CGSize(width: 8, height: 4)
    /// Room for the card's shadow. Anything drawn past the window edge is cut off square.
    static let cardMargin = CGSize(width: 40, height: 52)
    static let edgeGap: CGFloat = 8
    static let notchGap: CGFloat = 4

    let screen: CGRect
    /// Horizontal span of the camera housing, nil on displays without one.
    let notch: ClosedRange<CGFloat>?

    /// Window size while only the pill is showing.
    static var pillWindow: CGSize {
        CGSize(width: pill.width + pillMargin.width * 2,
               height: topInset + pill.height + pillMargin.height)
    }

    /// Window size while the hover card is showing.
    static var cardWindow: CGSize {
        CGSize(width: card.width + cardMargin.width * 2,
               height: topInset + card.height + cardMargin.height)
    }

    /// Just left of the notch, or top-centre without one.
    var defaultCenter: CGFloat {
        clamp(notch.map { $0.lowerBound - 90 } ?? screen.midX)
    }

    /// Nearest allowed pill centre: on screen, and never hidden behind the notch.
    func clamp(_ x: CGFloat) -> CGFloat {
        let half = Self.pill.width / 2
        var center = min(max(x, screen.minX + Self.edgeGap + half), screen.maxX - Self.edgeGap - half)
        if let notch {
            let left = notch.lowerBound - Self.notchGap - half
            let right = notch.upperBound + Self.notchGap + half
            if center > left, center < right {
                center = center < (left + right) / 2 ? left : right
            }
        }
        return center.rounded()
    }

    /// Saved positions are a fraction of the screen width, so they survive a resolution change.
    func fraction(for center: CGFloat) -> Double {
        Double((center - screen.minX) / screen.width)
    }

    func center(forFraction fraction: Double) -> CGFloat {
        clamp(screen.minX + CGFloat(fraction) * screen.width)
    }

    /// The card is centred on the pill unless that would push it off the screen.
    func cardCenter(forPill center: CGFloat) -> CGFloat {
        let half = Self.card.width / 2 + Self.edgeGap
        return min(max(center, screen.minX + half), screen.maxX - half).rounded()
    }

    /// The pill's distance from the middle of the card window. Zero except near a screen edge.
    func pillOffset(forPill center: CGFloat) -> CGFloat {
        center - cardCenter(forPill: center)
    }

    func pillWindowFrame(forPill center: CGFloat) -> CGRect {
        topAligned(Self.pillWindow, centerX: center)
    }

    func cardWindowFrame(forPill center: CGFloat) -> CGRect {
        topAligned(Self.cardWindow, centerX: cardCenter(forPill: center))
    }

    /// Hover areas run slightly past the top of the screen: a pointer pushed against the top
    /// edge reports y == maxY, which `CGRect.contains` treats as outside.
    func pillHoverRect(forPill center: CGFloat) -> CGRect {
        topAligned(CGSize(width: Self.pill.width, height: Self.topInset + Self.pill.height), centerX: center)
            .insetBy(dx: -2, dy: -2)
    }

    func cardHoverRect(forPill center: CGFloat) -> CGRect {
        topAligned(CGSize(width: Self.card.width, height: Self.topInset + Self.card.height),
                   centerX: cardCenter(forPill: center))
            .insetBy(dx: -2, dy: -2)
    }

    private func topAligned(_ size: CGSize, centerX: CGFloat) -> CGRect {
        CGRect(x: centerX - size.width / 2, y: screen.maxY - size.height,
               width: size.width, height: size.height)
    }
}
