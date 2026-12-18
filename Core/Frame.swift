import Foundation

/// Image coordinates, in pixels from the top left. Left/right refer to the
/// unmirrored image, not to the person. The nose anchor is at its base.
struct FaceAnchors: Sendable {
    let leftEye, rightEye, nose, mouth: CGPoint
    let mouthWidth, aperture: Double
}

struct CameraFrame: Sendable {
    let time: Double
    let luma: [UInt8]  // Full range, exactly width * height bytes, no padding.
    let width, height: Int
    let anchors: FaceAnchors?
    let issue: String?
}
