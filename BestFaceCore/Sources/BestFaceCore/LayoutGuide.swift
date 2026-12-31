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

        // The device comes first. Held upright, the controls always sit under
        // the photo, whether the picture is tall or wide. On its side, a wide
        // picture keeps that same stack and a tall picture uses a side column.
        if let photoAspect, photoAspect > 0.05 {
            return frames(width: width, height: height, photoAspect: photoAspect)
        }

        // No picture yet. A vertical window still stacks. Only a wide window
        // can put the controls beside the photo.
        if height > width {
            return stacked(width: width, height: height)
        }

        // Wide or square only. A vertical window already returned above, so an
        // open Duo held upright does not grow a side column from the hinge.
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

    /// Vertical device: photo on top, one compact band underneath.
    /// Wide device and a wide photo: the same stack, trimmed to one short band.
    /// Wide device and a tall photo: the photo keeps the full height, and every
    /// control lives in the other column. Nothing is placed under that photo.
    private static func frames(width: Double, height: Double, photoAspect: Double) -> LayoutFrames {
        if height > width {
            return compactBottom(width: width, height: height, wideBand: width >= 800)
        }
        if photoAspect >= 1 {
            return compactBottom(width: width, height: height, wideBand: true)
        }
        let sidePanel = min(320, max(280, width * 0.32))
        let sidePhotoWidth = max(0, width - sidePanel)
        return LayoutFrames(
            photo: Rect2D(x: 0, y: 0, width: sidePhotoWidth, height: height),
            panel: Rect2D(x: sidePhotoWidth, y: 0, width: min(sidePanel, width), height: height),
            sideBySide: true
        )
    }

    /// The control band is only as tall as Shots and Faces. A wide window puts
    /// those on one row, so the band is shorter and the photo sits against it.
    private static func compactBottom(width: Double, height: Double, wideBand: Bool) -> LayoutFrames {
        let panelHeight = min(height * 0.42, wideBand ? 124.0 : 208.0)
        let photoHeight = max(1, height - panelHeight)
        return LayoutFrames(
            photo: Rect2D(x: 0, y: 0, width: width, height: photoHeight),
            panel: Rect2D(x: 0, y: photoHeight, width: width, height: height - photoHeight),
            sideBySide: false
        )
    }

    /// Used before a photo's shape is known. Same proportions the older tests check.
    private static func stacked(width: Double, height: Double) -> LayoutFrames {
        let photoRatio = height < sideBySideMinHeight ? 0.72 : 0.62
        let photoHeight = height * photoRatio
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

    /// Face box in the same visible coordinates as the zoomed photo.
    /// `imageFrame` is the photo as currently drawn, origin top-left.
    static func faceOverlayRect(normalizedTopLeft: Rect2D, imageFrame: Rect2D) -> Rect2D {
        Rect2D(
            x: imageFrame.x + normalizedTopLeft.x * imageFrame.width,
            y: imageFrame.y + normalizedTopLeft.y * imageFrame.height,
            width: normalizedTopLeft.width * imageFrame.width,
            height: normalizedTopLeft.height * imageFrame.height
        )
    }

    /// Photo rectangle in the overlay, from the fitted size and the live zoom.
    /// A rotation changes the fit. The previous orientation's canvas size must
    /// not be reused, or the boxes stay on the old rectangle while the photo refits.
    /// Pillarbox and letterbox show up as a negative content offset.
    static func displayedPhotoFrame(
        fittedWidth: Double,
        fittedHeight: Double,
        zoom: Double,
        canvasOriginX: Double,
        canvasOriginY: Double,
        contentOffsetX: Double,
        contentOffsetY: Double
    ) -> Rect2D {
        let scale = max(zoom, 0.01)
        return Rect2D(
            x: canvasOriginX - contentOffsetX,
            y: canvasOriginY - contentOffsetY,
            width: max(0, fittedWidth * scale),
            height: max(0, fittedHeight * scale)
        )
    }

    /// Keeps a face outline on the photo. A face at the edge can extend past
    /// the picture, and the stroke should stop at the picture's edge.
    static func clippedFaceOverlay(_ box: Rect2D, to image: Rect2D) -> Rect2D {
        let x = max(box.x, image.x)
        let y = max(box.y, image.y)
        let maxX = min(box.maxX, image.maxX)
        let maxY = min(box.maxY, image.maxY)
        return Rect2D(x: x, y: y, width: max(0, maxX - x), height: max(0, maxY - y))
    }

    /// Face boxes and numbers stay on the photo only while the review chrome is showing.
    static func faceMarksVisible(chromeHidden: Bool) -> Bool {
        !chromeHidden
    }

    /// Vision face boxes often stop above the chin. Chooser clearance uses this
    /// taller box so a chin under the pill is not treated as already clear.
    static func chooserFaceRect(_ face: Rect2D, chinDrop: Double = 0.28) -> Rect2D {
        Rect2D(
            x: face.x,
            y: face.y,
            width: face.width,
            height: face.height * (1 + max(0, chinDrop))
        )
    }

    /// Slide a zoomed face so its chin stays above the floating chooser.
    /// Returns the extra downward content offset, in points. Zero when the chin already clears.
    static func chinClearanceShift(
        faceBottom: Double,
        contentOffsetY: Double,
        viewportHeight: Double,
        bottomClearance: Double,
        margin: Double = 16
    ) -> Double {
        let visibleBottom = faceBottom - contentOffsetY
        let limit = viewportHeight - bottomClearance - margin
        return max(0, visibleBottom - limit)
    }

    /// Where the floating chooser should sit. The top is used only when the
    /// selected face, after the photo is panned as far as it can go, would
    /// still sit under or too close to the bottom pill.
    enum FloatingChooserEdge: String, Equatable, Sendable {
        case top
        case bottom
    }

    /// Content offset limits for a zoomed photo. Origin matches UIScrollView:
    /// Y grows downward, and a short photo may sit in a top inset.
    static func clampedContentOffsetY(
        proposed: Double,
        contentHeight: Double,
        viewportHeight: Double,
        insetTop: Double = 0,
        insetBottom: Double = 0
    ) -> Double {
        let minimum = -insetTop
        let maximum = max(minimum, contentHeight - viewportHeight + insetBottom)
        return min(maximum, max(minimum, proposed))
    }

    /// Same clamp on X. A landscape photo can still pan sideways when it is
    /// shorter than the pane and pinned to the bottom.
    static func clampedContentOffsetX(
        proposed: Double,
        contentWidth: Double,
        viewportWidth: Double,
        insetLeft: Double = 0,
        insetRight: Double = 0
    ) -> Double {
        let minimum = -insetLeft
        let maximum = max(minimum, contentWidth - viewportWidth + insetRight)
        return min(maximum, max(minimum, proposed))
    }

    /// Face box in the visible photo pane after zoom and a clamped pan.
    static func faceViewportRect(
        faceContent: Rect2D,
        zoom: Double,
        contentOffsetY: Double,
        contentOffsetX: Double = 0
    ) -> Rect2D {
        Rect2D(
            x: faceContent.x * zoom - contentOffsetX,
            y: faceContent.y * zoom - contentOffsetY,
            width: faceContent.width * zoom,
            height: faceContent.height * zoom
        )
    }

    /// Keep the chooser on the bottom while the selected face clears it.
    /// Move it to the top when a bottom-edge face cannot be lifted free.
    static func floatingChooserEdge(
        faceViewport: Rect2D,
        viewportHeight: Double,
        bottomClearance: Double,
        margin: Double = 28,
        currentlyOnTop: Bool = false
    ) -> FloatingChooserEdge {
        guard viewportHeight > 1, faceViewport.height > 0 else { return .bottom }
        let pillTop = viewportHeight - bottomClearance
        // Once the pill is on top, keep it there until the face is clearly
        // above the bottom band. A few points of slack stops it flickering.
        // 28 points treats a chin sitting just above the pill as too close.
        // Cave Face 3 clears a 16-point margin and still lands under the glass.
        let clearBy = currentlyOnTop ? margin + 28 : margin
        if faceViewport.maxY > pillTop - clearBy {
            return .top
        }
        return .bottom
    }

    /// Decide the chooser edge from the face the zoom is trying to show.
    /// The proposed offset already includes the chin lift. Clamping is what
    /// leaves a bottom-edge face stuck under the pill.
    static func floatingChooserEdge(
        faceContent: Rect2D,
        zoom: Double,
        proposedOffsetY: Double,
        contentHeight: Double,
        viewportHeight: Double,
        bottomClearance: Double,
        insetTop: Double = 0,
        insetBottom: Double = 0,
        margin: Double = 28,
        currentlyOnTop: Bool = false
    ) -> FloatingChooserEdge {
        let offset = clampedContentOffsetY(
            proposed: proposedOffsetY,
            contentHeight: contentHeight,
            viewportHeight: viewportHeight,
            insetTop: insetTop,
            insetBottom: insetBottom
        )
        let visible = faceViewportRect(faceContent: faceContent, zoom: zoom, contentOffsetY: offset)
        return floatingChooserEdge(
            faceViewport: visible,
            viewportHeight: viewportHeight,
            bottomClearance: bottomClearance,
            margin: margin,
            currentlyOnTop: currentlyOnTop
        )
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
