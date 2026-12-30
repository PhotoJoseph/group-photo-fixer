import Foundation

/// How hard a face is to paste onto a different photo.
enum FaceDifficulty {
    /// 0 is easy. 1 should stay in the shot it was taken in.
    static func stickiness(
        eyeSpacing: Double?,
        eyesFound: Bool,
        handCovered: Bool,
        alignmentResidual: Double?,
        faceWidth: Double
    ) -> Double {
        var value = 0.0
        if handCovered {
            value = 1
        }
        if let spacing = eyeSpacing {
            if spacing < 0.18 {
                value = max(value, 1)
            } else if spacing < 0.24 {
                value = max(value, 0.55)
            }
        } else if !eyesFound {
            value = max(value, 0.7)
        }
        if let residual = alignmentResidual, residual.isFinite, faceWidth > 1 {
            let ratio = residual / faceWidth
            if ratio > 0.12 {
                value = max(value, 0.9)
            } else if ratio > 0.08 {
                value = max(value, 0.55)
            }
        }
        return min(1, value)
    }
}

/// One face in one shot, for choosing the photo the blend is painted onto.
struct BaseFace: Equatable, Sendable {
    var score: Double?
    /// 0 is easy to paste onto another photo. 1 should stay in this shot:
    /// a hand or object covers the face, the person is turned away, or the
    /// landmarks will not line up.
    var stickiness: Double

    init(score: Double?, stickiness: Double = 0) {
        self.score = score
        self.stickiness = min(1, max(0, stickiness))
    }
}

/// Picks the starting photo and the best shot of each person.
///
/// `scores[shot][person]` is that face's total, or nil when the person is
/// missing from the shot. Rows may differ in length; a missing column is nil.
enum BestBaseSelector {
    /// The photo the blend is painted onto.
    ///
    /// A complete group picture wins over a tighter crop with higher scores,
    /// because the other faces are pasted onto this frame. When two shots
    /// contain the same number of people, the higher total wins. A remaining
    /// tie keeps the earlier shot.
    static func selectBase(scores: [[Double?]]) -> Int? {
        selectBase(faces: scores.map { row in row.map { BaseFace(score: $0) } })
    }

    /// Same choice as `selectBase(scores:)`, plus a preference for keeping a
    /// hard-to-swap face in the shot where it already is. That preference loses
    /// when the other faces in that shot are much worse.
    static func selectBase(faces: [[BaseFace]]) -> Int? {
        let personCount = faces.map(\.count).max() ?? 0
        var bonus = Array(repeating: 0.0, count: faces.count)
        for person in 0..<personCount {
            var appearances: [(shot: Int, score: Double, stick: Double)] = []
            for (shot, row) in faces.enumerated() where person < row.count {
                if let score = row[person].score {
                    appearances.append((shot, score, row[person].stickiness))
                }
            }
            guard let hardest = appearances.map(\.stick).max(), hardest >= 0.45 else { continue }
            guard let preferred = appearances.min(by: { lhs, rhs in
                if abs(lhs.stick - rhs.stick) > 0.05 { return lhs.stick < rhs.stick }
                if abs(lhs.score - rhs.score) > 0.000_001 { return lhs.score > rhs.score }
                return lhs.shot < rhs.shot
            }) else { continue }
            // About one face's worth of score. Several much worse neighbors outweigh it.
            bonus[preferred.shot] += 0.85 * hardest
        }

        var best: (index: Int, count: Int, sum: Double)?
        for (index, row) in faces.enumerated() {
            let present = row.compactMap(\.score)
            guard !present.isEmpty else { continue }
            let candidate = (index: index, count: present.count, sum: present.reduce(0, +) + (index < bonus.count ? bonus[index] : 0))
            guard let current = best else {
                best = candidate
                continue
            }
            if candidate.count > current.count
                || (candidate.count == current.count && candidate.sum > current.sum + 0.000_001)
                || (candidate.count == current.count
                    && abs(candidate.sum - current.sum) <= 0.000_001
                    && candidate.index < current.index) {
                best = candidate
            }
        }
        return best?.index
    }

    /// For each person, the shot with the highest score. Ties keep the earlier shot.
    static func bestShotPerPerson(scores: [[Double?]]) -> [Int: Int] {
        let personCount = scores.map(\.count).max() ?? 0
        var choices: [Int: Int] = [:]
        for person in 0..<personCount {
            var bestShot: Int?
            var bestScore = -Double.infinity
            for (shot, row) in scores.enumerated() {
                guard person < row.count, let score = row[person] else { continue }
                let wins = bestShot == nil
                    || score > bestScore + 0.000_001
                    || (abs(score - bestScore) <= 0.000_001 && shot < bestShot!)
                if wins {
                    bestShot = shot
                    bestScore = score
                }
            }
            if let bestShot {
                choices[person] = bestShot
            }
        }
        return choices
    }

    /// Faces that should be copied from a shot other than the base.
    static func swaps(base: Int, choices: [Int: Int]) -> [Int: Int] {
        choices.filter { $0.value != base }
    }

    /// The shot whose face is actually on the picture.
    /// A missing choice is the base. A choice whose paste did not land stays on the base,
    /// so the chooser cannot highlight a shot the photo is not showing.
    static func shownShot(choice: Int?, base: Int, pasted: Bool) -> Int {
        guard let choice, choice != base, pasted else { return base }
        return choice
    }

    /// After a render, drop any choice whose face was left as the base.
    static func choicesMatchingPicture(
        choices: [Int: Int],
        base: Int,
        skippedPeople: Set<Int>
    ) -> [Int: Int] {
        var matched = choices
        for person in skippedPeople {
            matched[person] = base
        }
        return matched
    }
}
