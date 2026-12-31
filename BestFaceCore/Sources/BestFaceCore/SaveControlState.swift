import Foundation

/// The Save button's three visible states. The photo write itself is separate:
/// a fast save still shows Saving long enough for the motion to read, then Saved.
enum SaveControlPhase: String, Equatable, Sendable {
    case ready
    case saving
    case saved

    var label: String {
        switch self {
        case .ready: return "Save"
        case .saving: return "Saving"
        case .saved: return "Saved"
        }
    }
}

/// State machine for the Save control. Failures return to Save. Editing the
/// picture after a successful save also returns to Save.
struct SaveControlState: Equatable, Sendable {
    private(set) var phase: SaveControlPhase = .ready

    var label: String { phase.label }

    var isSaving: Bool { phase == .saving }

    /// Starts a save. A second tap while Saving is ignored.
    @discardableResult
    mutating func beginSave() -> Bool {
        guard phase != .saving else { return false }
        phase = .saving
        return true
    }

    mutating func finishSuccess() {
        guard phase == .saving else { return }
        phase = .saved
    }

    mutating func finishFailure() {
        phase = .ready
    }

    /// The blended picture changed, so a previous Saved confirmation is stale.
    mutating func photoEdited() {
        if phase == .saved {
            phase = .ready
        }
    }

    mutating func reset() {
        phase = .ready
    }

    /// How long Saving should stay on screen after a nearly instant write.
    /// The write is never delayed; only the label waits out the remainder.
    static let minimumSavingDuration: TimeInterval = 0.42

    static func remainingSavingHold(elapsed: TimeInterval) -> TimeInterval {
        max(0, minimumSavingDuration - max(0, elapsed))
    }
}

/// Timing for the first-open face outline stagger. Seven faces still finish
/// well under half a second.
enum FaceRevealTiming {
    static let perFaceDelay: TimeInterval = 0.045
    static let fadeDuration: TimeInterval = 0.12

    static func delay(for index: Int) -> TimeInterval {
        Double(max(0, index)) * perFaceDelay
    }

    static func totalDuration(faceCount: Int) -> TimeInterval {
        guard faceCount > 0 else { return 0 }
        return delay(for: faceCount - 1) + fadeDuration
    }
}
