import Foundation

func rejected(_ test: () throws -> Void) {
    do { try test(); preconditionFailure("Expected input rejection") }
    catch { precondition(error is ReadingError) }
}

func testDecoder() throws {
    let vocab = ["<blank>", "▁HI", "▁THERE", "S", "<eos>"]
    func decode(_ path: [Int]) throws -> [String] {
        let data = path.flatMap { id in vocab.indices.map { $0 == id ? Float(0) : -Float.infinity } }
        return try Decoder.choices(data, vocabulary: vocab)
    }
    let answers = try decode([0, 1, 1, 0, 1, 2, 2, 3, 4])
    precondition(answers == ["Hi hi theres"])
    rejected { _ = try decode([0, 0, 0, 4]) }
    rejected { _ = try Decoder.choices([.nan, 0, 0, 0, 0], vocabulary: vocab) }
    rejected { _ = try Decoder.choices([0, 1, 1], vocabulary: vocab) }
    // Two likely readings. Check that the lower-ranked reading is available.
    let unsure = try Decoder.choices([-10, -0.4, -1.1, -30, -30], vocabulary: vocab)
    precondition(unsure == ["Hi", "There"])
}

func frame(_ time: Double, open: Double = 3, shift: Int = 0, seen: Bool = true,
           pixels: [UInt8] = []) -> CameraFrame {
    let dx = 128.0 + Double(shift) - Alignment.reference[3].x
    let dy = 160.0 - Alignment.reference[3].y
    let q = Alignment.reference.map { CGPoint(x: $0.x + dx, y: $0.y + dy) }
    let anchors = FaceAnchors(leftEye: q[0], rightEye: q[1], nose: q[2], mouth: q[3],
                              mouthWidth: 43, aperture: open)
    return CameraFrame(time: time, luma: pixels.isEmpty ? .init(repeating: 100, count: 256*256) : pixels,
                       width: 256, height: 256, anchors: seen ? anchors : nil, issue: nil)
}

func testAlignment() throws {
    let series = (0...30).map { i in
        frame(1.0 + Double(i) / 30, open: i < 12 ? 10 : 1, seen: i != 15)
    }
    let clip = try Clip(series)
    precondition(clip.frames.count == 26 && clip.points.count == 26)
    let pixels = try clip.mouthPixels()
    precondition(pixels.count == 26 * 88 * 88 && pixels.allSatisfy { $0 == 100 })
    rejected { _ = try Clip([]) }
    rejected { _ = try Clip([frame(0, seen: false)]) }
    rejected { _ = try Clip(Array(series.prefix(3))) }
    rejected { _ = try Clip(series + [frame(3.1)]) }
    rejected { _ = try Clip((0..<20).map { frame(Double($0) / 25) }).mouthPixels() }

    // A one-pixel marker at the mouth centre must survive head roll and scale.
    var grid = [UInt8](repeating: 0, count: 256 * 256)
    grid[100 * 256 + 80] = 255
    grid[120 * 256 + 80] = 150
    let p = Alignment.reference.map {
        CGPoint(x: 80 - 2 * ($0.y - Alignment.reference[3].y),
                y: 100 + 2 * ($0.x - Alignment.reference[3].x))
    }
    let a = FaceAnchors(leftEye: p[0], rightEye: p[1], nose: p[2], mouth: p[3],
                        mouthWidth: 85, aperture: 2)
    let rotated = CameraFrame(time: 0, luma: grid, width: 256, height: 256, anchors: a, issue: nil)
    var out = [UInt8]()
    try Alignment.append(rotated, window: [a], to: &out)
    precondition(out[44 * 88 + 44] == 255 && out[44 * 88 + 54] == 150)
}

/// Embed known crops in synthetic translated canvases. This checks the
/// alignment math independently of the camera's landmark quality.
func roundTrip(_ raw: [UInt8]) throws -> [UInt8] {
    let count = raw.count / 7744
    guard (12...250).contains(count), raw.count == count * 7744 else {
        throw ReadingError("Expected 12 to 250 consecutive 88 by 88 byte frames.")
    }
    let frames = (0..<count).map { t -> CameraFrame in
        let dx = (t % 19) - 9
        var image = [UInt8](repeating: 7, count: 256 * 256)
        for y in 0..<88 {
            let start = (116 + y) * 256 + 84 + dx
            let src = t * 7744 + y * 88
            image.replaceSubrange(start..<(start + 88), with: raw[src..<(src + 88)])
        }
        return frame(Double(t) / 25, open: t % 7 < 3 ? 2 : 10, shift: dx, pixels: image)
    }
    let result = try Clip(frames).mouthPixels()
    precondition(result == raw, "Alignment should reconstruct every byte")
    return result
}

try testDecoder()
try testPhrases()
try testContext()
FollowUp.test()
try testAlignment()
_ = try roundTrip((0..<(14 * 7744)).map { UInt8(truncatingIfNeeded: $0 * 31) })
precondition(sk_read(nil, nil, 0, nil, 0, nil, 0) == 0)
print("Passed alignment, resampling, CTC, context ranking, personal phrases, persistence and rejection tests.")
if CommandLine.arguments.count == 5 && CommandLine.arguments[1] == "--followup" {
    let urls = CommandLine.arguments.dropFirst(2).map { URL(fileURLWithPath: $0) }
    try FollowUp.run(urls[0], urls[1], urls[2])
} else if CommandLine.arguments.count > 2 && CommandLine.arguments[1] != "--benchmark" {
    let reader = try EnglishReader(directory: URL(fileURLWithPath: CommandLine.arguments[1]))
    rejected { _ = try reader.transcribe([0]) }
    for file in CommandLine.arguments.dropFirst(2) {
        let raw = try Data(contentsOf: URL(fileURLWithPath: file))
        let result = try reader.transcribe(roundTrip(Array(raw)))
        print("\(file): \(result.joined(separator: " | "))")
    }
}

if CommandLine.arguments.count == 5 && CommandLine.arguments[1] == "--benchmark" {
    let models = CommandLine.arguments[2]
    let gram = CommandLine.arguments[3]
    let folder = CommandLine.arguments[4]
    let visual = try EnglishReader(directory: URL(fileURLWithPath: models))
    let llm = try ContextReader(model: URL(fileURLWithPath: gram))
    try testRealContext(llm)
    let directory = URL(fileURLWithPath: folder)
    let coder = JSONEncoder()
    coder.outputFormatting = .sortedKeys
    for i in 0..<20 {
        let id = String(format: "%02d", i)
        let raw = try Data(contentsOf: directory.appendingPathComponent(id + ".bin"))
        let readings = try visual.readings(roundTrip(Array(raw)))
        let ranked = try llm.corrected(readings, context: "")
        precondition(ranked.contains(readings[0].text))
        precondition(ranked.count <= 3 && Set(ranked).isSubset(of: Set(readings.map(\.text))))
        let rewrite = try llm.rewrite(readings)
        let record = ["id": id, "original": readings[0].text, "ranked": ranked[0], "rewrite": rewrite]
        print(String(decoding: try coder.encode(record), as: UTF8.self))
        fflush(stdout)
    }
}
