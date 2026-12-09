import CoreFoundation
import Foundation

/// One point of a shape drawn with the pen tool, like a point of a ProPresenter path.
/// Positions are fractions of the object's box, so moving, resizing and rotating the object carry the drawing along.
/// A point with handles is a curve point; without them it is a corner.
struct PathPoint: Codable, Equatable {
    var x: Double
    var y: Double
    /// The handle that shapes the curve arriving at this point.
    var inX: Double?
    var inY: Double?
    /// The handle that shapes the curve leaving this point.
    var outX: Double?
    var outY: Double?

    var isCurve: Bool { inX != nil || outX != nil }

    enum CodingKeys: String, CodingKey {
        case x, y
        case inX = "in_x", inY = "in_y", outX = "out_x", outY = "out_y"
    }

    static let maximumCount = 200

    static let field = CommandField("path_points", "array", "Points of a path object drawn with the pen tool, in order, as fractions of the object's box: 0,0 is its top-left corner and 1,1 its bottom-right. A point with in and out handles is a curve point; without them it is a corner. The box is fitted to the points after every change, so to place points by slide position give x 0.5, y 0.5, width 1 and height 1 with them. 2 to 200 points.", required: false, items: CommandField.structure([
        CommandField("x", "number", "Horizontal position in the box."),
        CommandField("y", "number", "Vertical position in the box."),
        CommandField("in_x", "number", "Horizontal position of the handle shaping the curve into this point.", required: false),
        CommandField("in_y", "number", "Vertical position of the handle shaping the curve into this point.", required: false),
        CommandField("out_x", "number", "Horizontal position of the handle shaping the curve out of this point.", required: false),
        CommandField("out_y", "number", "Vertical position of the handle shaping the curve out of this point.", required: false)
    ]))

    static func validate(_ points: [PathPoint]) throws {
        guard (2...maximumCount).contains(points.count) else { throw StudioError("Give a path 2 to \(maximumCount) points.") }
        for point in points {
            guard (point.inX == nil) == (point.inY == nil), (point.outX == nil) == (point.outY == nil) else {
                throw StudioError("Give each path handle both an x and a y.")
            }
            let coordinates = [point.x, point.y] + [point.inX, point.inY, point.outX, point.outY].compactMap { $0 }
            guard coordinates.allSatisfy({ $0.isFinite && (-10...10).contains($0) }) else {
                throw StudioError("Path point and handle coordinates must be numbers between -10 and 10.")
            }
        }
    }

    static func parse(_ value: Any?) throws -> [PathPoint] {
        guard let records = value as? [JSONRecord] else { throw StudioError("Give a list of path points.") }
        let points = try records.map { record -> PathPoint in
            func coordinate(_ key: String) throws -> Double? {
                guard let raw = record[key] else { return nil }
                guard let value = raw as? NSNumber, CFGetTypeID(value) != CFBooleanGetTypeID() else {
                    throw StudioError("Each path coordinate must be a number.")
                }
                return value.doubleValue
            }
            guard let x = try coordinate("x"), let y = try coordinate("y") else { throw StudioError("Every path point needs x and y.") }
            return try PathPoint(x: x, y: y, inX: coordinate("in_x"), inY: coordinate("in_y"), outX: coordinate("out_x"), outY: coordinate("out_y"))
        }
        try validate(points)
        return points
    }

    var record: JSONRecord {
        var result: JSONRecord = ["x": x, "y": y]
        result["in_x"] = inX
        result["in_y"] = inY
        result["out_x"] = outX
        result["out_y"] = outY
        return result
    }
}

extension SlideObject {
    /// Fits the box around the path's points and handles while every point keeps its place on the canvas,
    /// as ProPresenter does after a point moves. Rotation is respected.
    mutating func fitBoxToPath() {
        guard elementKind == .path, let points = pathPoints, !points.isEmpty else { return }
        let width = boxWidth * CanvasAlignment.width, height = boxHeight * CanvasAlignment.height
        var xs: [Double] = [], ys: [Double] = []
        for point in points {
            xs.append(point.x); ys.append(point.y)
            if let inX = point.inX, let inY = point.inY { xs.append(inX); ys.append(inY) }
            if let outX = point.outX, let outY = point.outY { xs.append(outX); ys.append(outY) }
        }
        let minX = xs.min()! * width, maxX = xs.max()! * width
        let minY = ys.min()! * height, maxY = ys.max()! * height
        let newWidth = min(2, max(0.01, (maxX - minX) / CanvasAlignment.width)) * CanvasAlignment.width
        let newHeight = min(2, max(0.01, (maxY - minY) / CanvasAlignment.height)) * CanvasAlignment.height
        let localX = (minX + maxX) / 2 - width / 2, localY = (minY + maxY) / 2 - height / 2
        let angle = (self.angle ?? 0) * .pi / 180
        let c = cos(angle), s = sin(angle)
        let oldX = x, oldY = y
        x = min(1, max(0, oldX + (localX * c - localY * s) / CanvasAlignment.width))
        y = min(1, max(0, oldY + (localX * s + localY * c) / CanvasAlignment.height))
        // Use the actual center and dimensions. A straight line still has a minimum-size box,
        // and a curve handle can pull the desired box center beyond the slide edge.
        let dx = (x - oldX) * CanvasAlignment.width, dy = (y - oldY) * CanvasAlignment.height
        let shiftX = dx * c + dy * s, shiftY = -dx * s + dy * c
        func fitX(_ value: Double) -> Double { 0.5 + ((value - 0.5) * width - shiftX) / newWidth }
        func fitY(_ value: Double) -> Double { 0.5 + ((value - 0.5) * height - shiftY) / newHeight }
        pathPoints = points.map { point in
            PathPoint(x: fitX(point.x), y: fitY(point.y),
                      inX: point.inX.map(fitX), inY: point.inY.map(fitY),
                      outX: point.outX.map(fitX), outY: point.outY.map(fitY))
        }
        self.width = newWidth / CanvasAlignment.width
        self.height = newHeight / CanvasAlignment.height
    }

    /// A path drawn open is only its outline, like a line.
    var isOpenPath: Bool { elementKind == .path && styling.flag("path_open") }
}
