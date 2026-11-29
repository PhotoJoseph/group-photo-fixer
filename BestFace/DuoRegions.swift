import SwiftUI

/// Reads iPhone Duo's hinge when the SDK this build uses provides one.
///
/// The fold is a division reserved region. It is active only while the phone
/// is partly open. Fully open, fully closed, and every earlier iPhone or iPad
/// report no division, and the layout uses the window size and size class.
///
/// `DuoRegionReader` is generated when the app is built. Xcode looks through
/// the SDK for `GeometryProxy.reservedRegions`. The iOS 26.5 SDK does not
/// have that method, so the generated reader returns no hinge. A later SDK
/// that declares it generates the real reader, still behind an iOS 27.1
/// availability check. The size-class layout does not depend on either path.
enum DuoRegions {
    static func division(in proxy: GeometryProxy) -> DivisionBox? {
        DuoRegionReader.division(in: proxy)
    }
}
