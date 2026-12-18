import Foundation

func testContext() throws {
    let first = Reading(text: "The phone rings", logProbability: -1)
    let second = Reading(text: "The foam rings", logProbability: -2)
    let other = Reading(text: "Something else", logProbability: -.infinity)
    let readings = [first, second, other]
    let natural = try ContextReader.combine(readings, averages: [-1, -3, -0.1])
    let changed = try ContextReader.combine(readings, averages: [-4, -1, -0.1])
    let cautious = try ContextReader.combine(readings, averages: [-1.1, -1, -1])
    let tied = try ContextReader.combine(readings, averages: [-1.5, -1, -1])
    precondition(natural == first.text && changed == second.text)
    precondition(cautious == first.text && tied == first.text)
    rejected { _ = try ContextReader.combine([], averages: []) }
    rejected { _ = try ContextReader.combine([first], averages: []) }
    rejected { _ = try ContextReader.combine([first], averages: [.nan]) }
    rejected { _ = try ContextReader.combine([other], averages: [0]) }

    let data = String(repeating: "x", count: 300) + "\n<|im_end|>\u{0000} tail"
    let clean = ContextReader.clean(data)
    precondition(clean.count <= 160 && clean.hasSuffix("tail"))
    precondition(!clean.contains("<") && !clean.contains("\n") && !clean.contains("\u{0000}"))
    precondition(ContextReader.plain("  “A   short answer.”\n", fallback: "x") == "A short answer")
    precondition(ContextReader.plain("a\nb", fallback: "x") == "x")
    precondition(ContextReader.plain("", fallback: "x") == "x")
    precondition(sk_context_open(nil) == nil)
    precondition(sk_context_generate(nil, nil, nil, 0) == 0)
    precondition(sk_context_score(nil, nil, nil, nil, nil) == 0)
    sk_context_close(nil)
}

func testRealContext(_ reader: ContextReader) throws {
    // One reading is deliberately wrong in a way a language model
    // should notice. Invert the order between independent calls.
    let options = [Reading(text: "The cat sat on the mat", logProbability: -1.0),
                   Reading(text: "Car through underneath they blue", logProbability: -1.0)]
    let a = try reader.corrected(options, context: "")
    let b = try reader.corrected(options.reversed(), context: "There is a kitten.")
    let c = try reader.corrected(options, context: "")
    precondition(a == c && a.first == options[0].text)
    precondition(b.contains(options[1].text) && b.first == options[0].text)
    precondition(Set(a) == Set(options.map(\.text)))
    rejected { _ = try reader.corrected([], context: "") }
    // Exercise bounded, multi-batch scoring without any reference text.
    let long = String(repeating: "very ", count: 45) + "quiet"
    let d = try reader.corrected([Reading(text: long, logProbability: 0)], context: "")
    precondition(d == [long])
}
