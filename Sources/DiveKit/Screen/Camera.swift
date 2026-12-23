import AVFoundation
import CoreImage
import Foundation

/// One still from the Mac's camera, sharp enough to read a drawing held up to it. The camera runs
/// for about a second (exposure and focus settle), then stops; it can be shared with another app
/// showing the same camera (HoloCam, Photo Booth).
public enum Camera {
    public enum CameraError: Error, LocalizedError {
        case denied, noCamera, noFrame
        public var errorDescription: String? {
            switch self {
            case .denied: return "Hover may not use the camera (System Settings › Privacy & Security › Camera)."
            case .noCamera: return "No camera found."
            case .noFrame: return "The camera gave no picture."
            }
        }
    }

    public static func snapshot(maxWidth: Int = 1600, settle: TimeInterval = 0.9) async throws -> Data {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: break
        case .notDetermined: guard await AVCaptureDevice.requestAccess(for: .video) else { throw CameraError.denied }
        default: throw CameraError.denied
        }
        guard let device = AVCaptureDevice.default(for: .video) else { throw CameraError.noCamera }
        let grabber = FrameGrabber()
        let session = AVCaptureSession()
        session.sessionPreset = .high
        let input = try AVCaptureDeviceInput(device: device)
        guard session.canAddInput(input) else { throw CameraError.noCamera }
        session.addInput(input)
        let output = AVCaptureVideoDataOutput()
        output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        output.setSampleBufferDelegate(grabber, queue: grabber.queue)
        guard session.canAddOutput(output) else { throw CameraError.noFrame }
        session.addOutput(output)
        session.startRunning()
        defer { session.stopRunning() }
        try await Task.sleep(nanoseconds: UInt64(settle * 1e9))
        for _ in 0..<20 where grabber.latest() == nil { try await Task.sleep(nanoseconds: 50_000_000) }
        guard let buffer = grabber.latest() else { throw CameraError.noFrame }
        let ci = CIImage(cvPixelBuffer: buffer)
        let scale = min(1, Double(maxWidth) / ci.extent.width)
        let scaled = ci.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        guard let cg = CIContext().createCGImage(scaled, from: scaled.extent), let jpeg = ScreenCapture.encodeJPEG(cg) else {
            throw CameraError.noFrame
        }
        return jpeg
    }

    private final class FrameGrabber: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
        let queue = DispatchQueue(label: "hover.camera")
        private let lock = NSLock()
        private var buffer: CVPixelBuffer?
        func latest() -> CVPixelBuffer? { lock.withLock { buffer } }
        func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
            guard let b = sampleBuffer.imageBuffer else { return }
            lock.withLock { buffer = b }
        }
    }
}
