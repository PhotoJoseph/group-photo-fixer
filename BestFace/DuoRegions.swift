import SwiftUI

/// Reads iPhone Duo's hinge when the system provides one.
///
/// The fold is a division reserved region (iOS 27.1). It is active only while
/// the phone is partly open. Fully open, fully closed, and every earlier
/// iPhone or iPad report no division, and the layout uses the window size instead.
enum DuoRegions {
    static func division(in proxy: GeometryProxy) -> DivisionBox? {
        guard #available(iOS 27.1, *) else { return nil }
        // Only an active hinge is returned. Fully open or fully closed has no gap.
        guard let region = proxy.reservedRegions(kind: .division).first else { return nil }
        let frame = region.frame
        guard frame.width > 0.5, frame.height > 0.5 else { return nil }
        return DivisionBox(
            x: Double(frame.minX),
            y: Double(frame.minY),
            width: Double(frame.width),
            height: Double(frame.height)
        )
    }
}
