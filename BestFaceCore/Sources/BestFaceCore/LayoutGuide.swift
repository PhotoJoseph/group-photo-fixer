import Foundation

/// Where the result photo and the face column sit.
///
/// The numbers are the live window in points, not a list of device models.
/// iPhone Duo's hinge, when it is partly open, is passed in as `division`
/// and the panes stay off that gap. A flat window — folded shut, fully open,
/// iPad, or split view — uses the window size and the horizontal size class.
/// How far the review photo is zoomed, and how it is slid, so a face sits in the middle.
struct PhotoZoom: Equatable, Sendable {
    var scale: Double
    var offsetX: Double
    var offsetY: Double

    static let identity = PhotoZoom(scale: 1, offsetX: 0, offsetY: 0)
}

struct LayoutFrames: Equatable, Sendable {
    var photo: Rect2D
    var panel: Rect2D
    /// True when the face scores sit beside the photo.
    var sideBySide: Bool

    static let empty = LayoutFrames(photo: .zero, panel: .zero, sideBySide: false)
}

enum LayoutGuide {
    /// Wide enough for a large photo plus a column of faces.
    static let sideBySideMinWidth = 640.0
    static let sideBySideMinHeight = 520.0

    static func frames(
        width: Double,
        height: Double,
        horizontalRegular: Bool,
        division: DivisionBox?,
        innerScreenOpen: Bool = false,
        photoAspect: Double? = nil
    ) -> LayoutFrames {
        guard width > 1, height > 1 else { return .empty }

        if let division, division.width > 0.5, division.height > 0.5 {
            return frames(width: width, height: height, division: division)
        }

        // The panel follows the photo, not only the window. A wide photo keeps
        // the full width with the controls underneath. A tall photo uses the
        // side column when that column still leaves the picture room.
        if let photoAspect, photoAspect > 0.05 {
            return frames(width: width, height: height, photoAspect: photoAspect)
        }

        // A tall page, such as an iPad in portrait, stays stacked so the photo
        // keeps the full width. An open foldable is nearly square: that shape
        // gets the photo on one side and the faces on the other, even if the
        // width size class has not flipped to regular yet.
        //
        // iPhone Duo's inner screen is a little taller than that (about 669 by
        // 951 points). Fully open, the hinge says so and there is no fold gap.
        // That screen still has room for two panes. A portrait iPad is a similar
        // shape but has no hinge, so it stays stacked.
        let shorter = min(width, height)
        let longer = max(width, height)
        let nearSquare = shorter > 1 && longer / shorter <= 1.25
        // Only a compact window uses the near-square shortcut. A 13-inch iPad
        // held upright has a regular width, and the space under the navigation
        // bar is about 1032 by 1216 points, which is nearly square too. That
        // iPad stays stacked so the photo keeps the full width. iPhone Duo's
        // open inner screen is passed in separately, from the hinge.
        let openFoldable = nearSquare && !horizontalRegular && shorter >= sideBySideMinHeight && longer >= 680
        let openInnerScreen = innerScreenOpen && shorter >= sideBySideMinHeight && longer >= 680
        let notATallPage = height <= width * 1.15
        let sideBySide = openFoldable || openInnerScreen || (notATallPage && (
            (width >= sideBySideMinWidth && height >= sideBySideMinHeight)
                || (horizontalRegular && width >= 600 && height >= sideBySideMinHeight)
        ))

        if sideBySide {
            let panelWidth = min(420, max(280, width * 0.34))
            let photoWidth = width - panelWidth
            return LayoutFrames(
                photo: Rect2D(x: 0, y: 0, width: photoWidth, height: height),
                panel: Rect2D(x: photoWidth, y: 0, width: panelWidth, height: height),
                sideBySide: true
            )
        }

        // A short window (a phone on its side) keeps the photo large.
        let photoRatio = height < sideBySideMinHeight ? 0.72 : 0.62
        let photoHeight = height * photoRatio
        return LayoutFrames(
            photo: Rect2D(x: 0, y: 0, width: width, height: photoHeight),
            panel: Rect2D(x: 0, y: photoHeight, width: width, height: height - photoHeight),
            sideBySide: false
        )
    }

    /// Rectangle of an aspect-fit image inside a container. Origin is top-left.
    static func aspectFit(
        imageWidth: Double,
        imageHeight: Double,
        containerWidth: Double,
        containerHeight: Double
    ) -> Rect2D {
        guard imageWidth > 0, imageHeight > 0, containerWidth > 0, containerHeight > 0 else {
            return .zero
        }
        let scale = min(containerWidth / imageWidth, containerHeight / imageHeight)
        let fittedWidth = imageWidth * scale
        let fittedHeight = imageHeight * scale
        return Rect2D(
            x: (containerWidth - fittedWidth) / 2,
            y: (containerHeight - fittedHeight) / 2,
            width: fittedWidth,
            height: fittedHeight
        )
    }

    /// Enlarges a face box (already in view points, top-left) until it fills the window,
    /// and slides it to the center. Scale never goes below 1 when the whole window is clear.
    /// `visibleTop` and `visibleBottom` are points covered by the buttons and the sheet.
    /// The face is then framed in the clear band between them.
    static func zoomOntoFace(
        face: Rect2D,
        containerWidth: Double,
        containerHeight: Double,
        visibleTop: Double = 0,
        visibleBottom: Double = 0
    ) -> PhotoZoom {
        guard face.width > 1, face.height > 1, containerWidth > 1, containerHeight > 1 else { return .identity }
        let top = min(max(0, visibleTop), containerHeight * 0.45)
        let bottom = min(max(0, visibleBottom), containerHeight * 0.45)
        let visibleHeight = max(1, containerHeight - top - bottom)
        let target = min(containerWidth / (face.width * 1.8), visibleHeight / (face.height * 1.8))
        var scale = min(5, max(1, target))
        if (top > 0 || bottom > 0),
           face.width * scale > containerWidth * 0.92 || face.height * scale > visibleHeight * 0.92 {
            scale = min(containerWidth * 0.92 / face.width, visibleHeight * 0.92 / face.height)
            scale = min(5, max(0.5, scale))
        }
        let centerX = containerWidth / 2
        let centerY = containerHeight / 2
        let visibleCenterY = top + visibleHeight / 2
        return PhotoZoom(
            scale: scale,
            offsetX: (centerX - face.midX) * scale,
            offsetY: visibleCenterY - centerY - (face.midY - centerY) * scale
        )
    }

    /// How big the photo actually draws inside a pane, for a width/height aspect.
    static func displayedPhotoArea(pane: Rect2D, photoAspect: Double) -> Double {
        guard photoAspect > 0, pane.width > 1, pane.height > 1 else { return 0 }
        let fitted = aspectFit(
            imageWidth: photoAspect,
            imageHeight: 1,
            containerWidth: pane.width,
            containerHeight: pane.height
        )
        return fitted.width * fitted.height
    }

    /// A wide photo uses the full width. A tall photo uses the side column when
    /// that column still leaves a usable picture. A narrow window stays stacked.
    private static func frames(width: Double, height: Double, photoAspect: Double) -> LayoutFrames {
        let sidePanel = min(420, max(280, width * 0.34))
        let sidePhotoWidth = width - sidePanel
        let side = LayoutFrames(
            photo: Rect2D(x: 0, y: 0, width: max(0, sidePhotoWidth), height: height),
            panel: Rect2D(x: max(0, sidePhotoWidth), y: 0, width: min(sidePanel, width), height: height),
            sideBySide: true
        )
        let bottom = bottomPanel(width: width, height: height)
        let sideArea = displayedPhotoArea(pane: side.photo, photoAspect: photoAspect)
        let bottomArea = displayedPhotoArea(pane: bottom.photo, photoAspect: photoAspect)
        let sideIsRoomy = sidePhotoWidth >= 320
        if photoAspect >= 1 {
            return bottomArea >= sideArea ? bottom : side
        }
        if sideIsRoomy {
            return side
        }
        return bottom
    }

    private static func bottomPanel(width: Double, height: Double) -> LayoutFrames {
        let panelHeight = min(200, max(172, height * 0.24))
        let photoHeight = max(1, height - panelHeight)
        return LayoutFrames(
            photo: Rect2D(x: 0, y: 0, width: width, height: photoHeight),
            panel: Rect2D(x: 0, y: photoHeight, width: width, height: height - photoHeight),
            sideBySide: false
        )
    }

    /// The face box in the fitted photo, before pinch and pan. Origin is top-left.
    static func faceContentRect(normalizedTopLeft: Rect2D, fitWidth: Double, fitHeight: Double) -> Rect2D {
        Rect2D(
            x: normalizedTopLeft.x * fitWidth,
            y: normalizedTopLeft.y * fitHeight,
            width: normalizedTopLeft.width * fitWidth,
            height: normalizedTopLeft.height * fitHeight
        )
    }

    /// Where that box's center lands on screen after the same zoom and pan as the photo.
    static func viewCenter(of content: Rect2D, zoom: Double, offsetX: Double, offsetY: Double) -> Point2D {
        Point2D(x: content.midX * zoom - offsetX, y: content.midY * zoom - offsetY)
    }

    /// Maps a top-left normalized face box onto the aspect-fit image.
    static func viewRect(
        normalizedTopLeft: Rect2D,
        imageWidth: Double,
        imageHeight: Double,
        containerWidth: Double,
        containerHeight: Double
    ) -> Rect2D {
        let fitted = aspectFit(
            imageWidth: imageWidth,
            imageHeight: imageHeight,
            containerWidth: containerWidth,
            containerHeight: containerHeight
        )
        return Rect2D(
            x: fitted.x + normalizedTopLeft.x * fitted.width,
            y: fitted.y + normalizedTopLeft.y * fitted.height,
            width: normalizedTopLeft.width * fitted.width,
            height: normalizedTopLeft.height * fitted.height
        )
    }

    private static func frames(width: Double, height: Double, division: DivisionBox) -> LayoutFrames {
        if division.isVertical {
            let photoWidth = min(max(division.x, 0), width)
            let panelX = min(max(division.maxX, 0), width)
            return LayoutFrames(
                photo: Rect2D(x: 0, y: 0, width: photoWidth, height: height),
                panel: Rect2D(x: panelX, y: 0, width: max(0, width - panelX), height: height),
                sideBySide: true
            )
        }
        let photoHeight = min(max(division.y, 0), height)
        let panelY = min(max(division.maxY, 0), height)
        return LayoutFrames(
            photo: Rect2D(x: 0, y: 0, width: width, height: photoHeight),
            panel: Rect2D(x: 0, y: panelY, width: width, height: max(0, height - panelY)),
            sideBySide: false
        )
    }
}
