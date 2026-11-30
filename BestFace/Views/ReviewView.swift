import SwiftUI

struct ReviewView: View {
    @Bindable var session: SessionModel
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var confirmBack = false
    @State private var innerScreenOpen = false

    var body: some View {
        NavigationStack {
            GeometryReader { proxy in
                let image = session.displayImage ?? session.resultImage
                let aspect = image.map { Double($0.size.width) / Double(max($0.size.height, 1)) }
                let frames = LayoutGuide.frames(
                    width: Double(proxy.size.width),
                    height: Double(proxy.size.height),
                    horizontalRegular: horizontalSizeClass == .regular,
                    division: DuoRegions.division(in: proxy),
                    innerScreenOpen: innerScreenOpen,
                    photoAspect: aspect
                )
                let photoWidth = session.photoChromeHidden ? Double(proxy.size.width) : frames.photo.width
                let photoHeight = session.photoChromeHidden ? Double(proxy.size.height) : frames.photo.height
                // A tall photo has room for the score note on the picture.
                // A short one keeps the note in the panel so it does not cover Back or Save.
                let noteOnPhoto = photoHeight >= 420
                // Both panes stay in the tree while the window changes size, so a
                // fold or rotation does not reset the chosen faces. The photo runs
                // under the top buttons; those float on the picture. The face picker
                // stays inside the photo, so it cannot cover this panel or Before/After.
                ZStack(alignment: .topLeading) {
                    PhotoStageView(
                        session: session,
                        topClearance: proxy.safeAreaInsets.top,
                        noteOnPhoto: noteOnPhoto
                    )
                        .frame(
                            width: CGFloat(max(photoWidth, 1.0)),
                            height: CGFloat(max(photoHeight, 1.0))
                        )
                        .offset(
                            x: session.photoChromeHidden ? 0 : CGFloat(frames.photo.x),
                            y: session.photoChromeHidden ? 0 : CGFloat(frames.photo.y)
                        )
                    if !session.photoChromeHidden {
                        FacePanelView(session: session, noteInPanel: !noteOnPhoto)
                            .frame(width: CGFloat(max(frames.panel.width, 1.0)), height: CGFloat(max(frames.panel.height, 1.0)))
                            .offset(x: CGFloat(frames.panel.x), y: CGFloat(frames.panel.y))
                    }
                }
                .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
            }
            .ignoresSafeArea(edges: .top)
            .background(Color.black)
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbar(session.photoChromeHidden ? .hidden : .visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        confirmBack = true
                    } label: {
                        Image(systemName: "chevron.backward")
                    }
                    .accessibilityLabel("Back")
                    .modifier(GlassControlButton())
                }
                ToolbarItemGroup(placement: .confirmationAction) {
                    Button(role: .destructive) {
                        session.requestStartOver()
                    } label: {
                        Image(systemName: "arrow.counterclockwise")
                    }
                    .accessibilityLabel("Start over")
                    .modifier(GlassControlButton())
                    Button {
                        Task { await session.save() }
                    } label: {
                        if session.isSaving {
                            ProgressView()
                        } else {
                            Text("Save")
                        }
                    }
                    .disabled(session.resultImage == nil || session.isSaving || session.isUpdating)
                    .modifier(GlassControlButton())
                }
            }
            .modifier(InnerScreenReader(isOpen: $innerScreenOpen))
            .confirmationDialog("Leave this photo?", isPresented: $confirmBack, titleVisibility: .visible) {
                Button("Leave", role: .destructive) { session.backToPicker() }
                Button("Stay", role: .cancel) {}
            } message: {
                Text("You can make it again from the same pictures. Nothing has been saved, and your originals are unchanged.")
            }
        }
    }

}

/// System glass on iOS 26, a bordered button on earlier phones.
private struct GlassControlButton: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26, *) {
            content.buttonStyle(.glass)
        } else {
            content.buttonStyle(.bordered)
        }
    }
}
