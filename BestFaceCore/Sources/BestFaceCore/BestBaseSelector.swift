import Foundation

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
        var best: (index: Int, count: Int, sum: Double)?
        for (index, row) in scores.enumerated() {
            let present = row.compactMap { $0 }
            guard !present.isEmpty else { continue }
            let candidate = (index: index, count: present.count, sum: present.reduce(0, +))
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
}
