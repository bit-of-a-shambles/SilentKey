import Accelerate
import AVFoundation
import CoreImage
import Foundation
import Vision

/// Keep AVFoundation and Vision off the UI thread. Every recording gets a new
/// identity, so a late permission reply or frame cannot restart a stopped take.
@MainActor
final class Camera {
    private var stream: VideoStream?
    private var recording: UUID?

    func start(
        onFrame: @escaping (CameraFrame) -> Void,
        onPreview: @escaping (CGImage) -> Void,
        onError: @escaping (String) -> Void
    ) {
        stop()
        let id = UUID()
        recording = id

        let authorised: @MainActor (Bool) -> Void = { [weak self] allowed in
            guard let self, self.recording == id else { return }
            guard allowed else {
                self.stop()
                onError("Allow camera access for SilentKey in Settings under Privacy & Security.")
                return
            }

            let next = VideoStream(deliver: { [weak self] frame, preview in
                DispatchQueue.main.async {
                    guard let self, self.recording == id else { return }
                    if let preview { onPreview(preview) }
                    onFrame(frame)
                }
            }, fail: { [weak self] message in
                DispatchQueue.main.async {
                    guard let self, self.recording == id else { return }
                    self.stop()
                    onError(message)
                }
            })
            self.stream = next
            next.start()
        }

        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            authorised(true)
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { granted in
                DispatchQueue.main.async { authorised(granted) }
            }
        default:
            authorised(false)
        }
    }

    func stop() {
        recording = nil
        stream?.stop()
        stream = nil
    }

    deinit { stream?.stop() }
}

private final class VideoStream: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    // Serialise stop and the next start even if a new take starts immediately.
    private static let control = DispatchQueue(label: "SilentKey.camera", qos: .userInitiated)
    private let samples = DispatchQueue(label: "SilentKey.vision", qos: .userInitiated)
    private let lock = NSLock()
    private var cancelled = false
    private lazy var session = AVCaptureSession()
    private lazy var output = AVCaptureVideoDataOutput()
    private var observers: [NSObjectProtocol] = []
    private let deliver: (CameraFrame, CGImage?) -> Void
    private let fail: (String) -> Void

    // Only the sample queue touches the request and preview timestamp.
    private let request = VNDetectFaceLandmarksRequest()
    private static let context = CIContext(options: [.cacheIntermediates: false])
    private var lastPreview = -Double.infinity

    init(deliver: @escaping (CameraFrame, CGImage?) -> Void, fail: @escaping (String) -> Void) {
        self.deliver = deliver
        self.fail = fail
        super.init()
    }

    func start() {
        Self.control.async { [self] in
            guard !lock.withLock({ cancelled }) else { return }
            do {
                try configure()
            } catch {
                fail(error.localizedDescription)
                return
            }
            guard !lock.withLock({ cancelled }) else { return }
            let center = NotificationCenter.default
            observers.append(center.addObserver(
                forName: AVCaptureSession.runtimeErrorNotification, object: session, queue: nil
            ) { [weak self] note in
                let error = note.userInfo?[AVCaptureSessionErrorKey] as? Error
                self?.fail(error?.localizedDescription ?? "The camera stopped. Try again.")
            })
            observers.append(center.addObserver(
                forName: AVCaptureSession.wasInterruptedNotification, object: session, queue: nil
            ) { [weak self] _ in self?.fail("Camera interrupted. Try again when it is available.") })
            session.startRunning()
            if !session.isRunning { fail("Could not start the camera. Check that it is available.") }
        }
    }

    func stop() {
        lock.withLock { cancelled = true }
        Self.control.async { [self] in
            for token in observers { NotificationCenter.default.removeObserver(token) }
            observers.removeAll()
            output.setSampleBufferDelegate(nil, queue: nil)
            if session.isRunning { session.stopRunning() }
        }
    }

    private func configure() throws {
        #if os(iOS)
        let camera = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front)
        #else
        let camera = AVCaptureDevice.default(for: .video)
        #endif
        guard let camera else { throw CameraError("No compatible camera found.") }
        let input = try AVCaptureDeviceInput(device: camera)
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        guard session.canAddInput(input) else { throw CameraError("Cannot open this camera.") }
        session.addInput(input)
        if session.canSetSessionPreset(.vga640x480) {
            session.sessionPreset = .vga640x480
        } else if session.canSetSessionPreset(.medium) {
            session.sessionPreset = .medium
        } else {
            throw CameraError("This camera does not support a suitable resolution.")
        }

        guard session.canAddOutput(output) else { throw CameraError("No video output available.") }
        session.addOutput(output)
        output.alwaysDiscardsLateVideoFrames = true
        let formats = [kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
                       kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                       kCVPixelFormatType_32BGRA]
        guard let format = formats.first(where: { output.availableVideoPixelFormatTypes.contains($0) }),
              let connection = output.connection(with: .video) else {
            throw CameraError("This camera cannot supply compatible video frames.")
        }
        output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: format]
        if connection.isVideoMirroringSupported {
            connection.automaticallyAdjustsVideoMirroring = false
            connection.isVideoMirrored = false
        }
        #if os(iOS)
        // A portrait iPhone can have a portrait or landscape mounted sensor.
        // Physically rotate the pixels so Vision and the preview share one basis.
        let rotation = AVCaptureDevice.RotationCoordinator(device: camera, previewLayer: nil)
        let angle = rotation.videoRotationAngleForHorizonLevelCapture
        guard connection.isVideoRotationAngleSupported(angle) else {
            throw CameraError("Hold your iPhone upright and try again.")
        }
        connection.videoRotationAngle = angle
        #endif
        output.setSampleBufferDelegate(self, queue: samples)

        // Prefer a stable cadence. Keep the device default on fixed-rate webcams.
        let ranges = camera.activeFormat.videoSupportedFrameRateRanges
        if let fps = [30, 25].first(where: { fps in
            ranges.contains { $0.minFrameRate <= Double(fps) && $0.maxFrameRate >= Double(fps) }
        }) {
            try camera.lockForConfiguration()
            defer { camera.unlockForConfiguration() }
            let interval = CMTime(value: 1, timescale: CMTimeScale(fps))
            camera.activeVideoMinFrameDuration = interval
            camera.activeVideoMaxFrameDuration = interval
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        autoreleasepool {
            guard !lock.withLock({ cancelled }),
                  let pixels = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
            let time = CMSampleBufferGetPresentationTimeStamp(sampleBuffer).seconds
            let width = CVPixelBufferGetWidth(pixels)
            let height = CVPixelBufferGetHeight(pixels)
            guard time.isFinite, let bytes = Self.luminance(pixels, width, height) else {
                fail("The camera supplied an unreadable frame.")
                return
            }
            do {
                let handler = VNImageRequestHandler(cvPixelBuffer: pixels, orientation: .up, options: [:])
                try handler.perform([request])
            } catch {
                fail("Face tracking failed. \(error.localizedDescription)")
                return
            }

            let faces = request.results ?? []
            let size = CGSize(width: width, height: height)
            let anchors = faces.count == 1 ? Self.measure(faces[0], in: size) : nil
            let issue: String?
            if faces.isEmpty {
                issue = "Centre your face in the frame."
            } else if faces.count > 1 {
                issue = "Keep only one face in view."
            } else if anchors == nil {
                issue = "Move closer and face the camera in good light."
            } else {
                issue = nil
            }

            var preview: CGImage?
            if time - lastPreview >= 0.064 {
                let image = CIImage(cvPixelBuffer: pixels)
                preview = Self.context.createCGImage(image, from: image.extent)
                lastPreview = time
            }
            deliver(CameraFrame(time: time, luma: bytes, width: width, height: height,
                                anchors: anchors, issue: issue), preview)
        }
    }

    private static func luminance(_ pixels: CVPixelBuffer, _ width: Int, _ height: Int) -> [UInt8]? {
        guard CVPixelBufferLockBaseAddress(pixels, .readOnly) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(pixels, .readOnly) }
        let format = CVPixelBufferGetPixelFormatType(pixels)
        var result = [UInt8](repeating: 0, count: width * height)
        let success = result.withUnsafeMutableBytes { (target: UnsafeMutableRawBufferPointer) -> Bool in
            guard let base = target.baseAddress else { return false }
            var dst = vImage_Buffer(data: base, height: vImagePixelCount(height),
                                    width: vImagePixelCount(width), rowBytes: width)
            let flags = vImage_Flags(kvImageNoFlags)
            if format == kCVPixelFormatType_32BGRA {
                guard let source = CVPixelBufferGetBaseAddress(pixels) else { return false }
                var src = vImage_Buffer(data: source, height: dst.height, width: dst.width,
                                        rowBytes: CVPixelBufferGetBytesPerRow(pixels))
                // BT.601 coefficients in memory order B, G, R, A.
                return vImageMatrixMultiply_ARGB8888ToPlanar8(
                    &src, &dst, [114, 587, 299, 0], 1000, nil, 500, flags
                ) == kvImageNoError
            }
            guard CVPixelBufferGetPlaneCount(pixels) >= 1,
                  let source = CVPixelBufferGetBaseAddressOfPlane(pixels, 0) else { return false }
            var src = vImage_Buffer(data: source, height: dst.height, width: dst.width,
                                    rowBytes: CVPixelBufferGetBytesPerRowOfPlane(pixels, 0))
            if format == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange {
                return vImageTableLookUp_Planar8(&src, &dst, fullRange, flags) == kvImageNoError
            }
            guard format == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange else { return false }
            return vImageCopyBuffer(&src, &dst, 1, flags) == kvImageNoError
        }
        return success ? result : nil
    }

    private static let fullRange: [UInt8] = (0...255).map {
        UInt8(clamping: (($0 - 16) * 255 + 109) / 219)
    }

    private static func measure(_ face: VNFaceObservation, in size: CGSize) -> FaceAnchors? {
        guard let landmarks = face.landmarks else { return nil }
        func points(_ region: VNFaceLandmarkRegion2D?) -> [CGPoint] {
            (region?.pointsInImage(imageSize: size) ?? []).map {
                CGPoint(x: $0.x, y: size.height - $0.y)
            }
        }
        func centre(_ points: [CGPoint]) -> CGPoint? {
            guard !points.isEmpty else { return nil }
            let n = CGFloat(points.count)
            return CGPoint(x: points.reduce(0) { $0 + $1.x } / n,
                           y: points.reduce(0) { $0 + $1.y } / n)
        }
        guard let a = centre(points(landmarks.leftEye)),
              let b = centre(points(landmarks.rightEye)) else { return nil }
        let (left, right) = a.x < b.x ? (a, b) : (b, a)
        let distance = hypot(right.x - left.x, right.y - left.y)
        guard distance >= 30 else { return nil }

        // Use eye-aligned coordinates so head roll does not appear as opening
        // the mouth. Vision's nose outline reaches the centre of the nose base.
        let c = (right.x - left.x) / distance
        let s = (right.y - left.y) / distance
        func horizontal(_ p: CGPoint) -> CGFloat { c * p.x + s * p.y }
        func vertical(_ p: CGPoint) -> CGFloat { c * p.y - s * p.x }
        let lip = points(landmarks.outerLips)
        let xs = lip.map(horizontal)
        let ys = lip.map(vertical)
        let gap = points(landmarks.innerLips).map(vertical)
        guard let xmin = xs.min(), let xmax = xs.max(), xmax - xmin >= 8,
              let ymin = ys.min(), let ymax = ys.max(),
              let nose = points(landmarks.nose).max(by: { vertical($0) < vertical($1) })
        else { return nil }
        let x = (xmin + xmax) / 2, y = (ymin + ymax) / 2
        let mouth = CGPoint(x: c * x - s * y, y: s * x + c * y)
        let aperture = (gap.max() ?? 0) - (gap.min() ?? 0)
        return FaceAnchors(leftEye: left, rightEye: right, nose: nose, mouth: mouth,
                           mouthWidth: Double(xmax - xmin), aperture: Double(aperture))
    }
}

private struct CameraError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}
