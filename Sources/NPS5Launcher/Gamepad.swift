// Controller navigation (GameController): d-pad / left stick move the selection with key-repeat timing, A / Cross plays, B / Circle closes the
// detail panel, Y / Triangle opens it, Menu refreshes. Buttons by position, as nxnative's front_mac.m maps them. Only while the launcher is the
// active app, so a game started from it never moves the library behind it.
import AppKit
import GameController

@MainActor
final class Gamepad {
    private weak var model: LibraryModel?
    private var dir: (Int, Int) = (0, 0)
    private var repeatTimer: Timer?
    private var observers: [NSObjectProtocol] = []

    init(model: LibraryModel) {
        self.model = model
        GCController.shouldMonitorBackgroundEvents = false
        let nc = NotificationCenter.default
        observers.append(nc.addObserver(forName: .GCControllerDidConnect, object: nil, queue: .main) { [weak self] n in
            guard let c = n.object as? GCController else { return }
            MainActor.assumeIsolated { self?.attach(c) }
        })
        GCController.controllers().forEach(attach)
        GCController.startWirelessControllerDiscovery {}
    }

    private func attach(_ c: GCController) {
        guard let g = c.extendedGamepad else { return }
        Log.write("controller: \(c.vendorName ?? "?") connected")
        g.buttonA.pressedChangedHandler = { [weak self] _, _, down in if down { MainActor.assumeIsolated { self?.press { $0.launchSheet != nil ? $0.confirmLaunch() : $0.playSelected() } } } }
        g.buttonB.pressedChangedHandler = { [weak self] _, _, down in if down { MainActor.assumeIsolated { self?.press { if $0.launchSheet != nil { $0.cancelLaunch() } else { $0.showDetail = false } } } } }
        g.buttonY.pressedChangedHandler = { [weak self] _, _, down in if down { MainActor.assumeIsolated { self?.press { $0.showDetail = true } } } }
        g.leftShoulder.pressedChangedHandler = { [weak self] _, _, down in if down { MainActor.assumeIsolated { self?.press { $0.launchSheet?.draft.bumpPercent(-5) } } } }
        g.rightShoulder.pressedChangedHandler = { [weak self] _, _, down in if down { MainActor.assumeIsolated { self?.press { $0.launchSheet?.draft.bumpPercent(5) } } } }
        g.buttonX.pressedChangedHandler = { [weak self] _, _, down in if down { MainActor.assumeIsolated { self?.press { if $0.launchSheet == nil { $0.playSelected(ask: true) } } } } }
        g.buttonMenu.pressedChangedHandler = { [weak self] _, _, down in if down { MainActor.assumeIsolated { self?.press { $0.refresh() } } } }
        g.dpad.valueChangedHandler = { [weak self] _, x, y in MainActor.assumeIsolated { self?.stick(x, y) } }
        g.leftThumbstick.valueChangedHandler = { [weak self] _, x, y in MainActor.assumeIsolated { self?.stick(x, y) } }
    }

    private func press(_ f: (LibraryModel) -> Void) {
        guard NSApp.isActive, let m = model else { return }
        f(m)
    }

    private func stick(_ x: Float, _ y: Float) {
        let t: Float = 0.5
        let d = (abs(x) > abs(y) ? (x > t ? 1 : x < -t ? -1 : 0) : 0, abs(y) >= abs(x) ? (y > t ? -1 : y < -t ? 1 : 0) : 0)
        guard d != dir else { return }
        dir = d
        repeatTimer?.invalidate(); repeatTimer = nil
        guard d != (0, 0) else { return }
        step()
        repeatTimer = Timer.scheduledTimer(withTimeInterval: 0.35, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.step()
                self?.repeatTimer = Timer.scheduledTimer(withTimeInterval: 0.12, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.step() } }
            }
        }
    }
    private func step() {
        press { [dir] m in
            if m.launchSheet != nil {   // the sheet is open: left/right pick the display, up/down flip full screen / window
                if dir.0 != 0 { m.launchSheet?.draft.cycleDisplay(dir.0) } else if dir.1 != 0 { m.launchSheet?.draft.toggleMode() }
            } else { m.move(dx: dir.0, dy: dir.1) }
        }
    }
}
