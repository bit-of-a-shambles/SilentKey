import Foundation

/// Independent repeat of the exploratory edit limit using the production code.
enum FollowUp {
    static func test() {
        let example = "I saw the green boat"
        precondition(ContextReader.limit(example, "boat") == example)
        precondition(ContextReader.limit(example, "I saw the green coat") == "I saw the green coat")
        precondition(ContextReader.limit(example, "I saw red cars") == example)
        precondition(ContextReader.limit(example, "") == example)
        precondition(ContextReader.limit(example, "I saw green boat") == "I saw green boat")
    }

    static func run(_ models: URL, _ gram: URL, _ clips: URL) throws {
        let visual = try EnglishReader(directory: models)
        let reader = try ContextReader(model: gram)
        let coder = JSONEncoder()
        coder.outputFormatting = .sortedKeys
        for i in 0..<20 {
            let id = String(format: "%02d", i)
            let raw = try Data(contentsOf: clips.appendingPathComponent(id + ".bin"))
            let options = try visual.readings(roundTrip(Array(raw)))
            let proposed = try reader.suggestion(options, context: "")
            let result = ["id": id, "original": options[0].text, "guarded": proposed]
            print(String(decoding: try coder.encode(result), as: UTF8.self))
            fflush(stdout)
        }
    }
}
