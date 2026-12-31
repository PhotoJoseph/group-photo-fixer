import SwiftUI
import UIKit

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
                // This reader ignores the safe area so the photo can run edge to edge.
                // Its own insets are then zero, which parked Back under the clock and
                // Save under the battery. The window still knows the real insets.
                let safe = windowSafeAreaInsets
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
                // The open inner screen keeps Save clear of the status cluster.
                // The folded cover is narrower than that rule, and the wider
                // Save, Saving, and Saved labels otherwise run under the camera.
                let coverCameraClearance = proxy.size.height > proxy.size.width
                    && proxy.size.width < 520
                    && proxy.size.width / max(proxy.size.height, 1) > 0.62
                let trailingClearance = (frames.photo.width > 520 || coverCameraClearance)
                    ? max(safe.trailing, 88)
                    : safe.trailing
                // Both panes stay in the tree while the window changes size, so a
                // fold or rotation does not reset the chosen faces. The photo runs
                // under the top buttons; those float on the picture. The face picker
                // stays inside the photo, so it cannot cover this panel or Before/After.
                ZStack(alignment: .topLeading) {
                    PhotoStageView(
                        session: session,
                        topClearance: safe.top + 52,
                        noteOnPhoto: noteOnPhoto,
                        floatPicker: !frames.sideBySide,
                        topTrailingClearance: trailingClearance
                    )
                        .frame(
                            width: CGFloat(max(photoWidth, 1.0)),
                            height: CGFloat(max(photoHeight, 1.0))
                        )
                        .overlay(alignment: .topLeading) {
                            if !session.photoChromeHidden {
                                backButton
                                    .padding(.leading, 33 + safe.leading)
                                    .padding(.top, safe.top + 8)
                            }
                        }
                        .overlay(alignment: .topTrailing) {
                            if !session.photoChromeHidden {
                                trailingButtons
                                    .padding(.trailing, 12 + trailingClearance)
                                    .padding(.top, safe.top + 8)
                            }
                        }
                        .offset(
                            x: session.photoChromeHidden ? 0 : CGFloat(frames.photo.x),
                            y: session.photoChromeHidden ? 0 : CGFloat(frames.photo.y)
                        )
                    if !session.photoChromeHidden {
                        FacePanelView(
                            session: session,
                            noteInPanel: !noteOnPhoto,
                            embedPicker: frames.sideBySide,
                            wideBand: !frames.sideBySide && frames.panel.width >= 800,
                            topInset: frames.sideBySide ? safe.top + 8 : 4,
                            bottomInset: safe.bottom,
                            sideInset: max(safe.leading, safe.trailing)
                        )
                            .frame(width: CGFloat(max(frames.panel.width, 1.0)), height: CGFloat(max(frames.panel.height, 1.0)))
                            .offset(x: CGFloat(frames.panel.x), y: CGFloat(frames.panel.y))
                    }
                }
                .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
            }
            .ignoresSafeArea()
            .background(Color.black)
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbar(.hidden, for: .navigationBar)
            .modifier(InnerScreenReader(isOpen: $innerScreenOpen))
            .alert("Leave this photo?", isPresented: $confirmBack) {
                Button("Leave", role: .destructive) { session.backToPicker() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("You can make it again from the same pictures. Nothing has been saved, and your originals are unchanged.")
            }
        }
    }

}

/// Safe-area insets of the key window. The review layout ignores the safe area,
/// so a GeometryReader inside it reports zeros on notch and Dynamic Island phones.
private var windowSafeAreaInsets: EdgeInsets {
    let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
    let window = scenes.flatMap(\.windows).first(where: \.isKeyWindow) ?? scenes.first?.windows.first
    guard let inset = window?.safeAreaInsets else { return EdgeInsets() }
    return EdgeInsets(top: inset.top, leading: inset.left, bottom: inset.bottom, trailing: inset.right)
}

extension ReviewView {
    private var backButton: some View {
        Button {
            confirmBack = true
        } label: {
            Image(systemName: "chevron.backward")
        }
        .accessibilityLabel("Back")
        .nativeGlassButton()
    }

    /// One small glass button on the photo. It is not a segmented pill and it
    /// does not take a row of its own.
    private var beforeAfterButton: some View {
        Button(session.showingOriginal ? "Before" : "After") {
            session.showingOriginal.toggle()
        }
        .accessibilityLabel(session.showingOriginal ? "Showing the original" : "Showing the edited photo")
        .accessibilityHint("Switches the photo. Hold the photo to peek at the original.")
        .nativeGlassButton()
    }

    @ViewBuilder
    private var trailingButtons: some View {
        let row = HStack(spacing: 8) {
            beforeAfterButton
            StartOverSpinButton {
                session.requestStartOver()
            }

            SaveControlButton(phase: session.saveControl.phase) {
                Task { await session.save() }
            }
            .disabled(session.resultImage == nil || session.isSaving || session.isUpdating)
        }
        if #available(iOS 26, *) {
            GlassEffectContainer(spacing: 8) { row }
        } else {
            row
        }
    }
}

extension View {
    /// Native Liquid Glass on iOS 26. Earlier systems get a bordered button.
    @ViewBuilder
    func nativeGlassButton() -> some View {
        if #available(iOS 26, *) {
            buttonStyle(.glass)
        } else {
            buttonStyle(.bordered)
        }
    }

    /// Native Liquid Glass capsule on iOS 26. Earlier systems get a material.
    @ViewBuilder
    func nativeGlassCapsule() -> some View {
        if #available(iOS 26, *) {
            glassEffect(.regular, in: .capsule)
        } else {
            background(.ultraThinMaterial, in: Capsule())
        }
    }
}
