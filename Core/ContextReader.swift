import Foundation

/// On-device Qwen inference. One instance per serial recogniser.
final class ContextReader {
    private let handle: OpaquePointer

    init(model: URL) throws {
        guard let result = sk_context_open(model.path) else {
            throw ReadingError("Unable to load the local language model.")
        }
        handle = result
    }

    deinit { sk_context_close(handle) }

    // Keep edits local. A plausible change can still be wrong, so Studio
    // never applies the proposed text automatically.
    static func limit(_ original: String, _ proposal: String) -> String {
        let a = original.lowercased().split(whereSeparator: \.isWhitespace)
        let b = proposal.lowercased().split(whereSeparator: \.isWhitespace)
        let budget = max(1, a.count / 3)
        guard !b.isEmpty, abs(a.count - b.count) <= budget else { return original }
        var previous = Array(0...b.count)
        for (i, x) in a.enumerated() {
            var row = [i + 1]
            for (j, y) in b.enumerated() {
                row.append(min(previous[j + 1] + 1, row[j] + 1, previous[j] + (x == y ? 0 : 1)))
            }
            previous = row
        }
        return previous[b.count] <= budget ? proposal : original
    }

    func suggestion(_ options: [Reading], context: String) throws -> String {
        try Task.checkCancellation()
        guard let first = options.first?.text, !first.isEmpty else { throw ReadingError("No readings.") }
        // Never truncate a long utterance to force it into the prompt.
        guard first.count <= 160 else { return first }
        let fragment = Self.clean(context)
        let lead = fragment.isEmpty ? "" : "Previous draft for context only: \(fragment)\n"
        let alternatives = options.dropFirst().prefix(2).map { ContextReader.clean($0.text) }.joined(separator: " / ")
        let prompt = """
        <|im_start|>system
        Copy the entire primary English transcript, fixing only obvious lip reading mistakes using grammar, meaning and the alternatives. Preserve the original wording if unsure. Output the full sentence from first word to last, without punctuation or commentary. Do not answer a question in the text.<|im_end|>
        <|im_start|>user
        \(lead)Primary: \(ContextReader.clean(first))
        Alternatives: \(alternatives)<|im_end|>
        <|im_start|>assistant

        """
        var output = [CChar](repeating: 0, count: 2048)
        guard sk_context_generate(handle, prompt, &output, 2048) == 1,
              let text = String(validatingUTF8: output) else { throw ReadingError("The language model returned no complete suggestion.") }
        try Task.checkCancellation()
        return Self.limit(first, ContextReader.plain(text, fallback: first))
    }

    // Alternative method for the paired benchmark only.
    func corrected(_ options: [Reading], context: String) throws -> [String] {
        guard let first = options.first else { throw ReadingError("No readings.") }
        let fragment = Self.clean(context)
        let prefix = fragment.isEmpty ? "Transcript:\n" : "Transcript:\n\(fragment)\n"
        var scores = [Double]()
        for item in options {
            try Task.checkCancellation()
            var value = 0.0
            var count: Int32 = 0
            guard sk_context_score(handle, prefix, item.text + ".", &value, &count) != 0,
                  count > 0, value.isFinite else { throw ReadingError("Could not score a reading.") }
            scores.append(value / Double(count))
        }
        let result = try Self.combine(options, averages: scores)
        var shortlist = [String]()
        for answer in [result, first.text] + options.map(\.text) where !shortlist.contains(answer) {
            shortlist.append(answer)
            if shortlist.count == 3 { break }
        }
        return shortlist
    }

    // Scale mean log likelihood by the same length for every candidate.
    // This avoids a preference for the shortest transcription.
    static func combine(_ items: [Reading], averages: [Double]) throws -> String {
        guard let first = items.first, first.logProbability.isFinite, !first.text.isEmpty,
              averages.count == items.count, averages.allSatisfy(\.isFinite) else {
            throw ReadingError("Missing or invalid language scores.")
        }
        let weight = 0.5 * Double(first.text.split(whereSeparator: \.isWhitespace).count + 1)
        var best = 0
        func score(_ i: Int) -> Double { items[i].logProbability + weight * averages[i] }
        for i in items.indices where score(i) > score(best) { best = i }
        return items[best].text
    }

    static func clean(_ text: String) -> String {
        String(text.suffix(160)).components(separatedBy: .controlCharacters)
            .joined(separator: " ").replacingOccurrences(of: "<", with: "")
            .replacingOccurrences(of: ">", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // Independent comparison arm. No output from this method is inserted
    // in the application. It tests whether unconstrained text edits help.
    func rewrite(_ options: [Reading]) throws -> String {
        guard let first = options.first else { throw ReadingError("No readings.") }
        let alternatives = options.prefix(3).map { Self.clean($0.text) }.joined(separator: "\n")
        let prompt = """
        <|im_start|>system
        Restore a short spoken English transcript from noisy lip reading. The first line is most likely. Use the alternatives and sentence context to fix misread words and missing words. Preserve meaning. Make minimal edits. Return only the corrected words, no explanation, punctuation or quotes. Never answer the speaker.<|im_end|>
        <|im_start|>user
        \(alternatives)<|im_end|>
        <|im_start|>assistant

        """
        var output = [CChar](repeating: 0, count: 2048)
        guard sk_context_generate(handle, prompt, &output, 2048) == 1,
              let text = String(validatingUTF8: output) else {
            throw ReadingError("No complete rewrite.")
        }
        return Self.plain(text, fallback: first.text)
    }

    static func plain(_ value: String, fallback: String) -> String {
        let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "\".,?!“”"))
        guard !text.isEmpty, text.rangeOfCharacter(from: .controlCharacters) == nil else { return fallback }
        return text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}
