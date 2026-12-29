import SwiftUI

@main
struct BestFaceApp: App {
    var body: some Scene {
        WindowGroup {
            RootView()
        }
    }
}

struct RootView: View {
    @State private var session = SessionModel()

    var body: some View {
        ZStack {
            switch session.step {
            case .pick:
                PickPhotosView(session: session)
            case .review:
                ReviewView(session: session)
            }
            if session.isWorking {
                ProcessingView(message: session.status)
                    .transition(.opacity)
            }
            EdgeGlowOverlay(active: session.isProcessingNewBatch)
        }
        .animation(.easeInOut(duration: 0.2), value: session.isWorking)
        .animation(.easeInOut(duration: 0.25), value: session.step)
        .onAppear {
            #if DEBUG
            session.openSamplesFromDocuments()
            #endif
        }
        .alert(
            session.notice?.title ?? "",
            isPresented: Binding(
                get: { session.notice != nil },
                set: { if !$0 { session.notice = nil } }
            ),
            presenting: session.notice
        ) { notice in
            switch notice {
            case .needPhotoAccess:
                Button("Open Settings") { session.openSettings() }
                Button("Not Now", role: .cancel) {}
            case .message:
                Button("OK", role: .cancel) {}
            case .saved:
                Button("OK", role: .cancel) {}
            }
        } message: { notice in
            Text(notice.message)
        }
        .confirmationDialog(
            "Start over?",
            isPresented: Binding(
                get: { session.confirmStartOver },
                set: { session.confirmStartOver = $0 }
            ),
            titleVisibility: .visible
        ) {
            Button("Start over", role: .destructive) { session.startOver() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The picture you made hasn't been saved. Starting over clears it and the photos you picked. Your original photos are not changed.")
        }
    }
}

struct ProcessingView: View {
    var message: String

    var body: some View {
        ZStack {
            Color.black.opacity(0.35)
                .ignoresSafeArea()
            VStack(spacing: 16) {
                ProgressView()
                    .controlSize(.large)
                Text(message.isEmpty ? "Working…" : message)
                    .font(.headline)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(28)
            .frame(maxWidth: 320)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .padding(24)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(message.isEmpty ? "Working" : message)
    }
}
