import AppKit

// Draws the menu and the settings window to PNG from made-up devices, without
// touching audio or showing anything on screen:
//
//   ./test.sh render <directory>

@main
struct Render {
    static func main() {
        let directory = URL(fileURLWithPath: CommandLine.arguments[1])
        try! FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        _ = NSApplication.shared

        screenshot(to: directory.appendingPathComponent("screenshot.png"))

        for language in [Language.ptBR, .en] {
            L10n.language = language

            for (theme, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
                NSApp.appearance = NSAppearance(named: appearance)
                let name = "\(language.rawValue)-\(theme)"

                menu(scenes(), to: directory.appendingPathComponent("menu-\(name).png"))
                menu(quickScenes(), to: directory.appendingPathComponent("quick-\(name).png"), pointedAt: true)
                icons(to: directory.appendingPathComponent("icons-\(name).png"))

                let settings = SettingsController(SettingsActions(state: { headsetState() }))
                save(settings.window.contentView!, to: directory.appendingPathComponent("settings-\(name).png"))
                let taken = SettingsController(SettingsActions(state: { headsetState() }, isShortcutTaken: { true }))
                save(taken.window.contentView!, to: directory.appendingPathComponent("settings-taken-\(name).png"))
                notices(to: directory.appendingPathComponent("notice-\(name).png"))
            }
        }
    }

    static let devices = [
        AudioDevice(id: 1, uid: "BuiltInMicrophoneDevice", name: "Microfone (MacBook Pro)",
                    transport: 0x626c_746e),
        AudioDevice(id: 2, uid: "AA:input", name: "AirPods Pro de Uma Pessoa com um Nome Bem Comprido",
                    transport: 0x626c_7565),
        AudioDevice(id: 3, uid: "BB:input", name: "soundcore Space Q45", transport: 0x626c_7565),
    ]

    static func headsetState() -> State {
        let mics = devices.map(\.mic)
        var state = State(mics: mics, currentMicUID: "BuiltInMicrophoneDevice", now: Date())
        state.output = Output(uid: "BB:output", name: "soundcore Space Q45", transport: .bluetooth)
        state.reserve = [DeviceRef(mics[0]), DeviceRef(uid: "fifine", name: "fifine Microphone")]
        state.blocked = [DeviceRef(mics[2])]
        state.rules = [Rule(output: DeviceRef(state.output!), mic: DeviceRef(mics[0]))]

        return state
    }

    static func scenes() -> [MenuModel] {
        var speakers = headsetState()
        speakers.output = Output(uid: "BuiltInSpeakerDevice", name: "Alto-falantes", transport: .builtIn,
                                 isInternalSpeaker: true)

        var unplugged = headsetState()
        unplugged.isPaused = true
        unplugged.rules = [Rule(output: DeviceRef(unplugged.output!),
                                mic: DeviceRef(uid: "fifine", name: "fifine Microphone"))]

        return [
            MenuModel(state: headsetState(), devices: devices, shortcut: HotKey.standard.display, volume: 0.6),
            MenuModel(state: speakers, devices: devices),
            MenuModel(state: unplugged, devices: devices, isOriginalRunning: true),
        ]
    }

    /// The quick-switch row under the pointer: going, coming back after a timed
    /// choice, and with nowhere to go.
    static func quickScenes() -> [MenuModel] {
        var away = headsetState()
        away.quickSwitch()
        away.currentMicUID = away.override?.mic.uid

        var timed = headsetState()
        timed.override = Override(kind: .until(timed.now + 42 * 60), mic: DeviceRef(devices[1].mic),
                                  outputUID: nil)
        timed.currentMicUID = "AA:input"

        var alone = headsetState()
        alone.output = Output(uid: "BuiltInSpeakerDevice", name: "Alto-falantes", transport: .builtIn,
                              isInternalSpeaker: true)
        alone.mics = [devices[0].mic]

        return [
            MenuModel(state: headsetState(), devices: devices, shortcut: HotKey.standard.display),
            MenuModel(state: away, devices: devices, shortcut: HotKey.standard.display),
            MenuModel(state: timed, devices: devices, volume: 1),
            MenuModel(state: alone, devices: [devices[0]], shortcut: HotKey.standard.display),
        ]
    }

    static func icons(to url: URL) {
        var paused = headsetState()
        paused.isPaused = true
        var missing = headsetState()
        missing.mics = []
        var passing = headsetState()
        passing.quickSwitch()

        let sheet = Backdrop(frame: NSRect(x: 0, y: 0, width: 160, height: 32))

        for (index, state) in [headsetState(), paused, missing, passing].enumerated() {
            let view = NSImageView(frame: NSRect(x: 8 + CGFloat(index) * 40, y: 4, width: 28, height: 24))
            view.image = statusImage(state, sound: nil, showsQuality: true)
            view.contentTintColor = .labelColor
            sheet.addSubview(view)
        }

        save(sheet, to: url)
    }

    /// The picture in the README: the menu in pt-BR, light and dark, with
    /// made-up devices.
    static func screenshot(to url: URL) {
        let devices = [
            AudioDevice(id: 1, uid: "BuiltInMicrophoneDevice", name: "Microfone (MacBook Pro)",
                        transport: 0x626c_746e),
            AudioDevice(id: 2, uid: "AA:input", name: "Fone Bluetooth", transport: 0x626c_7565),
            AudioDevice(id: 3, uid: "usb", name: "Microfone USB", transport: 0x7573_6220),
        ]
        let mics = devices.map(\.mic)
        var state = State(mics: mics, currentMicUID: mics[0].uid, now: Date())
        state.output = Output(uid: "AA:output", name: "Fone Bluetooth", transport: .bluetooth)
        state.reserve = [DeviceRef(mics[0])]
        state.rules = [Rule(output: DeviceRef(state.output!), mic: DeviceRef(mics[0]))]

        let model = MenuModel(state: state, devices: devices, shortcut: HotKey.standard.display, volume: 0.7)
        L10n.language = .ptBR

        let images = [NSAppearance.Name.aqua, .darkAqua].map { appearance -> NSImage in
            NSApp.appearance = NSAppearance(named: appearance)
            let part = url.deletingLastPathComponent().appendingPathComponent("screenshot-part.png")
            menu([model], to: part)
            let image = NSImage(data: try! Data(contentsOf: part))!
            try! FileManager.default.removeItem(at: part)

            return image
        }

        let width = images.map(\.size.width).reduce(0, +)
        let height = images.map(\.size.height).max() ?? 0
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(width * 2),
                                      pixelsHigh: Int(height * 2), bitsPerSample: 8, samplesPerPixel: 4,
                                      hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                      bytesPerRow: 0, bitsPerPixel: 0)!
        bitmap.size = NSSize(width: width, height: height)

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        var x: CGFloat = 0

        for image in images {
            image.draw(in: NSRect(x: x, y: 0, width: image.size.width, height: image.size.height))
            x += image.size.width
        }

        NSGraphicsContext.restoreGraphicsState()
        try! bitmap.representation(using: .png, properties: [:])!.write(to: url)
        print(url.path)
    }

    static func notices(to url: URL) {
        let long = "AirPods Pro de Uma Pessoa com um Nome Bem Comprido"
        let texts = [
            L10n.notice("MacBook", .rule(outputName: "Soundcore")),
            L10n.notice(long, .rule(outputName: "soundcore Space Q45 de Outra Pessoa")),
            L10n.noOtherMic,
            L10n.standDownNotice,
            L10n.originalRunningNotice,
        ]
        let views = texts.map(Notice.view)
        let height = views.reduce(12) { $0 + $1.frame.height + 12 }
        let sheet = Backdrop(frame: NSRect(x: 0, y: 0, width: 380, height: height))
        var y = height

        for view in views {
            y -= view.frame.height + 12
            // The glass itself is composited by the window server and cannot
            // be captured offscreen, so a plain shape stands in for it.
            let slot = Backdrop(frame: NSRect(x: (380 - view.frame.width) / 2, y: y,
                                              width: view.frame.width, height: view.frame.height))
            slot.isSheet = true

            if #available(macOS 26.0, *), let glass = view as? NSGlassEffectView, let content = glass.contentView {
                glass.contentView = nil
                content.translatesAutoresizingMaskIntoConstraints = true
                content.frame = slot.bounds
                slot.addSubview(content)
            } else {
                slot.addSubview(view)
            }

            sheet.addSubview(slot)
        }

        save(sheet, to: url)
    }

    /// Stacks each scene's rows as the menu would, side by side.
    static func menu(_ models: [MenuModel], to url: URL, pointedAt: Bool = false) {
        // A released item takes its view with it, so hold them until saved.
        var alive: [NSMenuItem] = []
        defer { withExtendedLifetime(alive) {} }

        let columns = models.map { model -> NSView in
            let items = menuItems(model, MenuActions())
            alive += items
            let width = items.compactMap { $0.view?.frame.width }.max() ?? 0
            let heights = items.map { $0.view?.frame.height ?? 11 }
            let column = Backdrop(frame: NSRect(x: 0, y: 0, width: width,
                                                height: heights.reduce(12, +)))
            var y = column.frame.height - 6

            for (item, height) in zip(items, heights) {
                y -= height
                let view = item.view ?? Separator(frame: NSRect(x: 0, y: 0, width: width, height: height))
                (view as? QuickSwitchRowView)?.looksPointedAt = pointedAt
                let slot = NSView(frame: NSRect(x: 0, y: y, width: width, height: height))
                slot.addSubview(view)
                column.addSubview(slot)
            }

            return column
        }

        let height = columns.map(\.frame.height).max() ?? 0
        let width = columns.map(\.frame.width).reduce(12) { $0 + $1 + 12 }
        let sheet = Backdrop(frame: NSRect(x: 0, y: 0, width: width, height: height + 24))
        sheet.isSheet = true
        var x: CGFloat = 12

        for column in columns {
            column.setFrameOrigin(NSPoint(x: x, y: height + 12 - column.frame.height))
            sheet.addSubview(column)
            x += column.frame.width + 12
        }

        save(sheet, to: url)
    }

    static func save(_ view: NSView, to url: URL) {
        // An unshown window gives the views a backing store and an appearance.
        if view.window == nil {
            let window = NSWindow(contentRect: view.frame, styleMask: .borderless, backing: .buffered,
                                  defer: false)
            window.contentView = view
        }

        view.window?.backgroundColor = .windowBackgroundColor
        view.layoutSubtreeIfNeeded()

        let size = view.bounds.size
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2),
                                      pixelsHigh: Int(size.height * 2), bitsPerSample: 8, samplesPerPixel: 4,
                                      hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                      bytesPerRow: 0, bitsPerPixel: 0)!
        bitmap.size = size

        NSApp.appearance?.performAsCurrentDrawingAppearance {
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
            NSColor.windowBackgroundColor.setFill()
            NSRect(origin: .zero, size: size).fill()
            NSGraphicsContext.restoreGraphicsState()

            view.cacheDisplay(in: view.bounds, to: bitmap)
        }

        try! bitmap.representation(using: .png, properties: [:])!.write(to: url)
        print(url.path)
    }
}

final class Backdrop: NSView {
    var isSheet = false

    override func draw(_ dirtyRect: NSRect) {
        (isSheet ? NSColor.underPageBackgroundColor : NSColor.windowBackgroundColor).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 10, yRadius: 10).fill()
    }
}

final class Separator: NSView {
    override func draw(_ dirtyRect: NSRect) {
        NSColor.separatorColor.setFill()
        NSRect(x: 14, y: bounds.midY, width: bounds.width - 28, height: 1).fill()
    }
}
