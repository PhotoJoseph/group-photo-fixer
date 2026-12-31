import CoreGraphics
import Foundation

struct CompositingPlan: Sendable {
    /// Preview-sized photos. Swaps are in this pixel space.
    var shotJPEGs: [Data]
    /// The files the person picked, kept so Save can render them at full size.
    var sourceDatas: [Data]
    var baseIndex: Int
    var swaps: [PreparedSwap]
}

struct RenderedPhoto: Sendable {
    var jpeg: Data
    var skippedSwaps: Int
    /// People whose chosen face was not pasted, so the picture still shows the base.
    var skippedPeople: [Int] = []
}

/// Pastes each chosen face onto the base photo in that face's own geometry.
enum FaceCompositor {
    static func render(plan: CompositingPlan, choices: [Int: Int]) -> RenderedPhoto? {
        let images = plan.shotJPEGs.compactMap { ImageCoding.image(fromJPEG: $0) }
        guard images.count == plan.shotJPEGs.count else { return nil }
        return render(images: images, baseIndex: plan.baseIndex, swaps: plan.swaps, choices: choices)
    }

    static func render(
        images: [CGImage],
        baseIndex: Int,
        swaps: [PreparedSwap],
        choices: [Int: Int]
    ) -> RenderedPhoto? {
        let started = CFAbsoluteTimeGetCurrent()
        defer { print(String(format: "BestFace swap %.3fs", CFAbsoluteTimeGetCurrent() - started)) }
        guard images.indices.contains(baseIndex) else { return nil }
        var current = images[baseIndex]
        var skipped = 0
        var skippedPeople: [Int] = []
        let chosen = BestBaseSelector.swaps(base: baseIndex, choices: choices)
        for (personID, shotIndex) in chosen.sorted(by: { $0.key < $1.key }) {
            guard images.indices.contains(shotIndex),
                  let swap = swaps.first(where: { $0.personID == personID && $0.shotIndex == shotIndex }),
                  swap.acceptable,
                  let pasted = FaceBlend.paste(base: current, source: images[shotIndex], swap: swap) else {
                skipped += 1
                skippedPeople.append(personID)
                continue
            }
            current = pasted
        }
        guard let jpeg = ImageCoding.jpegData(current, quality: 0.92) else { return nil }
        return RenderedPhoto(jpeg: jpeg, skippedSwaps: skipped, skippedPeople: skippedPeople)
    }
}
