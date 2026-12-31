import Foundation

/// One Lab color. L is lightness, a is green-red, b is blue-yellow.
struct LabColor: Equatable, Sendable {
    var L: Double
    var a: Double
    var b: Double
}

/// Mean and spread of a skin sample, per Lab channel.
struct LabStats: Equatable, Sendable {
    var mean: LabColor
    var spread: LabColor
    var count: Int
}

/// Moves a donor face toward the base face using skin measured on both.
/// The ring around a face is not used: hats, hair, cups, and street lights
/// sit there and would set the wrong exposure and hue.
enum SkinColorMatch {
    /// A cheek or forehead pixel. Dark hat and hair, blown highlights, lips,
    /// and strongly colored light fall outside this range.
    static func isSkin(L: Double, a: Double, b: Double, brightestChannel: Double) -> Bool {
        guard brightestChannel < 0.97 else { return false }
        guard L >= 24, L <= 90 else { return false }
        guard a >= 4, a <= 38 else { return false }
        guard b >= 2, b <= 46 else { return false }
        let chroma = (a * a + b * b).squareRoot()
        return chroma >= 6
    }

    static func stats(_ samples: [LabColor]) -> LabStats? {
        guard !samples.isEmpty else { return nil }
        let count = Double(samples.count)
        let mean = LabColor(
            L: samples.reduce(0) { $0 + $1.L } / count,
            a: samples.reduce(0) { $0 + $1.a } / count,
            b: samples.reduce(0) { $0 + $1.b } / count
        )
        func spread(_ pick: (LabColor) -> Double, mean: Double) -> Double {
            let variance = samples.reduce(0.0) { sum, sample in
                let delta = pick(sample) - mean
                return sum + delta * delta
            } / count
            return max(1, variance.squareRoot())
        }
        return LabStats(
            mean: mean,
            spread: LabColor(
                L: spread(\.L, mean: mean.L),
                a: spread(\.a, mean: mean.a),
                b: spread(\.b, mean: mean.b)
            ),
            count: samples.count
        )
    }

    /// Mean and spread transfer, with the shift and the contrast scale clamped
    /// so a small or noisy sample cannot throw the face across the photo.
    static func transfer(_ color: LabColor, from source: LabStats, to destination: LabStats) -> LabColor {
        LabColor(
            L: transferChannel(color.L, sourceMean: source.mean.L, sourceSpread: source.spread.L, destinationMean: destination.mean.L, destinationSpread: destination.spread.L, maxShift: 12),
            a: transferChannel(color.a, sourceMean: source.mean.a, sourceSpread: source.spread.a, destinationMean: destination.mean.a, destinationSpread: destination.spread.a, maxShift: 10),
            b: transferChannel(color.b, sourceMean: source.mean.b, sourceSpread: source.spread.b, destinationMean: destination.mean.b, destinationSpread: destination.spread.b, maxShift: 10)
        )
    }

    /// How far the donor skin mean still sits from the base skin mean.
    static func deltaE(_ source: LabColor, _ destination: LabColor) -> Double {
        let dL = source.L - destination.L
        let da = source.a - destination.a
        let db = source.b - destination.b
        return (dL * dL + da * da + db * db).squareRoot()
    }

    private static func transferChannel(
        _ value: Double,
        sourceMean: Double,
        sourceSpread: Double,
        destinationMean: Double,
        destinationSpread: Double,
        maxShift: Double
    ) -> Double {
        let rawScale = sourceSpread > 1.5 ? destinationSpread / sourceSpread : 1
        let scale = min(1.18, max(0.85, rawScale))
        let shift = min(maxShift, max(-maxShift, destinationMean - sourceMean))
        return (value - sourceMean) * scale + sourceMean + shift
    }
}
