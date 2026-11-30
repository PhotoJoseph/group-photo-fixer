import SwiftUI

struct ReviewView: View {
    @Bindable var session: SessionModel
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var confirmBack = false
    @State private var innerScreenOpen = false

    var body: some View {
        NavigationStack {
            GeometryReader { proxy in
                let frames = LayoutGuide.frames(
                    width: Double(proxy.size.width),
                    height: Double(proxy.size.height),
                    horizontalRegular: horizontalSizeClass == .regular,
                    division: DuoRegions.division(in: proxy),
                    innerScreenOpen: innerScreenOpen
                )
                let showsFullDetail = frames.panel.height >= 220.0

                // Both panes stay in the tree while the window changes size, so a
                // fold or rotation does not reset the chosen faces.
                ZStack(alignment: .topLeading) {
                    PhotoStageView(session: session)
                        .frame(width: CGFloat(max(frames.photo.width, 1.0)), height: CGFloat(max(frames.photo.height, 1.0)))
                        .offset(x: CGFloat(frames.photo.x), y: CGFloat(frames.photo.y))
                    FacePanelView(session: session, showsFullDetail: showsFullDetail)
                        .frame(width: CGFloat(max(frames.panel.width, 1.0)), height: CGFloat(max(frames.panel.height, 1.0)))
                        .offset(x: CGFloat(frames.panel.x), y: CGFloat(frames.panel.y))
                }
                .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
                .sheet(isPresented: sheetPresented(showsFullDetail: showsFullDetail)) {
                    faceSheet
                }
            }
            .background(Color(.systemBackground))
            .navigationTitle("Best Face")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(Color(.systemBackground), for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Back") { confirmBack = true }
                }
                ToolbarItem(placement: .confirmationAction) {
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
                }
                ToolbarItem(placement: .bottomBar) {
                    Button("Start over", role: .destructive) {
                        session.requestStartOver()
                    }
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

    private func sheetPresented(showsFullDetail: Bool) -> Binding<Bool> {
        Binding(
            get: { session.selectedPersonID != nil && !showsFullDetail },
            set: { isPresented in
                if !isPresented && !showsFullDetail {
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
                    PersonCard(session: session, person: person)
                        .padding(16)
                }
                .navigationTitle("Face \(session.displayNumber(for: person.id))")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { session.selectedPersonID = nil }
                    }
                }
            }
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
    }
}
