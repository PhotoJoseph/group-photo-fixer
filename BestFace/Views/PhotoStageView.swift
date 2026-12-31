import SwiftUI
import UIKit

struct PhotoStageView: View {
    @Bindable var session: SessionModel
    /// Points at the top of the photo covered by the floating buttons.
    var topClearance: CGFloat = 0
    /// When the photo is tall, the score note sits on it instead of in the panel.
    var noteOnPhoto = false
    /// The face bar floats on the photo. A side column hosts it instead.
    var floatPicker = true
    /// Extra trailing inset so a top chooser clears the cover camera and status cluster.
    var topTrailingClearance: CGFloat = 0
    @State private var holdingOriginal = false
    /// Bottom-edge faces that cannot pan clear of the chooser move the pill to the top.
    @State private var chooserOnTop = false

    /// One row of 72pt shots, floating on the picture. The zoom keeps the chin above it.
    private let pickerClearance: CGFloat = 128

    var body: some View {
        let showOriginal = holdingOriginal || session.showingOriginal
        let chrome = !session.photoChromeHidden
        let showPicker = floatPicker && chrome && session.selectedPersonID != nil
        let pickerOnTop = showPicker && chooserOnTop
        GeometryReader { geo in
            let image = (showOriginal ? session.baseImage : session.resultImage) ?? session.resultImage
            ZStack(alignment: .bottom) {
                Color.black
                if let image {
                    ZoomablePhoto(
                        image: image,
                        topInset: (chrome ? topClearance : 0) + (pickerOnTop ? pickerClearance : 0),
                        bottomInset: showPicker && !pickerOnTop ? pickerClearance : 0,
                        pillClearance: showPicker ? pickerClearance : 0,
                        chooserOnTop: pickerOnTop,
                        faces: faceMarks,
                        showsFaceMarks: LayoutGuide.faceMarksVisible(chromeHidden: session.photoChromeHidden),
                        faceRevealGeneration: session.faceRevealGeneration,
                        focusID: session.selectedPersonID,
                        focus: session.selectedPerson?.hotspot,
                        onTap: { point in
                            handleTap(at: point)
                        },
                        onPeek: { holding in
                            holdingOriginal = holding
                        },
                        onChooserEdge: { edge in
                            let next = edge == .top
                            // UIKit reports this during a SwiftUI update. Apply it
                            // on the next turn so the pill can actually move.
                            DispatchQueue.main.async {
                                if chooserOnTop != next {
                                    chooserOnTop = next
                                }
                            }
                        }
                    )
                    .accessibilityLabel(showOriginal ? "Original photo" : "Blended photo")
                }
            }
            .overlay(alignment: pickerOnTop ? .top : .bottom) {
                if showPicker {
                    FacePickerBar(session: session)
                        .frame(maxWidth: max(geo.size.width - 24 - (pickerOnTop ? topTrailingClearance : 0), 1))
                        .padding(.leading, 12)
                        .padding(.trailing, 12 + (pickerOnTop ? topTrailingClearance : 0))
                        .padding(.top, pickerOnTop ? topClearance + 4 : 0)
                        .padding(.bottom, pickerOnTop ? 0 : 8)
                }
            }
            .overlay(alignment: .bottom) {
                if noteOnPhoto && chrome && session.showsScoreInfo {
                    scoreNote
                        .padding(.horizontal, 16)
                        .padding(.bottom, (showPicker && !pickerOnTop ? pickerClearance : 8) + 8)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .background(Color.black)
    }

    private var scoreNote: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("The score is the weaker of the smile and the eyes. A shut eye keeps a face from winning. A smile that only narrows the eyes does not.")
            if let note = session.note {
                Text(note)
            }
        }
        .font(.subheadline)
        .foregroundStyle(.primary)
        .fixedSize(horizontal: false, vertical: true)
        .padding(16)
        .frame(maxWidth: 340, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .onTapGesture { session.showsScoreInfo = false }
    }

    private var faceMarks: [ZoomablePhoto.FaceMark] {
        session.people.enumerated().map { index, person in
            ZoomablePhoto.FaceMark(id: person.id, number: index + 1, hotspot: person.hotspot)
        }
    }

    private func handleTap(at contentPoint: CGPoint) {
        if let personID = faceID(at: contentPoint) {
            session.selectPerson(personID)
            return
        }
        session.tapAwayFromFaces()
    }

    /// `contentPoint` is on the fitted photo, the same space as the face boxes.
    private func faceID(at contentPoint: CGPoint) -> Int? {
        var best: (id: Int, area: Double)?
        for mark in faceMarks {
            let rect = LayoutGuide.faceContentRect(
                normalizedTopLeft: mark.hotspot,
                fitWidth: 1,
                fitHeight: 1
            )
            // Hit testing uses the normalized box; the scroll view converts the tap
            // into that same 0...1 photo space.
            let box = CGRect(x: rect.x, y: rect.y, width: rect.width, height: rect.height)
            guard box.contains(contentPoint) else { continue }
            let area = rect.width * rect.height
            if best == nil || area < best!.area {
                best = (mark.id, area)
            }
        }
        return best?.id
    }

}

/// One row of this person's shots. It floats on the photo in a glass capsule,
/// or sits at the top of the side column. The 72pt pictures stay that size.
struct FacePickerBar: View {
    @Bindable var session: SessionModel
    /// Side column: header on top, every shot visible in a wrap underneath.
    var stacked = false

    var body: some View {
        if let person = session.selectedPerson {
            let number = session.displayNumber(for: person.id)
            let shown = session.choices[person.id] ?? session.baseShotIndex
            if stacked {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 6) {
                        stepButton(systemName: "chevron.left", delta: -1, label: "Previous face")
                        FaceOdometerLabel(number: number, direction: session.selectionStepDirection)
                        stepButton(systemName: "chevron.right", delta: 1, label: "Next face")
                        Spacer(minLength: 8)
                        Button("Done") { session.selectedPersonID = nil }
                            .fixedSize()
                    }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 76), spacing: 8)], alignment: .leading, spacing: 8) {
                        ForEach(person.versions) { version in
                            versionButton(version, personID: person.id)
                        }
                    }
                }
                .buttonStyle(.plain)
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            } else {
                HStack(spacing: 6) {
                    stepButton(systemName: "chevron.left", delta: -1, label: "Previous face")

                    FaceOdometerLabel(number: number, direction: session.selectionStepDirection)

                    ScrollViewReader { proxy in
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(person.versions) { version in
                                    versionButton(version, personID: person.id)
                                        .id(version.shotIndex)
                                }
                            }
                        }
                        .onAppear { proxy.scrollTo(shown, anchor: .center) }
                        .onChange(of: shown) { _, shot in
                            proxy.scrollTo(shot, anchor: .center)
                        }
                        .onChange(of: person.id) { _, _ in
                            proxy.scrollTo(shown, anchor: .center)
                        }
                    }
                    .frame(minWidth: 72, maxWidth: .infinity)

                    stepButton(systemName: "chevron.right", delta: 1, label: "Next face")

                    Button("Done") { session.selectedPersonID = nil }
                        .fixedSize()
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .nativeGlassCapsule()
            }
        }
    }

    private func stepButton(systemName: String, delta: Int, label: String) -> some View {
        Button {
            session.stepSelection(by: delta)
        } label: {
            Image(systemName: systemName)
                .frame(width: 36, height: 32)
        }
        .accessibilityLabel(label)
        .disabled(session.people.count < 2)
    }

    private func versionButton(_ version: FaceVersion, personID: Int) -> some View {
        let shown = session.choices[personID] ?? session.baseShotIndex
        let selected = shown == version.shotIndex
        let isBest = session.automaticChoices[personID] == version.shotIndex
        let title: String = {
            if !version.canUse { return "Poor match" }
            if version.shotIndex == session.baseShotIndex { return "Base" }
            if isBest { return "Best" }
            return "Shot \(version.shotIndex + 1)"
        }()
        return Button {
            session.choose(personID: personID, shotIndex: version.shotIndex)
        } label: {
            VStack(spacing: 2) {
                faceThumbnail(version.thumbnailJPEG, side: 72, selected: selected)
                Text(title)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .frame(minWidth: 76)
            .opacity(version.canUse ? 1 : 0.4)
        }
        .disabled(!version.canUse || session.isUpdating)
        .accessibilityLabel("Shot \(version.shotIndex + 1)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Photos-style pinch and pan. Face boxes are drawn in screen space, above the
/// zoomed photo, so the stroke and the number stay sharp at any zoom.
private struct ZoomablePhoto: UIViewRepresentable {
    struct FaceMark: Equatable {
        var id: Int
        var number: Int
        var hotspot: Rect2D
    }

    var image: UIImage
    var topInset: CGFloat
    var bottomInset: CGFloat
    /// Height of the bottom pill band, even while the pill is drawn at the top.
    var pillClearance: CGFloat
    var chooserOnTop: Bool
    var faces: [FaceMark]
    var showsFaceMarks: Bool
    var faceRevealGeneration: Int
    var focusID: Int?
    var focus: Rect2D?
    var onTap: (CGPoint) -> Void
    var onPeek: (Bool) -> Void
    var onChooserEdge: (LayoutGuide.FloatingChooserEdge) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIView(context: Context) -> ZoomScrollView {
        let view = ZoomScrollView()
        view.onTap = onTap
        view.onPeek = onPeek
        return view
    }

    func updateUIView(_ view: ZoomScrollView, context: Context) {
        view.onTap = onTap
        view.onPeek = onPeek
        view.topInset = topInset
        view.bottomInset = bottomInset
        view.pillClearance = pillClearance
        view.chooserOnTop = chooserOnTop
        view.onChooserEdge = onChooserEdge
        view.faces = faces
        view.showsFaceMarks = showsFaceMarks
        view.beginFaceRevealIfNeeded(faceRevealGeneration)
        let imageChanged = view.imageView.image !== image
        if imageChanged {
            view.imageView.image = image
        }
        let focusChanged = context.coordinator.focusID != focusID
            || context.coordinator.topInset != topInset
            || context.coordinator.bottomInset != bottomInset
        context.coordinator.focusID = focusID
        context.coordinator.topInset = topInset
        context.coordinator.bottomInset = bottomInset
        view.focusRect = focus
        // A new photo has to be fitted again. Leaving the old zoom scale
        // shrinks the next picture to a thumbnail in the middle of the screen.
        view.relayout(resetZoom: imageChanged)
        if focusChanged || imageChanged {
            if let focus {
                view.zoomTo(normalized: focus, animated: context.coordinator.didFocus && !imageChanged)
            } else if context.coordinator.didFocus || imageChanged {
                view.clearFocus(animated: context.coordinator.didFocus && !imageChanged)
            }
            context.coordinator.didFocus = focus != nil
        }
    }

    final class Coordinator {
        var focusID: Int?
        var topInset: CGFloat = -1
        var bottomInset: CGFloat = -1
        var didFocus = false
    }
}

private final class ZoomScrollView: UIScrollView, UIScrollViewDelegate, UIGestureRecognizerDelegate {
    let canvas = UIView()
    let imageView = UIImageView()
    let boxes = FaceBoxOverlay()
    var onTap: ((CGPoint) -> Void)?
    var onPeek: ((Bool) -> Void)?
    var onChooserEdge: ((LayoutGuide.FloatingChooserEdge) -> Void)?
    var topInset: CGFloat = 0
    var bottomInset: CGFloat = 0
    var pillClearance: CGFloat = 0
    var chooserOnTop = false
    var faces: [ZoomablePhoto.FaceMark] = []
    var showsFaceMarks = true
    private var appliedRevealGeneration = 0
    var focusRect: Rect2D?
    var fittedSize: CGSize = .zero
    private var appliedFit: CGSize = .zero
    private var suppressTap = false
    private var centering = false
    private var pendingFocus: (rect: Rect2D, animated: Bool)?
    private var lastBounds: CGSize = .zero
    /// After the user pinches or pans, do not yank the photo back onto the face.
    private var userMoved = false
    private var displayLink: CADisplayLink?

    override init(frame: CGRect) {
        super.init(frame: frame)
        delegate = self
        minimumZoomScale = 1
        maximumZoomScale = 8
        bouncesZoom = true
        bounces = true
        alwaysBounceVertical = true
        alwaysBounceHorizontal = true
        showsVerticalScrollIndicator = false
        showsHorizontalScrollIndicator = false
        contentInsetAdjustmentBehavior = .never
        backgroundColor = .black
        delaysContentTouches = false
        canvas.backgroundColor = .clear
        boxes.backgroundColor = .clear
        boxes.isUserInteractionEnabled = false
        imageView.isUserInteractionEnabled = false
        canvas.addSubview(imageView)
        addSubview(canvas)
        // Above the zooming canvas, so UIKit does not scale the stroke or the badge.
        addSubview(boxes)

        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(doubleTapped))
        doubleTap.numberOfTapsRequired = 2
        addGestureRecognizer(doubleTap)

        let single = UITapGestureRecognizer(target: self, action: #selector(singleTapped))
        single.require(toFail: doubleTap)
        addGestureRecognizer(single)

        let hold = UILongPressGestureRecognizer(target: self, action: #selector(held))
        hold.minimumPressDuration = 0.5
        hold.allowableMovement = 30
        hold.cancelsTouchesInView = false
        hold.delegate = self
        addGestureRecognizer(hold)
    }

    required init?(coder: NSCoder) {
        nil
    }

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
    ) -> Bool {
        gestureRecognizer is UILongPressGestureRecognizer || other is UILongPressGestureRecognizer
    }

    func relayout(resetZoom: Bool) {
        guard let image = imageView.image, bounds.width > 1, bounds.height > 1 else { return }
        // Fit the whole pane. The buttons and the face bar float on the picture,
        // so they do not leave an empty band under it.
        let available = bounds.size
        let fit = fitted(image.size, in: available)
        guard fit.width > 1, fit.height > 1 else { return }
        let sizeChanged = abs(fit.width - appliedFit.width) > 0.5 || abs(fit.height - appliedFit.height) > 0.5
        let canvasMismatch = abs(canvas.bounds.width - fit.width) > 0.5 || abs(canvas.bounds.height - fit.height) > 0.5
        let boundsChanged = bounds.size != lastBounds
        lastBounds = bounds.size
        fittedSize = fit
        if sizeChanged || resetZoom || canvasMismatch {
            // Zoom back to 1 before resizing. Doing it afterwards lets the
            // scroll view treat the new frame as already zoomed and shrink it.
            setZoomScale(1, animated: false)
            appliedFit = fit
            canvas.transform = .identity
            canvas.frame = CGRect(origin: .zero, size: fit)
            imageView.frame = canvas.bounds
            contentSize = fit
            minimumZoomScale = 1
            maximumZoomScale = 8
            setZoomScale(1, animated: false)
            if !resetZoom, let focusRect {
                pendingFocus = (focusRect, false)
            }
        }
        placeBoxes()
        centerIfSmaller()
        if boundsChanged, focusRect != nil, pendingFocus == nil, !userMoved {
            pendingFocus = (focusRect!, false)
        }
    }

    func zoomTo(normalized: Rect2D, animated: Bool) {
        userMoved = false
        pendingFocus = (normalized, animated)
        relayout(resetZoom: false)
        applyPendingFocus()
    }

    func clearFocus(animated: Bool) {
        pendingFocus = nil
        focusRect = nil
        userMoved = false
        setZoomScale(minimumZoomScale, animated: animated)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        relayout(resetZoom: false)
        applyPendingFocus()
    }

    private func applyPendingFocus() {
        guard let pending = pendingFocus, fittedSize.width > 1, fittedSize.height > 1 else { return }
        pendingFocus = nil
        let content = LayoutGuide.faceContentRect(
            normalizedTopLeft: pending.rect,
            fitWidth: Double(fittedSize.width),
            fitHeight: Double(fittedSize.height)
        )
        let clearance = LayoutGuide.chooserFaceRect(content)
        let rect = CGRect(
            x: content.x,
            y: content.y,
            width: max(1, content.width),
            height: max(1, content.height)
        ).insetBy(dx: -content.width * 1.2, dy: -content.height * 1.45)
        zoom(to: rect, animated: false)
        // A face zoom that fills the screen crops the chin and goes soft.
        if zoomScale > 3 {
            setZoomScale(3, animated: false)
        }
        // Zoom changes the content size. Refresh the insets before clamping,
        // otherwise a landscape photo is judged with the unzoomed spare space.
        centerIfSmaller()
        // Center the face across the pane. A landscape photo that is still
        // shorter than the pane stays pinned vertically, but it can pan sideways.
        let faceCenterX = content.midX * Double(zoomScale)
        contentOffset.x = CGFloat(LayoutGuide.clampedContentOffsetX(
            proposed: faceCenterX - Double(bounds.width) / 2,
            contentWidth: Double(contentSize.width),
            viewportWidth: Double(bounds.width),
            insetLeft: Double(max(0, contentInset.left)),
            insetRight: Double(max(0, contentInset.right))
        ))
        // Sit the head in the open band, then lift it if the chin would land
        // under the floating chooser. The user can still pan afterward.
        let faceCenterY = content.midY * zoomScale
        let clearCenter = topInset + max(0, bounds.height - topInset - bottomInset) / 2
        contentOffset.y = faceCenterY - clearCenter
        let chinShift = LayoutGuide.chinClearanceShift(
            faceBottom: clearance.maxY * Double(zoomScale),
            contentOffsetY: Double(contentOffset.y),
            viewportHeight: Double(bounds.height),
            bottomClearance: Double(bottomInset)
        )
        contentOffset.y += CGFloat(chinShift)
        let insetTop = max(0, Double(bounds.height - contentSize.height))
        contentOffset.y = CGFloat(LayoutGuide.clampedContentOffsetY(
            proposed: Double(contentOffset.y),
            contentHeight: Double(contentSize.height),
            viewportHeight: Double(bounds.height),
            insetTop: insetTop,
            insetBottom: 0
        ))
        placeBoxes()
        reportChooserEdge()
    }

    /// Photo rectangle in the overlay's drawing space, origin at the visible top-left.
    /// Uses the live zoom scale and content offset so a pinch moves the boxes with the photo.
    private func displayedImageFrame() -> CGRect {
        // Size the photo from the current fit and zoom. After a rotation the
        // presentation layer can still report the previous orientation's canvas,
        // and mapping the boxes onto that stale frame slides them off the faces.
        let frame = LayoutGuide.displayedPhotoFrame(
            fittedWidth: Double(fittedSize.width),
            fittedHeight: Double(fittedSize.height),
            zoom: Double(zoomScale),
            canvasOriginX: Double(canvas.frame.origin.x),
            canvasOriginY: Double(canvas.frame.origin.y),
            contentOffsetX: Double(contentOffset.x),
            contentOffsetY: Double(contentOffset.y)
        )
        return CGRect(x: frame.x, y: frame.y, width: frame.width, height: frame.height)
    }

    /// Tell the stage whether this face can clear a bottom chooser. The check
    /// always uses the bottom pill band, so moving the pill to the top does
    /// not immediately send it back down.
    private func reportChooserEdge() {
        guard pillClearance > 1, let focusRect, fittedSize.width > 1, fittedSize.height > 1, bounds.height > 1 else {
            onChooserEdge?(.bottom)
            return
        }
        let content = LayoutGuide.chooserFaceRect(LayoutGuide.faceContentRect(
            normalizedTopLeft: focusRect,
            fitWidth: Double(fittedSize.width),
            fitHeight: Double(fittedSize.height)
        ))
        let zoom = Double(zoomScale)
        let viewportHeight = Double(bounds.height)
        // Judge the face where the photo actually sits after the pan clamp.
        // A landscape cave photo is pinned to the bottom of the pane, so the
        // chin cannot be lifted out from under a bottom pill.
        let live = LayoutGuide.faceViewportRect(
            faceContent: content,
            zoom: zoom,
            contentOffsetY: Double(contentOffset.y),
            contentOffsetX: Double(contentOffset.x)
        )
        let edge = LayoutGuide.floatingChooserEdge(
            faceViewport: live,
            viewportHeight: viewportHeight,
            bottomClearance: Double(pillClearance),
            currentlyOnTop: chooserOnTop
        )
        onChooserEdge?(edge)
    }

    /// Stagger the outlines only when a finished picture first opens.
    func beginFaceRevealIfNeeded(_ generation: Int) {
        guard generation > 0, generation != appliedRevealGeneration, !faces.isEmpty else { return }
        appliedRevealGeneration = generation
        boxes.beginReveal(faceCount: faces.count)
    }

    private func placeBoxes() {
        boxes.frame = CGRect(origin: contentOffset, size: bounds.size)
        boxes.isHidden = !showsFaceMarks
        bringSubviewToFront(boxes)
        guard showsFaceMarks, fittedSize.width > 1 else {
            boxes.boxes = []
            return
        }
        let imageFrame = displayedImageFrame()
        guard imageFrame.width > 1, imageFrame.height > 1 else {
            boxes.boxes = []
            return
        }
        let drawn = Rect2D(
            x: Double(imageFrame.minX),
            y: Double(imageFrame.minY),
            width: Double(imageFrame.width),
            height: Double(imageFrame.height)
        )
        boxes.boxes = faces.map { face in
            let placed = LayoutGuide.clippedFaceOverlay(
                LayoutGuide.faceOverlayRect(normalizedTopLeft: face.hotspot, imageFrame: drawn),
                to: drawn
            )
            return FaceBoxOverlay.Box(
                rect: CGRect(x: placed.x, y: placed.y, width: placed.width, height: placed.height),
                number: face.number,
                selected: face.id == focusIdentity
            )
        }
    }

    private func startTracking() {
        guard displayLink == nil else { return }
        let link = CADisplayLink(target: self, selector: #selector(trackLiveTransform))
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    private func stopTracking() {
        displayLink?.invalidate()
        displayLink = nil
        placeBoxes()
    }

    @objc private func trackLiveTransform() {
        placeBoxes()
    }

    private var focusIdentity: Int? {
        focusRect == nil ? nil : faces.first { rectsMatch($0.hotspot, focusRect!) }?.id
    }

    private func rectsMatch(_ lhs: Rect2D, _ rhs: Rect2D) -> Bool {
        abs(lhs.x - rhs.x) < 0.000_1 && abs(lhs.y - rhs.y) < 0.000_1
            && abs(lhs.width - rhs.width) < 0.000_1 && abs(lhs.height - rhs.height) < 0.000_1
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? {
        canvas
    }

    func scrollViewDidZoom(_ scrollView: UIScrollView) {
        placeBoxes()
        centerIfSmaller()
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        placeBoxes()
        reportChooserEdge()
    }

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        userMoved = true
        startTracking()
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if !decelerate { stopTracking() }
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        stopTracking()
    }

    func scrollViewWillBeginZooming(_ scrollView: UIScrollView, with view: UIView?) {
        userMoved = true
        startTracking()
    }

    func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) {
        stopTracking()
    }

    func centerIfSmaller() {
        guard !centering, zoomScale >= minimumZoomScale - 0.01 else { return }
        centering = true
        defer { centering = false }
        let spareW = max(0, (bounds.width - contentSize.width) / 2)
        // Sit the picture on the control band. Spare space stays above it,
        // behind the glass buttons, not as a gap under the photo.
        let spareH = max(0, bounds.height - contentSize.height)
        let inset = UIEdgeInsets(top: spareH, left: spareW, bottom: 0, right: spareW)
        if inset != contentInset {
            contentInset = inset
        }
        // Pin only the axis that is smaller than the pane. A landscape photo
        // can be shorter than the pane and still wider than it, and resetting
        // X would leave a right-edge face off screen.
        var next = contentOffset
        var moved = false
        if contentSize.width < bounds.width - 1 {
            let pinnedX = -inset.left
            if abs(next.x - pinnedX) > 0.5 {
                next.x = pinnedX
                moved = true
            }
        }
        if contentSize.height < bounds.height - 1 {
            let pinnedY = -inset.top
            if abs(next.y - pinnedY) > 0.5 {
                next.y = pinnedY
                moved = true
            }
        }
        if moved {
            contentOffset = next
        }
        placeBoxes()
        reportChooserEdge()
        DispatchQueue.main.async { [weak self] in
            self?.placeBoxes()
            self?.reportChooserEdge()
        }
    }

    @objc private func doubleTapped(_ recognizer: UITapGestureRecognizer) {
        if zoomScale > minimumZoomScale * 1.05 {
            setZoomScale(minimumZoomScale, animated: true)
            return
        }
        let point = recognizer.location(in: canvas)
        let scale = min(maximumZoomScale, 2.5)
        let width = bounds.width / scale
        let height = max(1, (bounds.height - topInset - bottomInset) / scale)
        zoom(to: CGRect(x: point.x - width / 2, y: point.y - height / 2, width: width, height: height), animated: true)
    }

    @objc private func singleTapped(_ recognizer: UITapGestureRecognizer) {
        guard !suppressTap else { return }
        let point = recognizer.location(in: canvas)
        guard fittedSize.width > 1, fittedSize.height > 1 else { return }
        onTap?(CGPoint(x: point.x / fittedSize.width, y: point.y / fittedSize.height))
    }

    @objc private func held(_ recognizer: UILongPressGestureRecognizer) {
        switch recognizer.state {
        case .began:
            suppressTap = true
            onPeek?(true)
        case .ended, .cancelled, .failed:
            onPeek?(false)
            DispatchQueue.main.async { [weak self] in
                self?.suppressTap = false
            }
        default:
            break
        }
    }

    private func fitted(_ image: CGSize, in bounds: CGSize) -> CGSize {
        guard image.width > 0, image.height > 0, bounds.width > 0, bounds.height > 0 else { return .zero }
        let scale = min(bounds.width / image.width, bounds.height / image.height)
        return CGSize(width: image.width * scale, height: image.height * scale)
    }
}

private final class FaceBoxOverlay: UIView {
    struct Box {
        var rect: CGRect
        var number: Int
        var selected: Bool
    }

    var boxes: [Box] = [] {
        didSet { setNeedsDisplay() }
    }

    private var revealStartedAt: CFTimeInterval?
    private var revealLink: CADisplayLink?

    func beginReveal(faceCount: Int) {
        revealLink?.invalidate()
        revealLink = nil
        if UIAccessibility.isReduceMotionEnabled || faceCount <= 0 {
            revealStartedAt = nil
            setNeedsDisplay()
            return
        }
        revealStartedAt = CACurrentMediaTime()
        let link = CADisplayLink(target: self, selector: #selector(tickReveal))
        link.add(to: .main, forMode: .common)
        revealLink = link
        setNeedsDisplay()
    }

    @objc private func tickReveal() {
        setNeedsDisplay()
        guard let started = revealStartedAt else {
            revealLink?.invalidate()
            revealLink = nil
            return
        }
        if CACurrentMediaTime() - started >= FaceRevealTiming.totalDuration(faceCount: boxes.count) {
            revealStartedAt = nil
            revealLink?.invalidate()
            revealLink = nil
            setNeedsDisplay()
        }
    }

    private func revealAlpha(for index: Int) -> CGFloat {
        guard let started = revealStartedAt else { return 1 }
        let elapsed = CACurrentMediaTime() - started
        let delay = FaceRevealTiming.delay(for: index)
        let fade = FaceRevealTiming.fadeDuration
        if elapsed <= delay { return 0 }
        return CGFloat(min(1, (elapsed - delay) / fade))
    }

    override func draw(_ rect: CGRect) {
        let badge: CGFloat = 22
        let centers = badgeCenters(badge: badge)
        for (index, pair) in zip(boxes, centers).enumerated() {
            let box = pair.0
            let center = pair.1
            let alpha = revealAlpha(for: index)
            guard alpha > 0.01 else { continue }
            let color = (box.selected ? UIColor.tintColor : UIColor.white).withAlphaComponent(alpha)
            let path = UIBezierPath(roundedRect: box.rect, cornerRadius: 10)
            color.setStroke()
            path.lineWidth = box.selected ? 2.5 : 2
            path.stroke()

            let badgeRect = CGRect(x: center.x - badge / 2, y: center.y - badge / 2, width: badge, height: badge)
            UIColor.black.withAlphaComponent(0.82 * alpha).setFill()
            UIBezierPath(ovalIn: badgeRect).fill()
            let text = "\(box.number)" as NSString
            let style = NSMutableParagraphStyle()
            style.alignment = .center
            let font = UIFont.systemFont(ofSize: 12, weight: .bold)
            let textRect = badgeRect.offsetBy(dx: 0, dy: (badge - font.lineHeight) / 2)
            text.draw(
                in: textRect,
                withAttributes: [
                    .font: font,
                    .foregroundColor: UIColor.white.withAlphaComponent(alpha),
                    .paragraphStyle: style
                ]
            )
        }
    }

    /// Small badges sit just above the box. Neighbors slide apart so a number
    /// never lands on the next face.
    private func badgeCenters(badge: CGFloat) -> [CGPoint] {
        var centers = boxes.map { box in
            CGPoint(x: box.rect.midX, y: box.rect.minY - badge * 0.65)
        }
        for _ in 0..<10 {
            for i in centers.indices {
                for j in centers.indices where j > i {
                    let dx = centers[j].x - centers[i].x
                    let dy = centers[j].y - centers[i].y
                    guard abs(dx) < badge + 4, abs(dy) < badge else { continue }
                    let push = ((badge + 4) - abs(dx)) / 2 + 1
                    if dx >= 0 {
                        centers[i].x -= push
                        centers[j].x += push
                    } else {
                        centers[i].x += push
                        centers[j].x -= push
                    }
                }
            }
        }
        for index in centers.indices {
            if centers[index].y < badge / 2 {
                centers[index].y = boxes[index].rect.minY + badge * 0.7
                centers[index].x = boxes[index].rect.maxX + badge * 0.6
            }
        }
        return centers
    }
}
