import CoreBluetooth
import IOBluetooth

// A real disconnect and reconnect of one headset: the only thing that gets it
// out of a stuck call mode. Nothing here runs unless the user asks for it, so
// no permission is requested before that.
//
// IOBluetooth belongs to the main thread, and closeConnection() is synchronous
// and can take many seconds. So that one call is made by a short-lived copy of
// the app, on its own main thread. Here every wait is a notification or a
// delayed block, never a blocked thread.

final class HeadsetLink: NSObject, CBCentralManagerDelegate {
    static let dropArgument = "--drop-link"

    // Measured: the link can take over 20 s to go down after being asked.
    private static let dropTimeout: TimeInterval = 30
    private static let timeout: TimeInterval = 60
    /// The headset is not ready to be called back the instant it lets go.
    private static let pause: TimeInterval = 2

    private enum Stage {
        case idle, closing, pausing, opening
    }

    private var stage = Stage.idle
    private var device: IOBluetoothDevice?
    private var notification: IOBluetoothUserNotification?
    private var helper: Process?
    private var completion: ((Bool) -> Void)?
    private var timers: [DispatchWorkItem] = []
    private var asker: CBCentralManager?

    static var isAllowed: Bool { CBManager.authorization == .allowedAlways }

    static var isDenied: Bool {
        [.denied, .restricted].contains(CBManager.authorization)
    }

    var isBusy: Bool { stage != .idle }

    /// Makes macOS ask, if it has not yet. Done when the option is turned on, so
    /// that the click that needs it finds the question already answered.
    func requestPermission() {
        if CBManager.authorization == .notDetermined {
            asker = CBCentralManager(delegate: self, queue: .main,
                                     options: [CBCentralManagerOptionShowPowerAlertKey: false])
        }
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        if CBManager.authorization != .notDetermined {
            asker = nil
        }
    }

    /// The helper's whole job. false when the address is not one or the
    /// request was refused.
    static func dropLink(_ address: String) -> Bool {
        // It must not outlive a hung call, even if the app has gone.
        alarm(UInt32(timeout))

        guard bluetoothAddress(in: address) == address,
              let device: IOBluetoothDevice = IOBluetoothDevice(addressString: address) else {
            return false
        }

        return device.closeConnection() == kIOReturnSuccess
    }

    /// `completion` is called on the main thread, once. A request made while
    /// another is running is ignored.
    func reconnect(outputUID: String, completion: @escaping (Bool) -> Void) {
        guard !isBusy else {
            return
        }

        guard Self.isAllowed,
              let address = bluetoothAddress(in: outputUID) else {
            completion(false)
            return
        }

        let found: IOBluetoothDevice? = IOBluetoothDevice(addressString: address)

        guard let found else {
            completion(false)
            return
        }

        device = found
        self.completion = completion
        stage = .closing

        // Past the drop, being connected is what counts, however it happened.
        after(Self.timeout) { link in
            link.finish(link.stage != .closing && link.device?.isConnected() == true)
        }

        guard found.isConnected() else {
            dropped()
            return
        }

        notification = found.register(forDisconnectNotification: self,
                                      selector: #selector(deviceDisconnected(_:device:)))
        askToDrop(address)

        // A link that never went down was not reconnected, connected or not.
        after(Self.dropTimeout) { link in
            guard link.stage == .closing else {
                return
            }

            if link.device?.isConnected() == false {
                link.dropped()
            } else {
                link.finish(false)
            }
        }
    }

    /// A second chance to see the drop, should the notification not come.
    func devicesChanged() {
        if stage == .closing, device?.isConnected() == false {
            dropped()
        }
    }

    private func askToDrop(_ address: String) {
        let process = Process()
        process.executableURL = Bundle.main.executableURL
        process.arguments = [Self.dropArgument, address]
        process.terminationHandler = { [weak self] _ in
            DispatchQueue.main.async { self?.devicesChanged() }
        }

        do {
            try process.run()
            helper = process
        } catch {
            NSLog("MicPinPlus: could not start the disconnect helper: \(error.localizedDescription)")
            finish(false)
        }
    }

    @objc private func deviceDisconnected(_ notification: IOBluetoothUserNotification,
                                          device: IOBluetoothDevice) {
        DispatchQueue.main.async { [weak self] in self?.dropped() }
    }

    private func dropped() {
        guard stage == .closing else {
            return
        }

        stage = .pausing
        notification?.unregister()
        notification = nil
        after(Self.pause) { $0.open() }
    }

    private func open() {
        guard stage == .pausing, let device else {
            return
        }

        // The headset may have come back by itself.
        guard !device.isConnected() else {
            finish(true)
            return
        }

        stage = .opening

        // With a target the call returns at once and answers later. An error
        // that only says the connection exists is no failure.
        if device.openConnection(self) != kIOReturnSuccess {
            finish(device.isConnected())
        }
    }

    // The selector IOBluetooth calls on the target of openConnection(_:).
    @objc func connectionComplete(_ device: IOBluetoothDevice!, status: IOReturn) {
        let address = device?.addressString

        DispatchQueue.main.async { [weak self] in
            // A late answer to an attempt already given up on is ignored.
            guard let self, self.stage == .opening, address == self.device?.addressString else {
                return
            }

            self.finish(status == kIOReturnSuccess || self.device?.isConnected() == true)
        }
    }

    private func after(_ delay: TimeInterval, _ body: @escaping (HeadsetLink) -> Void) {
        let work = DispatchWorkItem { [weak self] in
            if let self {
                body(self)
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
        timers.append(work)
    }

    private func finish(_ succeeded: Bool) {
        guard isBusy else {
            return
        }

        stage = .idle
        timers.forEach { $0.cancel() }
        timers = []
        notification?.unregister()
        notification = nil
        device = nil

        if helper?.isRunning == true {
            helper?.terminate()
        }

        helper = nil

        let done = completion
        completion = nil
        done?(succeeded)
    }
}
