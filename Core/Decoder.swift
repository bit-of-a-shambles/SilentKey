import Foundation

struct Reading: Sendable {
    let text: String
    let logProbability: Double
}

/// CTC prefix beam search. Keep blank and non-blank endings separate so that
/// two instances of the same piece separated by silence remain distinct.
enum Decoder {
    private static func logAdd(_ x: Double, _ y: Double) -> Double {
        if x == -.infinity { return y }
        if y == -.infinity { return x }
        return max(x, y) + log1p(exp(-abs(x - y)))
    }

    private struct Scores {
        var blank = -Double.infinity
        var token = -Double.infinity
        var total: Double { logAdd(blank, token) }
    }

    static func choices(_ values: [Float], vocabulary: [String]) throws -> [String] {
        Array(try readings(values, vocabulary: vocabulary).prefix(3).map(\.text))
    }

    static func readings(_ values: [Float], vocabulary: [String]) throws -> [Reading] {
        let size = vocabulary.count
        guard size >= 3, !values.isEmpty, values.count.isMultiple(of: size) else {
            throw ReadingError("Invalid model output.")
        }
        var beam: [[Int]: Scores] = [ []: Scores(blank: 0) ]
        var greedy = [Int]()
        var previous = 0
        for start in stride(from: 0, to: values.count, by: size) {
            let row = values[start..<(start + size)]
            var candidates = [Int]()
            var best = 0
            for i in 0..<size {
                let v = row[start + i]
                guard v.isFinite || v == -.infinity else {
                    throw ReadingError("The model returned invalid scores.")
                }
                if v > row[start + best] { best = i }
                if i == 0 || i == size - 1 || v < -14 { continue }
                if candidates.count == 8, let tail = candidates.last, v <= row[start + tail] { continue }
                let at = candidates.firstIndex { v > row[start + $0] } ?? candidates.endIndex
                candidates.insert(i, at: at)
                if candidates.count > 8 { candidates.removeLast() }
            }
            if best != previous && best != 0 && best != size - 1 { greedy.append(best) }
            previous = best
            let silence = logAdd(Double(row[start]), Double(row[start + size - 1]))
            var next = [[Int]: Scores]()
            for (prefix, p) in beam {
                let total = p.total
                var unchanged = next[prefix] ?? Scores()
                unchanged.blank = logAdd(unchanged.blank, total + silence)
                if let last = prefix.last {
                    unchanged.token = logAdd(unchanged.token, p.token + Double(row[start + last]))
                }
                next[prefix] = unchanged
                for i in candidates {
                    let cost = (i == prefix.last ? p.blank : total) + Double(row[start + i])
                    guard cost.isFinite else { continue }
                    let extended = prefix + [i]
                    var updated = next[extended] ?? Scores()
                    updated.token = logAdd(updated.token, cost)
                    next[extended] = updated
                }
            }
            beam = Dictionary(uniqueKeysWithValues: ranked(next).prefix(12).map { ($0.key, $0.value) })
        }
        let ordered = ranked(beam).filter { $0.value.total.isFinite }.map(\.key)
        guard let winner = ordered.first, !winner.isEmpty, !greedy.isEmpty else {
            throw ReadingError("No words recognised. Try a short sentence in good light.")
        }
        var choices = [Reading]()
        for path in ordered + [greedy] {
            let pieces = path.map { vocabulary[$0] == "<unk>" ? "?" : vocabulary[$0] }.joined()
            let words = pieces.replacingOccurrences(of: "▁", with: " ")
                .split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
            guard let first = words.first else { continue }
            let result = first.uppercased() + words.dropFirst().lowercased()
            if !choices.contains(where: { $0.text == result }) {
                choices.append(Reading(text: result, logProbability: beam[path]?.total ?? -.infinity))
            }
            if choices.count == 6 { break }
        }
        guard !choices.isEmpty else { throw ReadingError("Try mouthing a longer sentence.") }
        return choices
    }

    private static func ranked(_ beam: [[Int]: Scores]) -> [(key: [Int], value: Scores)] {
        beam.sorted {
            let x = $0.value.total, y = $1.value.total
            return x == y ? $0.key.lexicographicallyPrecedes($1.key) : x > y
        }
    }
}
