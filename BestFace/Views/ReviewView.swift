import SwiftUI

struct ReviewView: View {
    @Bindable var session: SessionModel
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var confirmBack = false
    @State private var innerScreenOpen = false

    /// The picker rests here so the face stays visible above it.
    private let faceSheetHeight = 214.0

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
                let sheetShown = session.selectedPersonID != nil && !session.photoChromeHidden
                let sheetTop = Double(proxy.size.height) - faceSheetHeight
                let coveredBySheet = sheetShown ? max(0, frames.photo.maxY - sheetTop) : 0

                // Both panes stay in the tree while the window changes size, so a
                // fold or rotation does not reset the chosen faces. The photo runs
                // under the top buttons; those float on the picture.
                ZStack(alignment: .topLeading) {
                    PhotoStageView(
                        session: session,
                        topClearance: proxy.safeAreaInsets.top,
                        bottomClearance: coveredBySheet
                    )
                        .frame(
                            width: CGFloat(max(session.photoChromeHidden ? Double(proxy.size.width) : frames.photo.width, 1.0)),
                            height: CGFloat(max(session.photoChromeHidden ? Double(proxy.size.height) : frames.photo.height, 1.0))
                        )
                        .offset(
                            x: session.photoChromeHidden ? 0 : CGFloat(frames.photo.x),
                            y: session.photoChromeHidden ? 0 : CGFloat(frames.photo.y)
                        )
                    if !session.photoChromeHidden {
                        FacePanelView(session: session)
                            .frame(width: CGFloat(max(frames.panel.width, 1.0)), height: CGFloat(max(frames.panel.height, 1.0)))
                            .offset(x: CGFloat(frames.panel.x), y: CGFloat(frames.panel.y))
                    }
                }
                .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
                .sheet(isPresented: sheetPresented) {
                    faceSheet
                }
            }
            .ignoresSafeArea(edges: .top)
            .background(Color.black)
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbar(session.photoChromeHidden ? .hidden : .visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Back") { confirmBack = true }
                        .modifier(GlassControlButton())
                }
                ToolbarItemGroup(placement: .confirmationAction) {
                    Button("Start over", role: .destructive) {
                        session.requestStartOver()
                    }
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

    private var sheetPresented: Binding<Bool> {
        Binding(
            get: { session.selectedPersonID != nil && !session.photoChromeHidden },
            set: { isPresented in
                if !isPresented && session.sheetDismissShouldClearSelection() {
                    session.selectedPersonID = nil
                }
            }
        )
    }

    @ViewBuilder
    private var faceSheet: some View {
        if let person = session.selectedPerson {
            NavigationStack {
                ScrollView {
                    PersonCard(session: session, person: person, tight: true)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                }
                .navigationTitle("Face \(session.displayNumber(for: person.id))")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button {
                            session.stepSelection(by: -1)
                        } label: {
                            Image(systemName: "chevron.left")
                        }
                        .accessibilityLabel("Previous face")
                        .disabled(session.people.count < 2)
                    }
                    ToolbarItemGroup(placement: .confirmationAction) {
                        Button {
                            session.stepSelection(by: 1)
                        } label: {
                            Image(systemName: "chevron.right")
                        }
                        .accessibilityLabel("Next face")
                        .disabled(session.people.count < 2)
                        Button("Done") { session.selectedPersonID = nil }
                    }
                }
            }
            .presentationDetents([.height(faceSheetHeight), .medium])
            .presentationDragIndicator(.visible)
            .presentationBackgroundInteraction(.enabled(upThrough: .height(faceSheetHeight)))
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
