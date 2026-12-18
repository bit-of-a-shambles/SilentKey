import Foundation

struct Clip {
    let frames: [CameraFrame]
    let points: [LipPoint]

    /// One position per 40 ms. Trim start-up and stop latency. A brief loss of
    /// landmarks may be bridged, but never concatenate two disjoint clips.
    init(_ captured: [CameraFrame]) throws {
        let usable = captured.filter { frame in
            guard frame.time.isFinite, let face = frame.anchors,
                  frame.width > 1, frame.height > 1, frame.width <= 4096, frame.height <= 4096,
                  frame.luma.count == frame.width * frame.height else { return false }
            let positions = [face.leftEye, face.rightEye, face.nose, face.mouth]
            return face.separation >= 20 && face.aperture.isFinite && face.mouthWidth.isFinite &&
                positions.allSatisfy { $0.x >= 0 && $0.x < CGFloat(frame.width)
                    && $0.y >= 0 && $0.y < CGFloat(frame.height) }
        }
        guard let first = usable.first, let last = usable.last else {
            throw ReadingError("No face tracked. Look straight at the camera in good light.")
        }
        let duration = last.time - first.time
        guard duration >= 0.4, duration < 20 else {
            throw ReadingError("Mouth a short sentence after the camera finds your face.")
        }
        for (a, b) in zip(usable, usable.dropFirst()) {
            guard (0.0...0.25).contains(b.time - a.time) else {
                throw ReadingError("Lost sight of your lips. Keep your face in the frame.")
            }
        }
        guard Double(usable.count - 1) / duration >= 12 else {
            throw ReadingError("Too few clear frames. Improve the lighting and try again.")
        }
        var selected = [CameraFrame]()
        var index = 0
        for t in 0..<min(500, 1 + Int((duration * 25).rounded())) {
            let time = first.time + Double(t) / 25
            while index + 1 < usable.count &&
                abs(usable[index + 1].time - time) < abs(usable[index].time - time) { index += 1 }
            selected.append(usable[index])
        }
        frames = selected
        points = selected.compactMap { $0.anchors?.metrics }
    }

    func mouthPixels() throws -> [UInt8] {
        // Guard against plausible prose generated from a stationary face.
        func spread(_ key: KeyPath<LipPoint, Double>) -> Double {
            let v = points.map { $0[keyPath: key] }.sorted()
            let trim = max(1, v.count / 20)
            return v[v.count - trim - 1] - v[trim]
        }
        guard spread(\.opening) > 0.032 || spread(\.width) > 0.06 else {
            throw ReadingError("Too little lip movement. Mouth each word clearly.")
        }
        var pixels = [UInt8]()
        pixels.reserveCapacity(frames.count * 88 * 88)
        for i in frames.indices {
            let radius = min(6, i, frames.count - 1 - i)
            let nearby = frames[(i - radius)...(i + radius)].compactMap(\.anchors)
            try Alignment.append(frames[i], window: nearby, to: &pixels)
        }
        return pixels
    }
}

extension FaceAnchors {
    var separation: Double { Double(hypot(rightEye.x - leftEye.x, rightEye.y - leftEye.y)) }
    var metrics: LipPoint { LipPoint(width: mouthWidth / separation, opening: aperture / separation) }
}

enum Alignment {
    // Four mean positions from the Auto-AVSR 256 px MediaPipe reference.
    // Co-ordinates are in unmirrored image order. See NOTICE.md.
    static let reference = [
        CGPoint(x: 102.073943, y: 94.272304), CGPoint(x: 156.361305, y: 93.578156),
        CGPoint(x: 129.003738, y: 135.903430), CGPoint(x: 129.313373, y: 157.822996)
    ]

    private static func centre(_ a: [CGPoint]) -> CGPoint {
        CGPoint(x: a.reduce(0) { $0 + $1.x } / CGFloat(a.count),
                y: a.reduce(0) { $0 + $1.y } / CGFloat(a.count))
    }

    /// Smooth the relative positions over a symmetric window. Preserve the
    /// current centroid to avoid smearing lateral motion. Least-squares fit
    /// a rotation plus uniform scale, then sample directly in the source.
    static func append(_ frame: CameraFrame, window: [FaceAnchors], to out: inout [UInt8]) throws {
        guard let now = frame.anchors, !window.isEmpty,
              frame.width > 1, frame.height > 1,
              frame.luma.count == frame.width * frame.height else {
            throw ReadingError("Missing face data.")
        }
        let mean = [centre(window.map(\.leftEye)), centre(window.map(\.rightEye)),
                    centre(window.map(\.nose)), centre(window.map(\.mouth))]
        let centred = centre(mean), goal = centre(reference)
        let current = centre([now.leftEye, now.rightEye, now.nose, now.mouth])
        var dot = 0.0, cross = 0.0, norm = 0.0
        for (src, dst) in zip(mean, reference) {
            let x = Double(src.x - centred.x), y = Double(src.y - centred.y)
            let u = Double(dst.x - goal.x), v = Double(dst.y - goal.y)
            dot += x * u + y * v
            cross += x * v - y * u
            norm += x * x + y * y
        }
        let d = dot * dot + cross * cross
        guard norm > 0, d.isFinite, d > 1 else { throw ReadingError("Unstable face landmarks.") }
        let a = norm * dot / d, b = norm * cross / d
        let mx = Double(current.x + mean[3].x - centred.x)
        let my = Double(current.y + mean[3].y - centred.y)
        let w = frame.width, h = frame.height
        guard mx.isFinite, my.isFinite, a.isFinite, b.isFinite,
              mx >= 0, my >= 0, mx < Double(w), my < Double(h) else {
            throw ReadingError("Centre your mouth in the frame.")
        }
        // 96 px patch with the outer four pixels removed on each edge.
        let bytes = frame.luma
        for row in -44..<44 {
            let ox = mx + b * Double(row)
            let oy = my + a * Double(row)
            for col in -44..<44 {
                let x = ox + a * Double(col), y = oy - b * Double(col)
                guard x >= 0, y >= 0, x < Double(w - 1), y < Double(h - 1) else {
                    out.append(0)
                    continue
                }
                let ix = Int(x), iy = Int(y)
                let dx = x - Double(ix), dy = y - Double(iy)
                let j = iy * w + ix
                let upper = (1 - dx) * Double(bytes[j]) + dx * Double(bytes[j + 1])
                let lower = (1 - dx) * Double(bytes[j + w]) + dx * Double(bytes[j + w + 1])
                out.append(UInt8(clamping: Int((upper + (lower - upper) * dy).rounded())))
            }
        }
    }
}
