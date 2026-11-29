import SwiftUI
import UIKit

struct PhotoStageView: View {
    @Bindable var session: SessionModel

    var body: some View {
        VStack(spacing: 10) {
            GeometryReader { geo in
                let image = session.displayImage
                ZStack {
                    Color.black
                    if let image {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFit()
                            .frame(width: geo.size.width, height: geo.size.height)
                            .accessibilityLabel(session.showingOriginal ? "Best single photo" : "Blended photo")
                        ForEach(Array(session.people.enumerated()), id: \.element.id) { index, person in
                            let rect = LayoutGuide.viewRect(
                                normalizedTopLeft: person.hotspot,
                                imageWidth: Double(image.size.width),
                                imageHeight: Double(image.size.height),
                                containerWidth: Double(geo.size.width),
                                containerHeight: Double(geo.size.height)
                            )
                            faceButton(person: person, number: index + 1, rect: rect)
                        }
                    }
                    if image != nil && !session.showingOriginal && session.isUpdating {
                        ProgressView()
                            .controlSize(.large)
                            .tint(.white)
                    }
                }
                .frame(width: geo.size.width, height: geo.size.height)
            }

            Picker("Which picture", selection: $session.showingOriginal) {
                Text("Before").tag(true)
                Text("After").tag(false)
            }
            .pickerStyle(.segmented)
            .frame(maxWidth: 280)
            .padding(.horizontal, 16)
            .accessibilityHint("Before is the best single photo. After includes the swapped faces.")
        }
        .padding(.bottom, 8)
        .background(Color.black)
    }

    private func faceButton(person: ReviewPerson, number: Int, rect: Rect2D) -> some View {
        let selected = session.selectedPersonID == person.id
        return Button {
            session.selectedPersonID = person.id
        } label: {
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(selected ? Color.accentColor : Color.white.opacity(0.9), lineWidth: selected ? 3 : 1.5)
                    .background(
                        (selected ? Color.accentColor : Color.white).opacity(selected ? 0.18 : 0.04),
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                    )
                Text("\(number)")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(.black.opacity(0.6), in: Capsule())
                    .padding(4)
            }
        }
        .frame(width: max(CGFloat(rect.width), 44), height: max(CGFloat(rect.height), 44))
        .position(x: CGFloat(rect.midX), y: CGFloat(rect.midY))
        .accessibilityLabel("Face \(number)")
        .accessibilityHint("Shows how this face scored in each photo")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
