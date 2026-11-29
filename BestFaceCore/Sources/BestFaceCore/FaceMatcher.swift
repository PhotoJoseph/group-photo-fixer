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

            assign(faces: faces, people: &people, freePeople: &freePeople, freeFaces: &freeFaces, shotIndex: shotIndex) { anchor, candidate in
                anchor.distance(to: candidate) <= primaryDistance
            }
            assign(faces: faces, people: &people, freePeople: &freePeople, freeFaces: &freeFaces, shotIndex: shotIndex) { anchor, candidate in
                guard anchor.distance(to: candidate) <= fallbackDistance else { return false }
                guard sizesMatch(anchor, candidate) else { return false }
                return eyeSpacingAllows(anchor, candidate)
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

    private static func assign(
        faces: [FaceFeatures],
        people: inout [Builder],
        freePeople: inout Set<Int>,
        freeFaces: inout Set<Int>,
        shotIndex: Int,
        allows: (FaceFeatures, FaceFeatures) -> Bool
    ) {
        var pairs: [(person: Int, face: Int, distance: Double)] = []
        for personIndex in freePeople {
            for faceIndex in freeFaces {
                let anchor = people[personIndex].anchor
                let candidate = faces[faceIndex]
                if allows(anchor, candidate) {
                    pairs.append((personIndex, faceIndex, anchor.distance(to: candidate)))
                }
            }
        }
        pairs.sort { $0.distance < $1.distance }
        for pair in pairs {
            guard freePeople.contains(pair.person), freeFaces.contains(pair.face) else { continue }
            people[pair.person].appearance[shotIndex] = pair.face
            freePeople.remove(pair.person)
            freeFaces.remove(pair.face)
        }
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
