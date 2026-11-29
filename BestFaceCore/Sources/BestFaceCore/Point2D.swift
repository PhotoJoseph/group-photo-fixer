import Foundation

/// A point in whatever coordinate space the caller documents.
struct Point2D: Equatable, Sendable {
    var x: Double
    var y: Double

    func distance(to other: Point2D) -> Double {
        let dx = x - other.x
        let dy = y - other.y
        return (dx * dx + dy * dy).squareRoot()
    }
}

/// A rectangle. Call sites say whether the origin is the top-left or the bottom-left.
struct Rect2D: Equatable, Sendable {
    var x: Double
    var y: Double
    var width: Double
    var height: Double

    static let zero = Rect2D(x: 0, y: 0, width: 0, height: 0)

    var midX: Double { x + width / 2 }
    var midY: Double { y + height / 2 }
    var maxX: Double { x + width }
    var maxY: Double { y + height }

    var center: Point2D { Point2D(x: midX, y: midY) }

    func contains(_ point: Point2D) -> Bool {
        point.x >= x && point.x <= maxX && point.y >= y && point.y <= maxY
    }

    /// True when the rectangles overlap in area. Touching edges do not count.
    func intersects(_ other: Rect2D) -> Bool {
        guard width > 0, height > 0, other.width > 0, other.height > 0 else { return false }
        return x < other.maxX && maxX > other.x && y < other.maxY && maxY > other.y
    }
}

struct Size2D: Equatable, Sendable {
    var width: Double
    var height: Double
}

/// The hinge gap on iPhone Duo, in the same top-left point space as the window.
struct DivisionBox: Equatable, Sendable {
    var x: Double
    var y: Double
    var width: Double
    var height: Double

    /// A book-like fold runs vertically. A laptop-like fold runs horizontally.
    var isVertical: Bool { height > width }

    var maxX: Double { x + width }
    var maxY: Double { y + height }

    var asRect: Rect2D { Rect2D(x: x, y: y, width: width, height: height) }
}

func clamp(_ value: Double, _ low: Double, _ high: Double) -> Double {
    min(high, max(low, value))
}
