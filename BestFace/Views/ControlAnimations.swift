import SwiftUI
import UIKit

/// Save, Saving, and Saved. Shared letters stay put; the ending and the
/// ring or check crossfade. The control stays one line and keeps a fixed width.
struct SaveControlButton: View {
    var phase: SaveControlPhase
    var action: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                morphingLabel
                accessory
            }
            .frame(minWidth: 92, alignment: .center)
            .lineLimit(1)
        }
        .accessibilityLabel(phase.label)
        .nativeGlassButton()
        .animation(reduceMotion ? .easeInOut(duration: 0.15) : .spring(response: 0.32, dampingFraction: 0.86), value: phase)
    }

    private var morphingLabel: some View {
        HStack(spacing: 0) {
            Text("Sav")
            ZStack(alignment: .leading) {
                Text("e").opacity(phase == .ready ? 1 : 0)
                Text("ing").opacity(phase == .saving ? 1 : 0)
                Text("ed").opacity(phase == .saved ? 1 : 0)
            }
        }
        .font(.body.weight(.semibold))
        .fixedSize()
    }

    @ViewBuilder
    private var accessory: some View {
        ZStack {
            SavingRing(spinning: phase == .saving && !reduceMotion)
                .opacity(phase == .saving ? 1 : 0)
            SavedCheck(drawn: phase == .saved, reduceMotion: reduceMotion)
                .opacity(phase == .saved ? 1 : 0)
        }
        .frame(width: phase == .ready ? 0 : 14, height: 14)
        .opacity(phase == .ready ? 0 : 1)
    }
}

private struct SavingRing: View {
    var spinning: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: spinning ? 1.0 / 30.0 : 10, paused: !spinning)) { timeline in
            let turn = spinning ? timeline.date.timeIntervalSinceReferenceDate.remainder(dividingBy: 0.8) / 0.8 : 0
            Circle()
                .trim(from: 0.12, to: 0.92)
                .stroke(style: StrokeStyle(lineWidth: 1.8, lineCap: .round))
                .rotationEffect(.degrees(turn * 360))
        }
    }
}

private struct SavedCheck: View {
    var drawn: Bool
    var reduceMotion: Bool

    var body: some View {
        ZStack {
            Circle()
                .fill(Color.primary.opacity(drawn ? 0.16 : 0))
            Circle()
                .trim(from: 0, to: drawn ? 1 : 0)
                .stroke(style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
                .rotationEffect(.degrees(-90))
            CheckMarkShape()
                .trim(from: 0, to: drawn ? 1 : 0)
                .stroke(style: StrokeStyle(lineWidth: 1.7, lineCap: .round, lineJoin: .round))
                .padding(3.2)
        }
        .animation(reduceMotion ? .easeInOut(duration: 0.12) : .easeOut(duration: 0.28), value: drawn)
    }
}

private struct CheckMarkShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX + rect.width * 0.08, y: rect.midY + rect.height * 0.04))
        path.addLine(to: CGPoint(x: rect.minX + rect.width * 0.38, y: rect.maxY - rect.height * 0.12))
        path.addLine(to: CGPoint(x: rect.maxX - rect.width * 0.06, y: rect.minY + rect.height * 0.16))
        return path
    }
}

/// Soft edge glow that follows the display corners while a new batch is processed.
struct EdgeGlowOverlay: View {
    var active: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: reduceMotion ? 10 : 1.0 / 30.0, paused: !active || reduceMotion)) { timeline in
            let turn = reduceMotion ? 0 : timeline.date.timeIntervalSinceReferenceDate.remainder(dividingBy: 3.6) / 3.6
            glow(angle: turn * 360)
        }
        .opacity(active ? 1 : 0)
        .animation(reduceMotion ? .easeInOut(duration: 0.18) : .easeInOut(duration: 0.28), value: active)
        .allowsHitTesting(false)
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }

    private func glow(angle: Double) -> some View {
        let colors: [Color] = [
            Color(red: 0.45, green: 0.78, blue: 1.0),
            Color(red: 0.72, green: 0.52, blue: 1.0),
            Color(red: 1.0, green: 0.55, blue: 0.78),
            Color(red: 1.0, green: 0.78, blue: 0.42),
            Color(red: 0.45, green: 0.78, blue: 1.0)
        ]
        return ContainerRelativeShape()
            .strokeBorder(
                AngularGradient(colors: colors, center: .center, angle: .degrees(angle)),
                lineWidth: 18
            )
            .blur(radius: 16)
            .overlay {
                ContainerRelativeShape()
                    .strokeBorder(
                        AngularGradient(colors: colors, center: .center, angle: .degrees(angle + 40)),
                        lineWidth: 6
                    )
                    .blur(radius: 4)
                    .opacity(0.9)
            }
            .padding(2)
    }
}

/// "Face N" with the digits rolling in the direction of the previous/next arrows.
struct FaceOdometerLabel: View {
    var number: Int
    var direction: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var displayed: Int
    @State private var rolling = false

    init(number: Int, direction: Int) {
        self.number = number
        self.direction = direction
        _displayed = State(initialValue: number)
    }

    var body: some View {
        HStack(spacing: 4) {
            Text("Face")
            odometerDigits
        }
        .font(.headline)
        .lineLimit(1)
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Face \(number)")
        .onChange(of: number) { _, next in
            guard next != displayed else { return }
            if reduceMotion {
                displayed = next
                return
            }
            rolling = true
            withAnimation(.spring(response: 0.34, dampingFraction: 0.82)) {
                displayed = next
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.36) {
                rolling = false
            }
        }
    }

    private var odometerDigits: some View {
        let text = "\(displayed)"
        return HStack(spacing: 0) {
            ForEach(Array(text.enumerated()), id: \.offset) { _, character in
                OdometerDigit(
                    digit: Int(String(character)) ?? 0,
                    direction: direction,
                    reduceMotion: reduceMotion
                )
            }
        }
        .blur(radius: rolling && !reduceMotion ? 0.7 : 0)
        .animation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.82), value: displayed)
    }
}

private struct OdometerDigit: View {
    var digit: Int
    var direction: Int
    var reduceMotion: Bool

    var body: some View {
        let height: CGFloat = 22
        Text("\(digit)")
            .font(.headline.monospacedDigit())
            .frame(height: height)
            .id(digit)
            .transition(reduceMotion ? .opacity : .asymmetric(
                insertion: .move(edge: direction >= 0 ? .bottom : .top).combined(with: .opacity),
                removal: .move(edge: direction >= 0 ? .top : .bottom).combined(with: .opacity)
            ))
            .frame(height: height)
            .clipped()
    }
}

/// One quick spin of the Start over icon. The action is not delayed.
struct StartOverSpinButton: View {
    var action: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var turns = 0.0
    @State private var blurring = false

    var body: some View {
        Button {
            action()
            guard !reduceMotion else { return }
            blurring = true
            withAnimation(.easeOut(duration: 0.38)) {
                turns += 360
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.38) {
                blurring = false
            }
        } label: {
            Image(systemName: "arrow.counterclockwise")
                .rotationEffect(.degrees(turns))
                .blur(radius: blurring ? 1.1 : 0)
        }
        .accessibilityLabel("Start over")
        .nativeGlassButton()
    }
}
