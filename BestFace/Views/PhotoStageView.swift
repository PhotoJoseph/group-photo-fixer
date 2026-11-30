import SwiftUI
import UIKit

struct PhotoStageView: View {
    @Bindable var session: SessionModel
    @State private var scale: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var settledScale: CGFloat = 1
    @State private var settledOffset: CGSize = .zero
    @State private var holdingOriginal = false

    var body: some View {
        let showOriginal = holdingOriginal || session.showingOriginal
        VStack(spacing: 10) {
            GeometryReader { geo in
                let image = (showOriginal ? session.baseImage : session.resultImage) ?? session.resultImage
                ZStack {
                    Color.black
                    if let image {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFit()
                            .frame(width: geo.size.width, height: geo.size.height)
                            .scaleEffect(scale, anchor: .center)
                            .offset(offset)
                            .animation(.easeInOut(duration: 0.22), value: session.renderGeneration)
                            .accessibilityLabel(showOriginal ? "Original photo" : "Blended photo")
                        ForEach(Array(session.people.enumerated()), id: \.element.id) { index, person in
                            let rect = LayoutGuide.viewRect(
                                normalizedTopLeft: person.hotspot,
                                imageWidth: Double(image.size.width),
                                imageHeight: Double(image.size.height),
                                containerWidth: Double(geo.size.width),
                                containerHeight: Double(geo.size.height)
                            )
                            faceButton(person: person, number: index + 1, rect: rect, in: geo.size, image: image)
                        }
                    }
                }
                .frame(width: geo.size.width, height: geo.size.height)
                .contentShape(Rectangle())
                .gesture(magnify)
                .simultaneousGesture(pan)
                .onLongPressGesture(minimumDuration: 0.2, maximumDistance: 30, perform: {}, onPressingChanged: { pressing in
                    holdingOriginal = pressing
                })
                .onChange(of: session.selectedPersonID) { _, _ in
                    focusSelection(in: geo.size, image: image)
                }
                .onAppear {
                    focusSelection(in: geo.size, image: image)
                }
            }

            Picker("Which picture", selection: $session.showingOriginal) {
                Text("Before").tag(true)
                Text("After").tag(false)
            }
            .pickerStyle(.segmented)
            .frame(maxWidth: 280)
            .padding(.horizontal, 16)
            .accessibilityHint("Before is the best single photo. After includes the swapped faces. You can also hold the photo to compare.")

            Text(holdingOriginal ? "Showing the original" : "Pinch to zoom. Hold the photo to compare.")
                .font(.caption)
                .foregroundStyle(.white.opacity(0.8))
                .padding(.bottom, 4)
        }
        .padding(.bottom, 4)
        .background(Color.black)
    }

    private var magnify: some Gesture {
        MagnifyGesture()
            .onChanged { value in
                scale = min(8, max(1, settledScale * value.magnification))
            }
            .onEnded { value in
                scale = min(8, max(1, settledScale * value.magnification))
                settledScale = scale
            }
    }

    private var pan: some Gesture {
        DragGesture()
            .onChanged { value in
                offset = CGSize(
                    width: settledOffset.width + value.translation.width,
                    height: settledOffset.height + value.translation.height
                )
            }
            .onEnded { value in
                offset = CGSize(
                    width: settledOffset.width + value.translation.width,
                    height: settledOffset.height + value.translation.height
                )
                settledOffset = offset
            }
    }

    private func focusSelection(in size: CGSize, image: UIImage?) {
        guard size.width > 1, size.height > 1, let image,
              let personID = session.selectedPersonID,
              let person = session.people.first(where: { $0.id == personID }) else {
            settle(scale: 1, offset: .zero)
            return
        }
        let face = LayoutGuide.viewRect(
            normalizedTopLeft: person.hotspot,
            imageWidth: Double(image.size.width),
            imageHeight: Double(image.size.height),
            containerWidth: Double(size.width),
            containerHeight: Double(size.height)
        )
        let zoom = LayoutGuide.zoomOntoFace(
            face: face,
            containerWidth: Double(size.width),
            containerHeight: Double(size.height)
        )
        settle(scale: CGFloat(zoom.scale), offset: CGSize(width: zoom.offsetX, height: zoom.offsetY))
    }

    private func settle(scale newScale: CGFloat, offset newOffset: CGSize) {
        settledScale = newScale
        settledOffset = newOffset
        withAnimation(.easeInOut(duration: 0.35)) {
            scale = newScale
            offset = newOffset
        }
    }

    /// A point on the unscaled photo, after the pinch and pan, in the view.
    private func screenPoint(x: Double, y: Double, in size: CGSize) -> CGPoint {
        let centerX = Double(size.width) / 2
        let centerY = Double(size.height) / 2
        return CGPoint(
            x: centerX + (x - centerX) * Double(scale) + Double(offset.width),
            y: centerY + (y - centerY) * Double(scale) + Double(offset.height)
        )
    }

    private func faceButton(person: ReviewPerson, number: Int, rect: Rect2D, in size: CGSize, image: UIImage) -> some View {
        let selected = session.selectedPersonID == person.id
        let boxCenter = screenPoint(x: rect.midX, y: rect.midY, in: size)
        let boxWidth = max(rect.width * Double(scale), 44)
        let boxHeight = max(rect.height * Double(scale), 44)
        return Button {
            session.selectedPersonID = person.id
            focusSelection(in: size, image: image)
        } label: {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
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
        }
        .frame(width: CGFloat(boxWidth), height: CGFloat(boxHeight))
        .position(boxCenter)
        .accessibilityLabel("Face \(number)")
        .accessibilityHint("Zooms to this face and shows the other versions")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
