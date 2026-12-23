import AVFoundation

/// Captures 16 kHz mono speech from one microphone into memory. Nothing is written to disk.
final class Recorder: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate {
    static let rate = 16_000.0
    private let session = AVCaptureSession()
    private let output = AVCaptureAudioDataOutput()
    private let queue = DispatchQueue(label: "talky.audio", qos: .userInteractive)
    private let lock = NSLock()
    private var samples: [Float] = []
    private var power: Float = -160
    private var factor: Float = 1
    /// Amplification in decibels, applied to the audio as it arrives.
    var gain: Double {
        get { 20 * log10(Double(lock.withLock { factor })) }
        set { lock.withLock { factor = Float(pow(10, newValue / 20)) } }
    }
    private var observers: [NSObjectProtocol] = []
    private let started = Date()
    var duration: TimeInterval { -started.timeIntervalSinceNow }
    /// Loudness of the latest audio in decibels, from -160 to 0.
    var level: Float { lock.withLock { power } }
    /// Called on the main queue when the microphone disappears mid-recording.
    var lost: () -> Void = {}

    static var devices: [AVCaptureDevice] {
        AVCaptureDevice.DiscoverySession(deviceTypes: [.microphone, .external], mediaType: .audio, position: .unspecified).devices
    }

    /// The chosen microphone, or the system default if none is chosen or it is unplugged.
    static func device(_ id: String) -> AVCaptureDevice? {
        devices.first { $0.uniqueID == id } ?? .default(for: .audio)
    }

    init(device id: String, gain: Double = 0) throws {
        super.init()
        self.gain = gain
        guard let device = Self.device(id) else { throw Failure("Kein Mikrofon gefunden") }
        let input = try AVCaptureDeviceInput(device: device)
        output.audioSettings = [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: Self.rate, AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false,
        ]
        output.setSampleBufferDelegate(self, queue: queue)
        guard session.canAddInput(input), session.canAddOutput(output) else { throw Failure("Mikrofon nicht verfügbar") }
        session.addInput(input)
        session.addOutput(output)
        let center = NotificationCenter.default
        observers = [(AVCaptureSession.runtimeErrorNotification, session), (AVCaptureDevice.wasDisconnectedNotification, device)].map { name, object in
            center.addObserver(forName: name, object: object, queue: .main) { [weak self] _ in self?.lost() }
        }
        queue.async { self.session.startRunning() }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput buffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let block = CMSampleBufferGetDataBuffer(buffer),
              let format = CMSampleBufferGetFormatDescription(buffer).flatMap(CMAudioFormatDescriptionGetStreamBasicDescription)?.pointee,
              format.mSampleRate == Self.rate, format.mChannelsPerFrame == 1, format.mFormatFlags & kAudioFormatFlagIsFloat != 0 else { return }
        var chunk = [Float](repeating: 0, count: CMBlockBufferGetDataLength(block) / MemoryLayout<Float>.size)
        guard !chunk.isEmpty, CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: chunk.count * MemoryLayout<Float>.size, destination: &chunk) == kCMBlockBufferNoErr else { return }
        let factor = lock.withLock { self.factor }
        if factor != 1 { chunk = chunk.map { max(-1, min(1, $0 * factor)) } }
        let mean = chunk.reduce(0) { $0 + $1 * $1 } / Float(chunk.count)
        lock.withLock {
            samples += chunk
            power = 10 * log10(max(mean, 1e-16))
        }
    }

    /// Ends the capture and hands over everything recorded, on the main queue.
    func stop(_ done: @escaping ([Float]) -> Void = { _ in }) {
        observers.forEach(NotificationCenter.default.removeObserver)
        queue.async {
            self.session.stopRunning()
            let all = self.lock.withLock { self.samples }
            DispatchQueue.main.async { done(all) }
        }
    }
}
