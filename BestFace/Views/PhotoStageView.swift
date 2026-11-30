import SwiftUI
import UIKit

/// Where the fitted photo sits inside the scroll view, so the face frames can follow a pinch.
private struct PhotoViewport: Equatable {
    var zoom: CGFloat = 1
    var offset: CGPoint = .zero
    var fit: CGSize = .zero
}

struct PhotoStageView: View {
    @Bindable var session: SessionModel
    /// Points at the top of the photo covered by the floating buttons.
    var topClearance: CGFloat = 0
    /// Points at the bottom of the photo covered by the picker sheet.
    var bottomClearance: CGFloat = 0
    @State private var holdingOriginal = false
    @State private var viewport = PhotoViewport()

    var body: some View {
        let showOriginal = holdingOriginal || session.showingOriginal
        let chrome = !session.photoChromeHidden
        VStack(spacing: 10) {
            GeometryReader { geo in
                let image = (showOriginal ? session.baseImage : session.resultImage) ?? session.resultImage
                ZStack {
                    Color.black
                    if let image {
                        ZoomablePhoto(
                            image: image,
                            topInset: chrome ? topClearance : 0,
                            bottomInset: chrome ? bottomClearance : 0,
                            focusID: session.selectedPersonID,
                            focus: session.selectedPerson?.hotspot,
                            onTap: { point in
                                handleTap(at: point, image: image)
                            },
                            onPeek: { holding in
                                holdingOriginal = holding
                            },
                            onViewport: { next in
                                if next != viewport {
                                    viewport = next
                                }
                            }
                        )
                        .accessibilityLabel(showOriginal ? "Original photo" : "Blended photo")
                        if chrome, viewport.fit.width > 1 {
                            ForEach(Array(session.people.enumerated()), id: \.element.id) { index, person in
                                let rect = LayoutGuide.viewRect(
                                    normalizedTopLeft: person.hotspot,
                                    imageWidth: Double(image.size.width),
                                    imageHeight: Double(image.size.height),
                                    containerWidth: Double(viewport.fit.width),
                                    containerHeight: Double(viewport.fit.height)
                                )
                                faceMark(person: person, number: index + 1, rect: rect)
                            }
                        }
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

                Text(holdingOriginal ? "Showing the original" : "Pinch to zoom. Hold the photo to compare. Double-tap to zoom.")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.8))
                    .padding(.bottom, 4)
            }
        }
        .padding(.bottom, chrome ? 4 : 0)
        .background(Color.black)
    }

    private func handleTap(at point: CGPoint, image: UIImage) {
        if let personID = faceID(at: point, image: image) {
            session.selectPerson(personID)
            return
        }
        session.tapAwayFromFaces()
    }

    private func contentPoint(_ point: CGPoint) -> CGPoint {
        CGPoint(
            x: point.x * viewport.zoom - viewport.offset.x,
            y: point.y * viewport.zoom - viewport.offset.y
        )
    }

    private func faceID(at point: CGPoint, image: UIImage) -> Int? {
        guard viewport.fit.width > 1 else { return nil }
        var best: (id: Int, area: Double)?
        for person in session.people {
            let rect = LayoutGuide.viewRect(
                normalizedTopLeft: person.hotspot,
                imageWidth: Double(image.size.width),
                imageHeight: Double(image.size.height),
                containerWidth: Double(viewport.fit.width),
                containerHeight: Double(viewport.fit.height)
            )
            let center = contentPoint(CGPoint(x: rect.midX, y: rect.midY))
            let boxWidth = max(rect.width * Double(viewport.zoom), 44)
            let boxHeight = max(rect.height * Double(viewport.zoom), 44)
            let box = CGRect(
                x: center.x - boxWidth / 2,
                y: center.y - boxHeight / 2,
                width: boxWidth,
                height: boxHeight
            )
            guard box.contains(point) else { continue }
            let area = boxWidth * boxHeight
            if best == nil || area < best!.area {
                best = (person.id, area)
            }
        }
        return best?.id
    }

    private func faceMark(person: ReviewPerson, number: Int, rect: Rect2D) -> some View {
        let selected = session.selectedPersonID == person.id
        let boxCenter = contentPoint(CGPoint(x: rect.midX, y: rect.midY))
        let boxWidth = max(rect.width * Double(viewport.zoom), 44)
        let boxHeight = max(rect.height * Double(viewport.zoom), 44)
        return RoundedRectangle(cornerRadius: 8, style: .continuous)
            .strokeBorder(selected ? Color.accentColor : Color.white.opacity(0.9), lineWidth: selected ? 2.5 : 1.5)
            .background(
                (selected ? Color.accentColor : Color.white).opacity(selected ? 0.12 : 0.02),
                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
            )
            .overlay(alignment: .topTrailing) {
                Text("\(number)")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.white)
                    .frame(width: 18, height: 18)
                    .background(.black.opacity(0.72), in: Circle())
                    .offset(x: 6, y: -6)
            }
            .frame(width: CGFloat(boxWidth), height: CGFloat(boxHeight))
            .position(boxCenter)
            .allowsHitTesting(false)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Face \(number)")
            .accessibilityHint("Zooms to this face and shows the other versions")
            .accessibilityAddTraits(.isButton)
            .accessibilityAddTraits(selected ? .isSelected : [])
            .accessibilityAction(.default) {
                session.selectPerson(person.id)
            }
    }
}

/// Photos-style pinch and pan. The smallest steady zoom is aspect-fit. Pinching
/// smaller, or dragging the picture off the screen, springs back on release.
/// A double-tap toggles fit and a closer view. A hold of half a second peeks
/// at the original while the finger is still down.
private struct ZoomablePhoto: UIViewRepresentable {
    var image: UIImage
    var topInset: CGFloat
    var bottomInset: CGFloat
    var focusID: Int?
    var focus: Rect2D?
    var onTap: (CGPoint) -> Void
    var onPeek: (Bool) -> Void
    var onViewport: (PhotoViewport) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIView(context: Context) -> ZoomScrollView {
        let view = ZoomScrollView()
        view.onTap = onTap
        view.onPeek = onPeek
        view.onViewport = { [weak view] in
            guard let view else { return }
            onViewport(PhotoViewport(zoom: view.zoomScale, offset: view.contentOffset, fit: view.fittedSize))
        }
        return view
    }

    func updateUIView(_ view: ZoomScrollView, context: Context) {
        view.onTap = onTap
        view.onPeek = onPeek
        view.topInset = topInset
        view.bottomInset = bottomInset
        let imageChanged = view.imageView.image !== image
        if imageChanged {
            view.imageView.image = image
        }
        view.relayout(resetZoom: imageChanged && context.coordinator.fittedOnce == false)
        context.coordinator.fittedOnce = true
        if context.coordinator.focusID != focusID {
            context.coordinator.focusID = focusID
            if let focus {
                view.zoomTo(normalized: focus, animated: true)
            } else if context.coordinator.didFocus {
                view.clearFocus(animated: true)
            }
            context.coordinator.didFocus = true
        } else {
            view.centerIfSmaller()
        }
        onViewport(PhotoViewport(zoom: view.zoomScale, offset: view.contentOffset, fit: view.fittedSize))
    }

    final class Coordinator {
        var focusID: Int?
        var didFocus = false
        var fittedOnce = false
    }
}

private final class ZoomScrollView: UIScrollView, UIScrollViewDelegate, UIGestureRecognizerDelegate {
    let imageView = UIImageView()
    var onTap: ((CGPoint) -> Void)?
    var onPeek: ((Bool) -> Void)?
    var onViewport: (() -> Void)?
    var topInset: CGFloat = 0
    var bottomInset: CGFloat = 0
    var fittedSize: CGSize = .zero
    private var appliedImageSize: CGSize = .zero
    private var suppressTap = false
    private var centering = false
    private var pendingFocus: (rect: Rect2D, animated: Bool)?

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
        imageView.isUserInteractionEnabled = false
        addSubview(imageView)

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
        let available = CGSize(
            width: bounds.width,
            height: max(1, bounds.height - topInset - bottomInset)
        )
        let fit = fitted(image.size, in: available)
        guard fit.width > 1, fit.height > 1 else { return }
        let sizeChanged = abs(fit.width - appliedImageSize.width) > 0.5 || abs(fit.height - appliedImageSize.height) > 0.5
        if sizeChanged || resetZoom {
            let keep = resetZoom ? 1 : zoomScale
            appliedImageSize = fit
            fittedSize = fit
            imageView.frame = CGRect(origin: .zero, size: fit)
            contentSize = fit
            minimumZoomScale = 1
            maximumZoomScale = 8
            setZoomScale(min(maximumZoomScale, max(1, keep)), animated: false)
        } else {
            fittedSize = fit
        }
        centerIfSmaller()
    }

    func zoomTo(normalized: Rect2D, animated: Bool) {
        pendingFocus = (normalized, animated)
        relayout(resetZoom: false)
        applyPendingFocus()
    }

    func clearFocus(animated: Bool) {
        pendingFocus = nil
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
        let rect = CGRect(
            x: pending.rect.x * fittedSize.width,
            y: pending.rect.y * fittedSize.height,
            width: max(1, pending.rect.width * fittedSize.width),
            height: max(1, pending.rect.height * fittedSize.height)
        ).insetBy(
            dx: -pending.rect.width * fittedSize.width * 0.35,
            dy: -pending.rect.height * fittedSize.height * 0.35
        )
        zoom(to: rect, animated: pending.animated)
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? {
        imageView
    }

    func scrollViewDidZoom(_ scrollView: UIScrollView) {
        centerIfSmaller()
        onViewport?()
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        onViewport?()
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
        let point = recognizer.location(in: imageView)
        let scale = min(maximumZoomScale, 2.5)
        let width = bounds.width / scale
        let height = max(1, (bounds.height - topInset - bottomInset) / scale)
        zoom(to: CGRect(x: point.x - width / 2, y: point.y - height / 2, width: width, height: height), animated: true)
    }

    @objc private func singleTapped(_ recognizer: UITapGestureRecognizer) {
        guard !suppressTap else { return }
        onTap?(recognizer.location(in: self))
    }

    /// `.began` fires once the finger has been down for 0.5 s, still pressed.
    /// Release and cancel drop the peek immediately. It is not a toggle.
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
