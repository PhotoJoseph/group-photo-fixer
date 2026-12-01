import SwiftUI

/// Reads iPhone Duo's hinge when the SDK this build uses provides one.
///
/// The fold is a division reserved region. It is active only while the phone
/// is partly open. Fully open, fully closed, and every earlier iPhone or iPad
/// report no active division. Fully open still has a hinge status, and that
/// is what puts the two panes on the inner screen.
///
/// `DuoRegionReader` is generated when the app is built. Xcode looks through
/// the SDK for `GeometryProxy.reservedRegions`. The iOS 26.5 SDK does not
/// have that method, so the generated reader returns no hinge. Xcode 27.2's
/// iOS 27.2 SDK does, and the generated reader calls it, still behind an
/// iOS 27.1 availability check. The size-class layout does not depend on either path.
enum DuoRegions {
    static func division(in proxy: GeometryProxy) -> DivisionBox? {
        DuoRegionReader.division(in: proxy)
    }
}

/// Watches the hinge and reports when the inner screen is fully open.
struct InnerScreenReader: ViewModifier {
    @Binding var isOpen: Bool

    func body(content: Content) -> some View {
        if #available(iOS 27.1, *) {
            content.onHingeChange { _, context in
                isOpen = context.hinge?.status == .fullyOpen
            }
        } else {
            content
        }
    }
}
