import Foundation

/// Deterministic synthetic lip traces. These test the matcher, not the camera.
func testPhrases() throws {
    func trace(_ pattern: Int, frames: Int = 44, padding: Int = 4,
               drift: Double = 0, noise: Double = 0) -> [LipPoint] {
        (0..<(frames + padding * 2)).map { i in
            let t = min(1, max(0, Double(i - padding) / Double(frames - 1)))
            func pulse(_ centre: Double) -> Double {
                let x = (t - centre) * 12
                return exp(-x * x)
            }
            let first = pulse(0.21), second = pulse(0.49), third = pulse(0.77)
            let width: Double, height: Double
            switch pattern {
            case 0:
                width = 0.12 * first - 0.10 * third
                height = 0.22 * first + 0.12 * second + 0.05 * third
            case 1:
                width = -0.15 * first + 0.13 * third
                height = 0.05 * first + 0.28 * third
            default:
                width = -0.26 * second
                height = 0.39 * second
            }
            let jitter = noise * sin(2.7 * Double(i))
            return LipPoint(width: 0.81 + width + drift + jitter, opening: max(0, height - jitter))
        }
    }
    func expectRejection(_ operation: () throws -> Void) {
        do {
            try operation()
            preconditionFailure("Unexpected acceptance")
        } catch {
            precondition(error is LocalizedError)
        }
    }

    var book = PhraseBook()
    expectRejection { _ = try book.recognise(trace(0)) }
    expectRejection { try book.teach(" ", using: trace(0)) }
    expectRejection { try book.teach("line\nbreak", using: trace(0)) }
    expectRejection { try book.teach("bad", using: []) }
    expectRejection { try book.teach("bad", using: trace(0, frames: 510)) }
    var invalid = trace(0)
    invalid[7] = LipPoint(width: .nan, opening: 0)
    expectRejection { try book.teach("bad", using: invalid) }
    let still = Array(repeating: LipPoint(width: 0.83, opening: 0.02), count: 50)
    expectRejection { try book.teach("bad", using: still) }
    var glitch = still
    glitch[21] = LipPoint(width: 0.84, opening: 0.45)
    expectRejection { try book.teach("bad", using: glitch) }
    precondition(book.labels.isEmpty)

    for length in 42...47 {
        try book.teach(" Morning ", using: trace(0, frames: length))
    }
    try book.teach("Evening", using: trace(1))
    precondition(book.labels == ["Evening", "Morning"])
    precondition(book.count(for: "Morning") == 4)
    let data = try JSONEncoder().encode(book)
    var copy = try JSONDecoder().decode(PhraseBook.self, from: data)
    for length in [32, 44, 59] {
        let morning = try copy.recognise(trace(0, frames: length, padding: 14, drift: 0.035, noise: 0.015))
        let evening = try copy.recognise(trace(1, frames: length, padding: 1, drift: -0.03, noise: 0.01))
        precondition(morning == "Morning" && evening == "Evening")
    }
    expectRejection { _ = try copy.recognise(still) }
    expectRejection { _ = try copy.recognise(trace(2)) }
    expectRejection { _ = try copy.recognise(trace(1, frames: 140)) }
    try copy.teach("Duplicate", using: trace(1))
    expectRejection { _ = try copy.recognise(trace(1)) }
    copy.remove("Duplicate")
    copy.remove("Evening")
    precondition(copy.labels == ["Morning"])
    expectRejection { _ = try copy.recognise(trace(1)) }
    for index in 1...19 { try copy.teach(String(index), using: trace(1)) }
    expectRejection { try copy.teach("Overflow", using: trace(1)) }
    try copy.teach("Morning", using: trace(0))
    precondition(copy.labels.count == 20)
}
