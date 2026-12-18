import Foundation

/// Distances in units of inter-eye distance, measured at 25 Hz.
struct LipPoint: Codable, Sendable {
    let width: Double
    let opening: Double
}

/// A small, speaker-specific vocabulary. Only the labels and two traces per
/// example are serialised. The distances are heuristics, never probabilities.
struct PhraseBook: Codable, Sendable {
    private var examples: [String: [[LipPoint]]] = [:]

    init() {}

    var labels: [String] { examples.keys.sorted() }

    func count(for label: String) -> Int { examples[label]?.count ?? 0 }

    mutating func remove(_ label: String) { examples.removeValue(forKey: label) }

    mutating func teach(_ text: String, using points: [LipPoint]) throws {
        let label = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !label.isEmpty, label.count <= 120,
              label.rangeOfCharacter(from: .controlCharacters.union(.newlines)) == nil
        else { throw PhraseError.badLabel }
        guard examples[label] != nil || examples.count < 20 else { throw PhraseError.full }
        let sample = try Self.prepare(points)
        var clips = examples[label] ?? []
        clips.append(sample)
        examples[label] = Array(clips.suffix(4))
    }

    func recognise(_ points: [LipPoint]) throws -> String {
        guard !examples.isEmpty else { throw PhraseError.empty }
        let query = try Self.prepare(points)
        // Compare distinct labels, so repeat examples cannot make their own
        // phrase look ambiguous. A second good example helps resolve noise.
        var scores = [(label: String, cost: Double)]()
        for (label, samples) in examples {
            let costs = samples.compactMap { Self.distance(query, $0) }.sorted()
            guard let best = costs.first else { continue }
            let penalty = costs.count > 1 ? min(0.008, 0.2 * (costs[1] - best)) : 0
            scores.append((label, best + penalty))
        }
        scores.sort { $0.cost < $1.cost }
        guard let best = scores.first, best.cost <= 0.053 else { throw PhraseError.unmatched }
        if scores.count > 1, scores[1].cost - best.cost < max(0.011, 0.25 * best.cost) {
            throw PhraseError.ambiguous
        }
        return best.label
    }

    private static func prepare(_ raw: [LipPoint]) throws -> [LipPoint] {
        guard raw.count >= 10 else { throw PhraseError.short }
        guard raw.count <= 500 else { throw PhraseError.long }
        guard raw.allSatisfy({ (0.1...2.0).contains($0.width) && (0...1.5).contains($0.opening) })
        else { throw PhraseError.tracking }

        // Reduce per-frame landmark jitter. Estimate leading and trailing
        // stillness independently, including when the lips end slightly open.
        let smooth = raw.indices.map { i -> LipPoint in
            let a = raw[max(i - 1, 0)], b = raw[i], c = raw[min(i + 1, raw.count - 1)]
            return LipPoint(width: (a.width + 2 * b.width + c.width) / 4,
                            opening: (a.opening + 2 * b.opening + c.opening) / 4)
        }
        func moved(_ a: LipPoint, _ b: LipPoint) -> Bool {
            abs(a.opening - b.opening) > 0.035 || abs(a.width - b.width) > 0.045
        }
        guard let start = smooth.firstIndex(where: { moved($0, smooth[0]) }),
              let end = smooth.lastIndex(where: { moved($0, smooth[smooth.count - 1]) })
        else { throw PhraseError.still }
        let lo = max(0, start - 3), hi = min(smooth.count - 1, end + 3)
        guard hi - lo >= 7 else { throw PhraseError.still }
        guard hi - lo < 200 else { throw PhraseError.long }
        // Check the raw trace as well. Smoothing would otherwise smear a
        // single bad landmark over three frames and suggest genuine movement.
        func span(_ values: [Double]) -> Double {
            let sorted = values.sorted(), edge = max(1, values.count / 12)
            return sorted[sorted.count - 1 - edge] - sorted[edge]
        }
        func hasMotion(_ clip: ArraySlice<LipPoint>) -> Bool {
            span(clip.map(\.opening)) > 0.057 || span(clip.map(\.width)) > 0.085
        }
        guard hasMotion(raw[lo...hi]), hasMotion(smooth[lo...hi])
        else { throw PhraseError.still }
        return Array(smooth[lo...hi])
    }

    /// Banded dynamic time warping with a small penalty on stretched frames.
    /// Subtract part of the mean offset to tolerate different camera angles,
    /// retaining some absolute scale to distinguish open and rounded vowels.
    private static func distance(_ a: [LipPoint], _ b: [LipPoint]) -> Double? {
        let n = a.count, m = b.count
        guard (8...200).contains(m), max(n, m) <= 2 * min(n, m) else { return nil }
        func mean(_ points: [LipPoint], _ key: KeyPath<LipPoint, Double>) -> Double {
            points.reduce(0) { $0 + $1[keyPath: key] } / Double(points.count)
        }
        let w = 0.8 * (mean(a, \.width) - mean(b, \.width))
        let h = 0.6 * (mean(a, \.opening) - mean(b, \.opening))
        var prev = [Double](repeating: .infinity, count: m + 1)
        var row = prev
        prev[0] = 0
        let radius = max(3, m / 5)
        for i in 1...n {
            let centre = Int((Double(i * m) / Double(n)).rounded())
            let lo = max(1, centre - radius), hi = min(m, centre + radius)
            // The band only moves right, so cells beyond hi are still infinity.
            row[lo - 1] = .infinity
            for j in lo...hi {
                let dw = a[i - 1].width - b[j - 1].width - w
                let dh = a[i - 1].opening - b[j - 1].opening - h
                let cost = 0.65 * dw * dw + dh * dh
                let stretch = min(prev[j], row[j - 1]) + 0.00035
                row[j] = cost + min(prev[j - 1], stretch)
            }
            swap(&prev, &row)
        }
        let rms = sqrt(prev[m] / Double(max(m, n)))
        let duration = abs(log(Double(n) / Double(m)))
        guard rms.isFinite else { return nil }
        return rms + 0.025 * duration
    }
}

private enum PhraseError: LocalizedError {
    case badLabel, full, empty, short, long, tracking, still, unmatched, ambiguous

    var errorDescription: String? {
        switch self {
        case .badLabel: return "Enter a single line of 1 to 120 characters."
        case .full: return "You have 20 phrases. Remove one before adding another."
        case .empty: return "Teach a phrase first, then mouth it again to recognise it."
        case .short: return "Try a slightly longer phrase."
        case .long: return "Keep the phrase under eight seconds."
        case .tracking: return "Face the camera directly and try again in good light."
        case .still: return "Too little lip movement. Begin and end with your lips at rest."
        case .unmatched: return "No close match. Try again or teach another example."
        case .ambiguous: return "Two phrases look alike. Try more distinct mouth movements."
        }
    }
}
