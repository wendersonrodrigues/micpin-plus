import AVFoundation

/// Plays the mic back through the headset so you can hear yourself. This is the
/// only place where the app opens a microphone: only while the test is on, and
/// nothing is recorded or kept.
final class MicTest {
    let micUID: String
    let outputUID: String

    private let session = AVCaptureSession()
    private let preview = AVCaptureAudioPreviewOutput()
    // Starting and stopping block, and must not overlap.
    private static let queue = DispatchQueue(label: "io.github.wendersonrodrigues.micpinplus.test")

    private var timer: Timer?
    private var meter = LevelMeter()
    private var failure: NSObjectProtocol?

    static var isUndecided: Bool { AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined }
    static var isAllowed: Bool { AVCaptureDevice.authorizationStatus(for: .audio) == .authorized }

    static func requestPermission(_ done: @escaping (Bool) -> Void) {
        AVCaptureDevice.requestAccess(for: .audio) { isAllowed in
            DispatchQueue.main.async { done(isAllowed) }
        }
    }

    /// nil when the mic cannot be opened. AVFoundation names audio devices by
    /// their CoreAudio UID.
    init?(micUID: String, outputUID: String, feed: LevelFeed, failed: @escaping () -> Void) {
        self.micUID = micUID
        self.outputUID = outputUID

        guard let device = AVCaptureDevice(uniqueID: micUID),
              let input = try? AVCaptureDeviceInput(device: device),
              session.canAddInput(input), session.canAddOutput(preview) else {
            return nil
        }

        session.addInput(input)
        session.addOutput(preview)
        preview.outputDeviceUniqueID = outputUID
        preview.volume = 1

        failure = NotificationCenter.default.addObserver(
            forName: AVCaptureSession.runtimeErrorNotification, object: session, queue: .main
        ) { _ in failed() }

        Self.queue.async { [session] in session.startRunning() }

        // .common, or it would stand still while the menu is open.
        let timer = Timer(timeInterval: 1 / 15, repeats: true) { [weak self] _ in self?.read(into: feed) }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        failure.map(NotificationCenter.default.removeObserver)
        failure = nil
        Self.queue.async { [session] in session.stopRunning() }
    }

    deinit {
        stop()
    }

    private func read(into feed: LevelFeed) {
        let channels = preview.connections.flatMap(\.audioChannels)

        guard let average = channels.map(\.averagePowerLevel).max(),
              let peak = channels.map(\.peakHoldLevel).max() else {
            return
        }

        meter.observe(average: Double(average), peak: Double(peak), at: Date())
        feed.meter = meter
    }
}

/// Carries the level from the test to whichever view is showing it.
final class LevelFeed {
    var changed: (() -> Void)?
    var meter = LevelMeter() {
        didSet { changed?() }
    }
}
