import Foundation

/// A face after the shots have been lined up, so X and Y can be compared.
/// Coordinates are normalized to the reference image, origin at the bottom left.
struct FaceFeatures: Equatable, Sendable {
    var x: Double
    var y: Double
    var width: Double
    var height: Double
    /// Eye-center distance divided by face width. Nil when the eyes were not found.
    var eyeSpacing: Double?
    /// Appearance of this face. Empty when it was not measured. Compared as a tiebreak.
    var embedding: [Double] = []
    /// False when the whole shot could not be registered, so position is a guess.
    var registered: Bool = true
}

struct MatchedPerson: Equatable, Sendable, Identifiable {
    /// Left-to-right among the shot that contained the most faces, then extras.
    var id: Int
    /// Shot index to the face index inside that shot.
    var appearance: [Int: Int]
}

/// The same person across a burst.
///
/// Position comes first: once the photos are aligned, one person stays in
/// about the same place. If the alignment is a bit off, a looser match also
/// checks face size and eye spacing so two different people are not merged.
enum FaceMatcher {
    static let primaryDistance = 0.12
    static let fallbackDistance = 0.30

    static func match(shots: [[FaceFeatures]]) -> [MatchedPerson] {
        guard !shots.isEmpty else { return [] }

        let canonicalIndex = shots.indices.max { lhs, rhs in
            if shots[lhs].count != shots[rhs].count {
                return shots[lhs].count < shots[rhs].count
            }
            return lhs > rhs
        } ?? 0

        let canonicalOrder = shots[canonicalIndex].indices.sorted {
            shots[canonicalIndex][$0].x < shots[canonicalIndex][$1].x
        }

        var people: [Builder] = canonicalOrder.map { faceIndex in
            Builder(appearance: [canonicalIndex: faceIndex], anchor: shots[canonicalIndex][faceIndex])
        }

        for shotIndex in shots.indices where shotIndex != canonicalIndex {
            let faces = shots[shotIndex]
            var freePeople = Set(people.indices)
            var freeFaces = Set(faces.indices)

            let chosen = optimalAssignment(people: people, faces: faces, freePeople: freePeople, freeFaces: freeFaces)
            for (personIndex, faceIndex) in chosen {
                people[personIndex].appearance[shotIndex] = faceIndex
                freePeople.remove(personIndex)
                freeFaces.remove(faceIndex)
            }

            let leftovers = freeFaces.sorted { faces[$0].x < faces[$1].x }
            for faceIndex in leftovers {
                people.append(Builder(appearance: [shotIndex: faceIndex], anchor: faces[faceIndex]))
            }
        }

        return people.enumerated().map { index, person in
            MatchedPerson(id: index, appearance: person.appearance)
        }
    }

    /// One face goes to one person. Position decides. An appearance vector
    /// breaks a tie, and rejects a nearby face that is clearly someone else.
    private static func optimalAssignment(
        people: [Builder],
        faces: [FaceFeatures],
        freePeople: Set<Int>,
        freeFaces: Set<Int>
    ) -> [(Int, Int)] {
        let persons = freePeople.sorted()
        let candidates = freeFaces.sorted()
        guard !persons.isEmpty, !candidates.isEmpty else { return [] }
        var costs = Array(repeating: Array(repeating: Double?.none, count: candidates.count), count: persons.count)
        for (row, personIndex) in persons.enumerated() {
            for (column, faceIndex) in candidates.enumerated() {
                costs[row][column] = cost(people[personIndex].anchor, faces[faceIndex])
            }
        }
        return assign(costs: costs).map { (persons[$0.0], candidates[$0.1]) }
    }

    /// Lowest total cost, each person and each face used at most once.
    /// Leaving a person unmatched is expensive, so a real pairing wins whenever
    /// one exists. The skip has to stay available even when a loose leftover
    /// face is still allowed, or the last person can lose a face that is theirs.
    private static func assign(costs: [[Double?]]) -> [(Int, Int)] {
        let rows = costs.count
        let columns = costs.first?.count ?? 0
        guard rows > 0, columns > 0, columns <= 16 else { return [] }
        let masks = 1 << columns
        var cost = Array(repeating: Double.infinity, count: masks)
        var choice = Array(repeating: -2, count: rows * masks)
        cost[0] = 0
        for row in 0..<rows {
            var nextCost = Array(repeating: Double.infinity, count: masks)
            var nextChoice = Array(repeating: -2, count: rows * masks)
            for mask in 0..<masks where cost[mask].isFinite {
                for column in 0..<columns where mask & (1 << column) == 0 {
                    guard let edge = costs[row][column] else { continue }
                    let next = mask | (1 << column)
                    let total = cost[mask] + edge
                    if total < nextCost[next] {
                        nextCost[next] = total
                        nextChoice[row * masks + next] = column
                    }
                }
                // Leaving someone out is much worse than a loose but allowed match,
                // so a real pairing wins whenever one exists.
                if cost[mask] + 10 < nextCost[mask] {
                    nextCost[mask] = cost[mask] + 10
                    nextChoice[row * masks + mask] = -1
                }
            }
            // Keep the choices recorded for earlier rows.
            for index in choice.indices where choice[index] != -2 && nextChoice[index] == -2 {
                nextChoice[index] = choice[index]
            }
            cost = nextCost
            choice = nextChoice
        }
        var bestMask = 0
        var bestCost = Double.infinity
        for mask in 0..<masks where cost[mask] < bestCost {
            bestCost = cost[mask]
            bestMask = mask
        }
        guard bestCost.isFinite else { return [] }
        var pairs: [(Int, Int)] = []
        var mask = bestMask
        for row in stride(from: rows - 1, through: 0, by: -1) {
            let column = choice[row * masks + mask]
            if column >= 0 {
                pairs.append((row, column))
                mask &= ~(1 << column)
            }
        }
        return pairs
    }

    private static func cost(_ anchor: FaceFeatures, _ candidate: FaceFeatures) -> Double? {
        let position = anchor.distance(to: candidate)
        let appearance = embeddingDistance(anchor.embedding, candidate.embedding)
        if !anchor.registered || !candidate.registered {
            guard let appearance, appearance < 0.35 else { return nil }
            return appearance
        }
        if let appearance, appearance > 0.55, position > 0.04 {
            return nil
        }
        if position <= primaryDistance {
            return position + (appearance ?? 0) * 0.35
        }
        guard position <= fallbackDistance else { return nil }
        guard sizesMatch(anchor, candidate), eyeSpacingAllows(anchor, candidate) else { return nil }
        return position + (appearance ?? 0) * 0.35
    }

    /// 0 is the same appearance, 1 is unrelated. Nil when either face has no vector.
    private static func embeddingDistance(_ anchor: [Double], _ candidate: [Double]) -> Double? {
        guard !anchor.isEmpty, anchor.count == candidate.count else { return nil }
        var dot = 0.0
        var anchorLength = 0.0
        var candidateLength = 0.0
        for index in anchor.indices {
            dot += anchor[index] * candidate[index]
            anchorLength += anchor[index] * anchor[index]
            candidateLength += candidate[index] * candidate[index]
        }
        let scale = (anchorLength * candidateLength).squareRoot()
        guard scale > 0.000_01 else { return nil }
        return min(1, max(0, 1 - dot / scale))
    }

    private static func sizesMatch(_ anchor: FaceFeatures, _ candidate: FaceFeatures) -> Bool {
        let anchorWidth = max(anchor.width, 0.000_1)
        let candidateWidth = max(candidate.width, 0.000_1)
        return max(anchorWidth, candidateWidth) / min(anchorWidth, candidateWidth) <= 1.6
    }

    private static func eyeSpacingAllows(_ anchor: FaceFeatures, _ candidate: FaceFeatures) -> Bool {
        guard let anchorSpacing = anchor.eyeSpacing, let candidateSpacing = candidate.eyeSpacing else {
            return true
        }
        return abs(anchorSpacing - candidateSpacing) <= 0.2
    }
}

private struct Builder {
    var appearance: [Int: Int]
    var anchor: FaceFeatures
}

private extension FaceFeatures {
    func distance(to other: FaceFeatures) -> Double {
        let dx = x - other.x
        let dy = y - other.y
        return (dx * dx + dy * dy).squareRoot()
    }
}
