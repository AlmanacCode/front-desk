// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Core
import CoreGraphics
import DeskDisplay
import Dispatch
import Foundation
import Wire

/// Makes one desk display, parks it at a corner of the person's displays, and holds it while the
/// person's arrangement stays exactly as it was. Anything else ends the process, and with it the
/// display: a display the person did not ask for must never change their screens.
@MainActor
final class DisplayHold {
    private let slot: Int
    private var display: FDVirtualDisplay?
    /// The display's own callbacks run here, never on the main thread, which waits for the display.
    private let queue = DispatchQueue(label: "agent desk display")
    private var ends: [any DispatchSourceProtocol] = []

    init(slot: Int) {
        self.slot = slot
    }

    func run() async -> Never {
        watchForTheEnd()
        guard FDVirtualDisplay.isAvailable() else { Self.finish(.unavailable) }
        let before = Displays.person()
        guard !before.isEmpty else { Self.finish(.notCreated) }
        let started = ContinuousClock.now
        Log.desk.notice("Desk holder \(self.slot, privacy: .public): making the display")
        guard
            let made = FDVirtualDisplay(
                name: DeskPlan.name(slot: slot), vendor: DeskPlan.vendor, product: DeskPlan.product,
                serial: UInt32(slot + 1), width: UInt32(DeskPlan.width), height: UInt32(DeskPlan.height),
                hiDPI: true, queue: queue)
        else { Self.finish(.notCreated) }
        display = made
        let id = made.displayID
        Log.desk.notice(
            """
            Desk holder \(self.slot, privacy: .public): display \(id, privacy: .public) made in \
            \(DeskTiming.milliseconds(.now - started), privacy: .public) ms
            """)
        while !Displays.active().contains(id) {
            guard ContinuousClock.now - started < DeskTiming.appear else { Self.finish(.notCreated) }
            await Self.pause(DeskTiming.poll)
        }
        let appeared = ContinuousClock.now - started
        Log.desk.notice(
            "Desk holder \(self.slot, privacy: .public): active in \(DeskTiming.milliseconds(appeared), privacy: .public) ms"
        )
        await Self.pause(DeskTiming.settle)
        guard Displays.person() == before, CGDisplayMirrorsDisplay(id) == kCGNullDirectDisplay else {
            Self.finish(.personDisplaysChanged)
        }
        let frame = await park(id, person: before)
        Self.report(
            .ready(
                display: id, frame: DeskFrame(x: frame.x, y: frame.y, width: frame.width, height: frame.height),
                scale: Displays.scale(id), milliseconds: DeskTiming.milliseconds(appeared)))
        while true {
            await Self.pause(DeskTiming.watch)
            if Displays.person() != before { Self.finish(.personDisplaysChanged) }
            if Displays.frame(id) != frame || CGDisplayMirrorsDisplay(id) != kCGNullDirectDisplay {
                Self.finish(.notParked)
            }
        }
    }

    /// Moves the display to its slot for this session of the app only: macOS forgets the move
    /// when the process exits, so nothing of it stays in the person's stored arrangement.
    private func park(_ id: CGDirectDisplayID, person: [DisplayState]) async -> Rect {
        guard
            let origin = DeskPlan.origin(
                slot: slot, width: DeskPlan.width, height: DeskPlan.height, person: person.map(\.frame))
        else { Self.finish(.notParked) }
        var configuration: CGDisplayConfigRef?
        guard CGBeginDisplayConfiguration(&configuration) == .success else { Self.finish(.notParked) }
        CGConfigureDisplayOrigin(configuration, id, Int32(origin.x), Int32(origin.y))
        let asked = ContinuousClock.now
        guard CGCompleteDisplayConfiguration(configuration, .forAppOnly) == .success else { Self.finish(.notParked) }
        Log.desk.notice(
            """
            Desk holder \(self.slot, privacy: .public): parking answered in \
            \(DeskTiming.milliseconds(.now - asked), privacy: .public) ms
            """)
        await Self.pause(DeskTiming.settle)
        let frame = Displays.frame(id)
        let wanted: DeskPlan.Contact = slot == 0 ? .corner : .apart
        guard frame.x == origin.x, frame.y == origin.y,
            DeskPlan.contact(frame, person: person.map(\.frame)) == wanted
        else { Self.finish(.notParked) }
        guard Displays.person() == person else { Self.finish(.personDisplaysChanged) }
        return frame
    }

    /// The host closes the holder's input when it lets the desk go, and a host that crashes closes
    /// it too. A signal or the host's exit end it the same way.
    private func watchForTheEnd() {
        Thread.detachNewThread {
            while !FileHandle.standardInput.availableData.isEmpty {}
            Self.finish(.asked)
        }
        signal(SIGTERM, SIG_IGN)
        let terminate = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .global())
        terminate.setEventHandler { Self.finish(.asked) }
        terminate.resume()
        let parent = DispatchSource.makeProcessSource(identifier: getppid(), eventMask: .exit, queue: .global())
        parent.setEventHandler { Self.finish(.asked) }
        parent.resume()
        ends = [terminate, parent]
    }

    private static func pause(_ duration: Duration) async {
        do {
            try await Task.sleep(for: duration)
        } catch {
            return
        }
    }

    /// Says why, then exits; the display goes with the process.
    nonisolated static func finish(_ reason: DeskRelease) -> Never {
        Log.desk.notice("Desk holder letting its display go: \(reason.rawValue, privacy: .public)")
        report(.releasing(reason: reason))
        exit(0)
    }

    nonisolated static func report(_ report: DeskReport) {
        do {
            var line = try JSONEncoder().encode(report)
            line.append(UInt8(ascii: "\n"))
            FileHandle.standardOutput.write(line)
        } catch {
            exit(1)
        }
    }
}
