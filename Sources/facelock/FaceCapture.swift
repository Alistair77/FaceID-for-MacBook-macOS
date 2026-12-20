import AVFoundation
import Vision

final class FaceCapture: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "facelock.camera")
    private var onSample: ((FrameSample) -> Void)?   // only touched on `queue`
    private var embedEvery = 1
    private var frameIndex = 0
    private var configured = false

    func configure() throws {
        guard !configured else { return }
        try Self.requireCameraAccess()
        // Built-in camera only: virtual cameras and Continuity Camera are other device types, so injected video is refused.
        guard let device = AVCaptureDevice.DiscoverySession(deviceTypes: [.builtInWideAngleCamera],
                                                            mediaType: .video, position: .unspecified).devices.first
        else { throw FaceLockError.noBuiltInCamera }
        let input = try AVCaptureDeviceInput(device: device)
        let output = AVCaptureVideoDataOutput()
        output.alwaysDiscardsLateVideoFrames = true
        // Plane 0 of this format is luminance, read directly for the flash check.
        output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange]
        output.setSampleBufferDelegate(self, queue: queue)
        if session.canSetSessionPreset(.vga640x480) { session.sessionPreset = .vga640x480 }
        guard session.canAddInput(input), session.canAddOutput(output) else { throw FaceLockError.cameraSetup }
        session.addInput(input)
        session.addOutput(output)
        configured = true
    }

    /// Streams analysed frames to `handler` on the camera queue until `stop()`. Blocks briefly while the camera starts.
    func start(embedEvery: Int, handler: @escaping (FrameSample) -> Void) {
        queue.sync { onSample = handler; self.embedEvery = max(1, embedEvery); frameIndex = 0 }
        session.startRunning()
    }

    func stop() {
        session.stopRunning()
        queue.sync { onSample = nil }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let handler = onSample, let pixels = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        frameIndex += 1
        var sample = Self.analyse(pixels, embed: frameIndex % embedEvery == 0)
        sample.time = hostTime()
        handler(sample)
    }

    private static func analyse(_ pixels: CVPixelBuffer, embed: Bool) -> FrameSample {
        let handler = VNImageRequestHandler(cvPixelBuffer: pixels, orientation: .up)
        let rects = VNDetectFaceRectanglesRequest()
        let w = CVPixelBufferGetWidth(pixels), h = CVPixelBufferGetHeight(pixels)
        let frameLuma = lumaStats(pixels, CGRect(x: 0, y: 0, width: w, height: h))?.mean
        guard (try? handler.perform([rects])) != nil else { return FrameSample(frameLuma: frameLuma) }
        let faces = rects.results ?? []
        var sample = FrameSample(faceCount: faces.count, frameLuma: frameLuma)
        guard faces.count == 1, let face = faces.first else { return sample }

        let quality = VNDetectFaceCaptureQualityRequest()
        quality.inputFaceObservations = faces
        try? handler.perform([quality])

        sample.yaw = face.yaw?.doubleValue
        sample.pitch = face.pitch?.doubleValue
        sample.quality = quality.results?.first?.faceCaptureQuality.map(Double.init)

        let f = VNImageRectForNormalizedRect(face.boundingBox, w, h)
        sample.faceCenter = lumaStats(pixels, CGRect(x: f.midX - f.width * 0.15, y: f.midY - f.height * 0.15,
                                                     width: f.width * 0.3, height: f.height * 0.3))?.mean
        let sideY = f.minY + f.height * 0.25, sideH = f.height * 0.35
        if let left = lumaStats(pixels, CGRect(x: f.minX + f.width * 0.04, y: sideY, width: f.width * 0.14, height: sideH))?.mean,
           let right = lumaStats(pixels, CGRect(x: f.maxX - f.width * 0.18, y: sideY, width: f.width * 0.14, height: sideH))?.mean {
            sample.faceSides = (left + right) / 2
        }
        sample.background = backgroundRect(face: f, width: w, height: h).flatMap { lumaStats(pixels, $0)?.mean }
        if embed, (sample.quality ?? 0) >= minQuality, abs(sample.yaw ?? 0) < 0.35 {
            sample.embedding = featurePrint(pixels, face: face.boundingBox)
        }
        return sample
    }

    private static func featurePrint(_ pixels: CVPixelBuffer, face box: CGRect) -> [Float]? {
        let request = VNGenerateImageFeaturePrintRequest()
        request.regionOfInterest = box.insetBy(dx: -box.width * 0.1, dy: -box.height * 0.1)
            .intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
        guard (try? VNImageRequestHandler(cvPixelBuffer: pixels, orientation: .up).perform([request])) != nil,
              let print = request.results?.first, print.elementType == .float else { return nil }
        return print.data.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
    }

    private static func requireCameraAccess() throws {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: return
        case .notDetermined:
            let done = DispatchSemaphore(value: 0)
            var granted = false
            AVCaptureDevice.requestAccess(for: .video) { granted = $0; done.signal() }
            done.wait()
            if !granted { throw FaceLockError.cameraDenied }
        default: throw FaceLockError.cameraDenied
        }
    }
}

func hostTime() -> Double { CMClockGetTime(CMClockGetHostTimeClock()).seconds }

/// A strip of room beside your head (upper part of the frame, away from your shoulders), or nil if your face fills the frame.
func backgroundRect(face f: CGRect, width: Int, height: Int) -> CGRect? {
    let W = CGFloat(width), H = CGFloat(height), strip = W * 0.12
    let leftWidth = min(strip, f.minX - f.width * 0.15)
    let rightStart = max(W - strip, f.maxX + f.width * 0.15)
    let x: CGFloat, width: CGFloat
    if leftWidth >= W - rightStart { (x, width) = (0, leftWidth) } else { (x, width) = (rightStart, W - rightStart) }
    return width > 8 ? CGRect(x: x, y: H * 0.4, width: width, height: H * 0.6) : nil
}

/// Mean and standard deviation of luminance inside `rect`, given in Vision image coordinates (origin bottom-left).
func lumaStats(_ pixels: CVPixelBuffer, _ rect: CGRect) -> (mean: Double, std: Double)? {
    guard !rect.isNull, CVPixelBufferGetPlaneCount(pixels) >= 1 else { return nil }
    CVPixelBufferLockBaseAddress(pixels, .readOnly)
    defer { CVPixelBufferUnlockBaseAddress(pixels, .readOnly) }
    guard let base = CVPixelBufferGetBaseAddressOfPlane(pixels, 0) else { return nil }
    let w = CVPixelBufferGetWidthOfPlane(pixels, 0), h = CVPixelBufferGetHeightOfPlane(pixels, 0)
    let rowBytes = CVPixelBufferGetBytesPerRowOfPlane(pixels, 0)
    let x0 = max(0, Int(rect.minX)), x1 = min(w, Int(rect.maxX))
    let y0 = max(0, h - Int(rect.maxY)), y1 = min(h, h - Int(rect.minY))   // flip to top-left rows
    guard x1 > x0, y1 > y0 else { return nil }
    let luma = base.assumingMemoryBound(to: UInt8.self)
    var sum = 0.0, sumSq = 0.0
    for y in y0..<y1 { for x in x0..<x1 { let v = Double(luma[y * rowBytes + x]); sum += v; sumSq += v * v } }
    let n = Double((x1 - x0) * (y1 - y0)), mean = sum / n
    return (mean, sqrt(max(0, sumSq / n - mean * mean)))
}
