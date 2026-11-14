//
//  RDisplayCorner.swift
//  The phone's own display corner radius, so the journal card's corners meet the glass on every
//  device. iOS has no public API for it (the only reads are private, which App Review rejects), so
//  it is a small table keyed by the screen's size in points, the same way the value was measured per
//  model. A size not in the table (a new phone, an iPad, a simulator window) gets the closest known
//  size's radius when it is a phone with a notch or island, and `radius.display` otherwise.
//
import CoreGraphics

enum RDisplayCorner {
    /// Known phones: short and long side in points → corner radius in points.
    private struct Phone {
        let size: CGSize // short side, long side
        let radius: CGFloat
    }

    private static let known: [Phone] = [
        Phone(size: CGSize(width: 375, height: 812), radius: 39), // X, XS, 11 Pro
        Phone(size: CGSize(width: 414, height: 896), radius: 41), // XR, 11, XS Max, 11 Pro Max
        Phone(size: CGSize(width: 390, height: 844), radius: 47), // 12, 13, 14, 16e
        Phone(size: CGSize(width: 428, height: 926), radius: 53), // 12 Pro Max, 13 Pro Max, 14 Plus
        Phone(size: CGSize(width: 393, height: 852), radius: 55), // 14 Pro, 15, 15 Pro, 16
        Phone(size: CGSize(width: 430, height: 932), radius: 55), // 14 Pro Max, 15 Plus, 15 Pro Max, 16 Plus
        Phone(size: CGSize(width: 402, height: 874), radius: 62), // 16 Pro, 17, 17 Pro
        Phone(size: CGSize(width: 440, height: 956), radius: 62), // 16 Pro Max, 17 Pro Max
        Phone(size: CGSize(width: 420, height: 912), radius: 62), // Air
    ]

    /// How far (points, per side) a screen can be from a known size and still count as it.
    private static let tolerance: CGFloat = 1

    /// The corner radius for a screen of this size (any orientation). Never negative; an unreadable
    /// size (zero or not finite) gets the token's default.
    static func radius(forScreenSize size: CGSize) -> CGFloat {
        let fallback = RDimension.radiusDisplay
        guard size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0 else { return fallback }
        let short = min(size.width, size.height)
        let long = max(size.width, size.height)
        if let hit = known.first(where: { abs($0.size.width - short) <= tolerance && abs($0.size.height - long) <= tolerance }) {
            return hit.radius
        }
        // unknown size: the nearest known phone by short side, if it is close (a newer phone of the same family)
        if let near = known.min(by: { abs($0.size.width - short) < abs($1.size.width - short) }),
           abs(near.size.width - short) <= 12, abs(near.size.height - long) <= 24 {
            return near.radius
        }
        return fallback
    }
}
