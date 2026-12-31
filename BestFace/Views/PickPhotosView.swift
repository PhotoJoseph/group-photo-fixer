import PhotosUI
import SwiftUI
import UIKit

struct PickPhotosView: View {
    @Bindable var session: SessionModel
    @State private var showExplanation = false
    @State private var confirmClear = false

    private let columns = [GridItem(.adaptive(minimum: 112, maximum: 180), spacing: 12)]

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 16) {
                Text("One picture where everyone looks their best.")
                    .font(.title2.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)

                Button("Learn more") { showExplanation = true }
                    .font(.subheadline)
                    .buttonStyle(.plain)
                    .foregroundStyle(Color.accentColor)
                    .underline()

                PhotosPicker(
                    selection: $session.pickerSelection,
                    maxSelectionCount: 10,
                    matching: .images
                ) {
                    Label("Choose Photos", systemImage: "photo.stack")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .onChange(of: session.pickerSelection) { _, _ in
                    session.pickerSelectionChanged()
                }

                ScrollView {
                    if !session.drafts.isEmpty {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("\(session.drafts.count) of 10 selected")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.secondary)

                            if session.drafts.count < 2 {
                                Text("Add at least one more photo of the same moment.")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }

                            LazyVGrid(columns: columns, spacing: 12) {
                                ForEach(Array(session.drafts.enumerated()), id: \.element.id) { index, draft in
                                    thumbnail(draft, number: index + 1)
                                }
                            }
                        }
                    } else {
                        VStack(spacing: 12) {
                            Image(systemName: "person.2")
                                .font(.system(size: 44, weight: .light))
                                .foregroundStyle(.secondary)
                                .accessibilityHidden(true)
                            Text("No photos yet")
                                .font(.headline)
                            Text("Pick a short burst of the same people.")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 28)
                    }
                }

                Button {
                    session.makePhoto()
                } label: {
                    Label("Make the Photo", systemImage: "face.smiling")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(session.drafts.count < 2 || session.isWorking)

                Button("Clear selected photos", role: .destructive) {
                    confirmClear = true
                }
                .frame(maxWidth: .infinity)
                .disabled(session.drafts.isEmpty)
                .confirmationDialog(
                    "Clear the selected photos?",
                    isPresented: $confirmClear,
                    titleVisibility: .visible
                ) {
                    Button("Clear selected photos", role: .destructive) {
                        session.startOver()
                    }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("This removes the photos you picked. You can choose them again. Your originals stay in Photos.")
                }

                Text(versionLabel)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity)
                    .accessibilityLabel("App version \(versionLabel)")
            }
            .padding(24)
            .frame(maxWidth: 1100, maxHeight: .infinity, alignment: .top)
            .frame(maxWidth: .infinity)
            .navigationTitle("Best Face")
            .sheet(isPresented: $showExplanation) {
                NavigationStack {
                    ScrollView {
                        Text("Choose 2 to 10 photos of the same group. A burst works well. Best Face keeps the strongest picture, then swaps in any face that has a better smile and open eyes in another shot. This stays on your device. Your original photos are not changed.")
                            .font(.body)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: 680, alignment: .leading)
                            .padding(24)
                    }
                    .navigationTitle("How Best Face works")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { showExplanation = false }
                        }
                    }
                }
                .presentationDetents([.medium, .large])
            }
        }
    }

    /// "v1.0 (build 4) · abc1234", from the app's version and the git commit it was built from.
    private var versionLabel: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? ""
        let build = info?["CFBundleVersion"] as? String ?? ""
        var text = "v\(short) (build \(build))"
        if !BuildStamp.commit.isEmpty {
            text += " · \(BuildStamp.commit)"
        }
        return text
    }

    private func thumbnail(_ draft: PhotoDraft, number: Int) -> some View {
        ZStack(alignment: .topTrailing) {
            Group {
                if let image = UIImage(data: draft.thumbnailJPEG) {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                } else {
                    Color.secondary.opacity(0.2)
                }
            }
            .frame(minWidth: 0, maxWidth: .infinity, minHeight: 140, maxHeight: 180)
            .clipped()

            Button {
                session.removeDraft(draft.id)
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.title3)
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, .black.opacity(0.55))
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel("Remove photo \(number)")
        }
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Photo \(number)")
    }
}
