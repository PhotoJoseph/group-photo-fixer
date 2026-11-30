import SwiftUI
import UIKit

struct PhotoStageView: View {
    @Bindable var session: SessionModel
    /// Points at the top of the photo covered by the floating buttons.
    var topClearance: CGFloat = 0
    /// When the photo is tall, the score note sits on it instead of in the panel.
    var noteOnPhoto = false
    @State private var holdingOriginal = false

    /// The picker sits on the photo only, above Before/After and beside any side panel.
    private let pickerHeight: CGFloat = 148

    var body: some View {
        let showOriginal = holdingOriginal || session.showingOriginal
        let chrome = !session.photoChromeHidden
        let showPicker = chrome && session.selectedPersonID != nil
        VStack(spacing: 10) {
            GeometryReader { geo in
                let image = (showOriginal ? session.baseImage : session.resultImage) ?? session.resultImage
                // A short pane (phone on its side) uses one row so the face
                // stays visible under the top buttons.
                let compactPicker = geo.size.height < 300
                let bar = compactPicker ? CGFloat(84) : pickerHeight
                ZStack(alignment: .bottom) {
                    Color.black
                    if let image {
                        ZoomablePhoto(
                            image: image,
                            topInset: chrome ? topClearance : 0,
                            bottomInset: showPicker ? bar : 0,
                            faces: faceMarks,
                            focusID: session.selectedPersonID,
                            focus: session.selectedPerson?.hotspot,
                            onTap: { point in
                                handleTap(at: point)
                            },
                            onPeek: { holding in
                                holdingOriginal = holding
                            }
                        )
                        .accessibilityLabel(showOriginal ? "Original photo" : "Blended photo")
                    }
                    if showPicker, let person = session.selectedPerson {
                        facePicker(person, compact: compactPicker)
                            .frame(height: bar)
                    }
                }
                .overlay(alignment: .bottom) {
                    if noteOnPhoto && chrome && session.showsScoreInfo {
                        scoreNote
                            .padding(.horizontal, 16)
                            .padding(.bottom, (showPicker ? bar : 0) + 8)
                    }
                }
                .frame(width: geo.size.width, height: geo.size.height)
            }

            if chrome {
                Picker("Which picture", selection: $session.showingOriginal) {
                    Text("Before").tag(true)
                    Text("After").tag(false)
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 280)
                .padding(.horizontal, 16)
                .accessibilityHint("Before is the best single photo. After includes the swapped faces. You can also hold the photo to compare.")

                if session.selectedPersonID == nil {
                    Text(holdingOriginal ? "Showing the original" : "Pinch to zoom. Hold the photo to compare. Double-tap to zoom.")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.8))
                        .padding(.bottom, 4)
                }
            }
        }
        .padding(.bottom, chrome ? 4 : 0)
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

    private func facePicker(_ person: ReviewPerson, compact: Bool) -> some View {
        let number = session.displayNumber(for: person.id)
        let choices = ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(person.versions) { version in
                    versionButton(version, personID: person.id, showsCaption: !compact)
                }
            }
            .padding(.horizontal, 8)
        }
        let previous = Button {
            session.stepSelection(by: -1)
        } label: {
            Image(systemName: "chevron.left")
                .frame(width: 44, height: 32)
        }
        .accessibilityLabel("Previous face")
        .disabled(session.people.count < 2)
        let next = Button {
            session.stepSelection(by: 1)
        } label: {
            Image(systemName: "chevron.right")
                .frame(width: 44, height: 32)
        }
        .accessibilityLabel("Next face")
        .disabled(session.people.count < 2)
        let done = Button("Done") { session.selectedPersonID = nil }
            .fixedSize()
        // One row on a short screen: the 72pt faces stay the same size,
        // and the bar no longer covers Back, Save, or the selected face.
        let bar = compact
            ? AnyView(HStack(spacing: 8) {
                previous
                Text("Face \(number)")
                    .font(.headline)
                    .lineLimit(1)
                choices
                next
                done
            }
            .padding(.horizontal, 8))
            : AnyView(VStack(spacing: 4) {
                HStack(spacing: 8) {
                    previous
                    Text("Face \(number)")
                        .font(.headline)
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    next
                    done
                }
                .padding(.horizontal, 8)
                choices
            })
        return bar
            .padding(.vertical, compact ? 4 : 6)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(.regularMaterial)
    }

    private func versionButton(_ version: FaceVersion, personID: Int, showsCaption: Bool) -> some View {
        let selected = session.choices[personID] == version.shotIndex
        let isBest = session.automaticChoices[personID] == version.shotIndex
        return Button {
            session.choose(personID: personID, shotIndex: version.shotIndex)
        } label: {
            VStack(spacing: 2) {
                faceThumbnail(version.thumbnailJPEG, side: 72, selected: selected)
                if showsCaption {
                    Text(version.canUse ? (isBest ? "Best" : "Shot \(version.shotIndex + 1)") : "Poor match")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(minWidth: 76)
            .opacity(version.canUse ? 1 : 0.4)
        }
        .buttonStyle(.plain)
        .disabled(!version.canUse || session.isUpdating)
        .accessibilityLabel("Shot \(version.shotIndex + 1)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Photos-style pinch and pan. Face boxes are drawn on the photo itself, so they
/// move with every zoom, pan, rotation, and arrow step.
private struct ZoomablePhoto: UIViewRepresentable {
    struct FaceMark: Equatable {
        var id: Int
        var number: Int
        var hotspot: Rect2D
    }

    var image: UIImage
    var topInset: CGFloat
    var bottomInset: CGFloat
    var faces: [FaceMark]
    var focusID: Int?
    var focus: Rect2D?
    var onTap: (CGPoint) -> Void
    var onPeek: (Bool) -> Void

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
        view.faces = faces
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
    var topInset: CGFloat = 0
    var bottomInset: CGFloat = 0
    var faces: [ZoomablePhoto.FaceMark] = []
    var focusRect: Rect2D?
    var fittedSize: CGSize = .zero
    private var appliedFit: CGSize = .zero
    private var suppressTap = false
    private var centering = false
    private var pendingFocus: (rect: Rect2D, animated: Bool)?
    private var lastBounds: CGSize = .zero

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
        canvas.addSubview(boxes)
        addSubview(canvas)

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
        var available = CGSize(
            width: bounds.width,
            height: bounds.height - topInset - bottomInset
        )
        if available.height < 40 {
            available.height = bounds.height
        }
        let fit = fitted(image.size, in: available)
        guard fit.width > 1, fit.height > 1 else { return }
        let sizeChanged = abs(fit.width - appliedFit.width) > 0.5 || abs(fit.height - appliedFit.height) > 0.5
        let boundsChanged = bounds.size != lastBounds
        lastBounds = bounds.size
        fittedSize = fit
        if sizeChanged || resetZoom {
            // Zoom back to 1 before resizing. Doing it afterwards lets the
            // scroll view treat the new frame as already zoomed and shrink it.
            setZoomScale(1, animated: false)
            appliedFit = fit
            canvas.transform = .identity
            canvas.frame = CGRect(origin: .zero, size: fit)
            imageView.frame = canvas.bounds
            boxes.frame = canvas.bounds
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
        if boundsChanged, focusRect != nil, pendingFocus == nil {
            pendingFocus = (focusRect!, false)
        }
    }

    func zoomTo(normalized: Rect2D, animated: Bool) {
        pendingFocus = (normalized, animated)
        relayout(resetZoom: false)
        applyPendingFocus()
    }

    func clearFocus(animated: Bool) {
        pendingFocus = nil
        focusRect = nil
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
        let rect = CGRect(
            x: content.x,
            y: content.y,
            width: max(1, content.width),
            height: max(1, content.height)
        ).insetBy(dx: -content.width * 0.35, dy: -content.height * 0.35)
        zoom(to: rect, animated: pending.animated)
        // zoom(to:) centers the face in the whole photo, including the strip
        // the picker covers. On a short screen that parks the mouth under the bar.
        let clear = bounds.height - topInset - bottomInset
        if bottomInset > 8, clear < bounds.height * 0.62 {
            contentOffset.y += (bottomInset - topInset) / 2
        }
    }

    private func placeBoxes() {
        guard fittedSize.width > 1 else { return }
        boxes.boxes = faces.map { face in
            let content = LayoutGuide.faceContentRect(
                normalizedTopLeft: face.hotspot,
                fitWidth: Double(fittedSize.width),
                fitHeight: Double(fittedSize.height)
            )
            return FaceBoxOverlay.Box(
                rect: CGRect(x: content.x, y: content.y, width: content.width, height: content.height),
                number: face.number,
                selected: face.id == focusIdentity
            )
        }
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
        boxes.frame = imageView.frame
        placeBoxes()
        centerIfSmaller()
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        boxes.frame = imageView.frame
    }

    func centerIfSmaller() {
        guard !centering, zoomScale >= minimumZoomScale - 0.01 else { return }
        centering = true
        defer { centering = false }
        let spareW = max(0, (bounds.width - contentSize.width) / 2)
        let usableH = max(0, bounds.height - topInset - bottomInset)
        let spareH = max(0, (usableH - contentSize.height) / 2)
        let inset = UIEdgeInsets(
            top: topInset + spareH,
            left: spareW,
            bottom: bottomInset + spareH,
            right: spareW
        )
        if inset != contentInset {
            contentInset = inset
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

    override func draw(_ rect: CGRect) {
        for box in boxes {
            let color = box.selected ? UIColor.tintColor : UIColor.white
            let path = UIBezierPath(roundedRect: box.rect, cornerRadius: 8)
            color.withAlphaComponent(box.selected ? 0.12 : 0.02).setFill()
            path.fill()
            color.setStroke()
            path.lineWidth = box.selected ? 2.5 : 1.5
            path.stroke()

            let badge = CGRect(x: box.rect.maxX - 9, y: box.rect.minY - 9, width: 18, height: 18)
            let badgePath = UIBezierPath(ovalIn: badge)
            UIColor.black.withAlphaComponent(0.72).setFill()
            badgePath.fill()
            let text = "\(box.number)" as NSString
            let style = NSMutableParagraphStyle()
            style.alignment = .center
            text.draw(
                in: badge.offsetBy(dx: 0, dy: 1),
                withAttributes: [
                    .font: UIFont.systemFont(ofSize: 11, weight: .bold),
                    .foregroundColor: UIColor.white,
                    .paragraphStyle: style
                ]
            )
        }
    }
}
