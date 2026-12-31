import SwiftUI
import UIKit

struct FacePanelView: View {
    @Bindable var session: SessionModel
    var noteInPanel = false
    /// The face bar lives in this column, not on the photo.
    var embedPicker = false
    /// Shots and Faces share one row, so a wide bottom band stays short.
    var wideBand = false
    /// Keeps Shots clear of the status bar when the column starts at the top.
    var topInset: CGFloat = 4
    var bottomInset: CGFloat = 0
    var sideInset: CGFloat = 0

    var body: some View {
        // The same controls in every layout: shots, Use best faces, the faces,
        // and the score note behind an info button. A side column starts below
        // the status bar. A bottom band is only as tall as its rows.
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 6) {
                if embedPicker, session.selectedPersonID != nil {
                    FacePickerBar(session: session, stacked: true)
                }
                if noteInPanel && session.showsScoreInfo {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("The score is the weaker of the smile and the eyes. A shut eye keeps a face from winning. A smile that only narrows the eyes does not.")
                        if let note = session.note {
                            Text(note)
                        }
                    }
                    .font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, 2)
                }
                if wideBand {
                    HStack(alignment: .top, spacing: 16) {
                        if session.shots.count > 1 {
                            filmstrip
                        }
                        facesRow
                        Spacer(minLength: 8)
                        scoreControls
                    }
                } else {
                    scoreControls
                    if session.shots.count > 1 {
                        filmstrip
                    }
                    facesRow
                }
            }
            .padding(.leading, 10)
            .padding(.trailing, 10 + sideInset)
            .padding(.top, topInset)
            .padding(.bottom, 8 + bottomInset)
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Color(.systemBackground))
    }

    private var scoreControls: some View {
        HStack(spacing: 8) {
            Button {
                session.showsScoreInfo.toggle()
            } label: {
                Image(systemName: "info.circle")
                    .font(.body)
                    .frame(width: 44, height: 32)
            }
            .accessibilityLabel("How scores work")

            Button("Use best faces") {
                session.useBestFaces()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(session.isUpdating)
        }
    }

    private var facesRow: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Faces")
                .font(.caption.weight(.semibold))
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(Array(session.people.enumerated()), id: \.element.id) { index, person in
                        Button {
                            session.selectPerson(person.id)
                        } label: {
                            chip(person: person, number: index + 1)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 2)
                .padding(.trailing, 8)
            }
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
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
        VStack(alignment: .leading, spacing: 2) {
            Text("Shots")
                .font(.caption.weight(.semibold))
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(session.shots) { shot in
                        let isBase = shot.index == session.baseShotIndex
                        Button {
                            session.useShotAsBase(shot.index)
                        } label: {
                            VStack(spacing: 2) {
                                faceThumbnail(shot.thumbnailJPEG, side: 48, selected: isBase)
                                Text(isBase ? "Base" : "Shot \(shot.index + 1)")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .buttonStyle(.plain)
                        .disabled(session.isUpdating)
                        .accessibilityLabel(isBase ? "Base photo, selected" : "Shot \(shot.index + 1), use as the base")
                        .accessibilityAddTraits(isBase ? .isSelected : [])
                    }
                }
                .padding(.trailing, 8)
            }
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct PersonCard: View {
    @Bindable var session: SessionModel
    var person: ReviewPerson
    /// The picker sheet packs tighter. The face icons stay the same size.
    var tight = false

    var body: some View {
        let number = session.displayNumber(for: person.id)
        let chosen = person.versions.first { $0.shotIndex == session.choices[person.id] }
        VStack(alignment: .leading, spacing: tight ? 6 : 12) {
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
        .padding(tight ? 8 : 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func versionButton(_ version: FaceVersion, personID: Int) -> some View {
        let shown = session.choices[personID] ?? session.baseShotIndex
        let selected = shown == version.shotIndex
        let isBest = session.automaticChoices[personID] == version.shotIndex
        let title: String = {
            if !version.canUse { return "Poor match" }
            if version.shotIndex == session.baseShotIndex { return "Base" }
            if isBest { return "Best" }
            return "Shot \(version.shotIndex + 1)"
        }()
        return Button {
            session.choose(personID: personID, shotIndex: version.shotIndex)
        } label: {
            VStack(spacing: 4) {
                faceThumbnail(version.thumbnailJPEG, selected: selected)
                Text(scorePercent(version.score.total))
                    .font(.caption.monospacedDigit().weight(.semibold))
                Text(title)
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
