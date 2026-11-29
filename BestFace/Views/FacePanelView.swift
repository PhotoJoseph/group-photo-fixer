import SwiftUI
import UIKit

struct FacePanelView: View {
    @Bindable var session: SessionModel
    var showsFullDetail: Bool

    var body: some View {
        Group {
            if showsFullDetail {
                detail
            } else {
                compactStrip
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Color(.systemBackground))
    }

    private var detail: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("The score is the weaker of the smile and the eyes. A shut eye keeps a face from winning.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                if let note = session.note {
                    Text(note)
                        .font(.subheadline)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if session.shots.count > 1 {
                    filmstrip
                }

                Button("Use best faces") {
                    session.useBestFaces()
                }
                .buttonStyle(.bordered)
                .disabled(session.isUpdating)

                ForEach(session.people) { person in
                    PersonCard(session: session, person: person)
                        .overlay {
                            if session.selectedPersonID == person.id {
                                RoundedRectangle(cornerRadius: 16, style: .continuous)
                                    .strokeBorder(Color.accentColor, lineWidth: 2)
                            }
                        }
                }
            }
            .padding(16)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    private var compactStrip: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Faces")
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 16)
                .padding(.top, 8)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(Array(session.people.enumerated()), id: \.element.id) { index, person in
                        Button {
                            session.selectedPersonID = person.id
                        } label: {
                            chip(person: person, number: index + 1)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
            }
        }
    }

    private func chip(person: ReviewPerson, number: Int) -> some View {
        let chosen = person.versions.first { $0.shotIndex == session.choices[person.id] }
        let selected = session.selectedPersonID == person.id
        return VStack(spacing: 4) {
            faceThumbnail(chosen?.thumbnailJPEG ?? Data(), side: 56, selected: selected)
            Text("Face \(number)")
                .font(.caption)
            Text(scorePercent(chosen?.score.total ?? 0))
                .font(.caption.monospacedDigit().weight(.semibold))
        }
        .frame(minWidth: 72, minHeight: 44)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Face \(number), score \(scorePercent(chosen?.score.total ?? 0))")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var filmstrip: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Shots")
                .font(.headline)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(session.shots) { shot in
                        VStack(spacing: 4) {
                            faceThumbnail(shot.thumbnailJPEG, selected: shot.index == session.baseShotIndex)
                                .frame(width: 72, height: 72)
                            Text(shot.index == session.baseShotIndex ? "Base" : "Shot \(shot.index + 1)")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityLabel(shot.index == session.baseShotIndex ? "Base photo" : "Shot \(shot.index + 1)")
                    }
                }
            }
        }
    }
}

struct PersonCard: View {
    @Bindable var session: SessionModel
    var person: ReviewPerson

    var body: some View {
        let number = session.displayNumber(for: person.id)
        let chosen = person.versions.first { $0.shotIndex == session.choices[person.id] }
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("Face \(number)")
                    .font(.headline)
                Spacer(minLength: 8)
                Text(scorePercent(chosen?.score.total ?? 0))
                    .font(.title3.monospacedDigit().weight(.semibold))
                    .accessibilityLabel("Score \(scorePercent(chosen?.score.total ?? 0))")
            }

            HStack(spacing: 16) {
                Label("Smile \(scorePercent(chosen?.score.smile ?? 0))", systemImage: "face.smiling")
                Label("Eyes \(scorePercent(chosen?.score.eyesOpen ?? 0))", systemImage: "eye")
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(person.versions) { version in
                        versionButton(version, personID: person.id)
                    }
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func versionButton(_ version: FaceVersion, personID: Int) -> some View {
        let selected = session.choices[personID] == version.shotIndex
        let isBest = session.automaticChoices[personID] == version.shotIndex
        return Button {
            session.choose(personID: personID, shotIndex: version.shotIndex)
        } label: {
            VStack(spacing: 4) {
                faceThumbnail(version.thumbnailJPEG, selected: selected)
                Text(scorePercent(version.score.total))
                    .font(.caption.monospacedDigit().weight(.semibold))
                Text(version.canUse ? (isBest ? "Best" : "Shot \(version.shotIndex + 1)") : "Poor match")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .frame(minWidth: 76)
            .opacity(version.canUse ? 1 : 0.4)
        }
        .buttonStyle(.plain)
        .disabled(!version.canUse || session.isUpdating)
        .accessibilityLabel(versionLabel(version, isBest: isBest, selected: selected))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func versionLabel(_ version: FaceVersion, isBest: Bool, selected: Bool) -> String {
        var parts = [
            "Shot \(version.shotIndex + 1)",
            "score \(scorePercent(version.score.total))",
            "smile \(scorePercent(version.score.smile))",
            "eyes \(scorePercent(version.score.eyesOpen))"
        ]
        if isBest { parts.append("automatic best") }
        if selected { parts.append("selected") }
        if !version.canUse { parts.append("poor match, left unchanged") }
        return parts.joined(separator: ", ")
    }
}

func faceThumbnail(_ data: Data, side: CGFloat = 72, selected: Bool) -> some View {
    Group {
        if let image = UIImage(data: data) {
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
        } else {
            Color.secondary.opacity(0.2)
                .overlay {
                    Image(systemName: "person.fill")
                        .foregroundStyle(.secondary)
                }
        }
    }
    .frame(width: side, height: side)
    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    .overlay {
        RoundedRectangle(cornerRadius: 10, style: .continuous)
            .strokeBorder(selected ? Color.accentColor : Color.clear, lineWidth: 3)
    }
}
