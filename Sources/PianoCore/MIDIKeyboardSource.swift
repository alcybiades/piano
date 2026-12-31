#if canImport(CoreMIDI)
import CoreMIDI
import Foundation

/// Listens to every MIDI input on this Mac, and follows keyboards as they are plugged in and unplugged.
/// Create and start it on the main thread: CoreMIDI reports device changes on the run loop that made the first client.
public final class MIDIKeyboardSource: @unchecked Sendable {
    public struct Device: Identifiable, Equatable, Sendable {
        public let id: Int32
        public let name: String
        /// False for the network session and IAC bus macOS lists even when nothing is plugged in. They are still heard.
        public let isKeyboard: Bool
    }
    public typealias EventHandler = @Sendable ([LiveEvent]) -> Void
    private let onEvents: EventHandler, onDevices: @Sendable ([Device]) -> Void
    /// Held while events are handed over, so nothing from a keyboard can arrive after its `.disconnected`.
    private let lock = NSLock()
    private var connected: [Int32: (endpoint: MIDIEndpointRef, device: Device)] = [:]
    private var client = MIDIClientRef(), port = MIDIPortRef()

    /// `onEvents` runs on CoreMIDI's high-priority thread, so keep it short and do not call back into this object.
    /// `onDevices` runs on the main thread whenever the list changes.
    public init(onEvents: @escaping EventHandler, onDevices: @escaping @Sendable ([Device]) -> Void) {
        self.onEvents = onEvents; self.onDevices = onDevices
    }
    deinit { stop() }

    public func start() throws {
        guard client == 0 else { return }
        try check(MIDIClientCreateWithBlock("Piano" as CFString, &client) { [weak self] message in
            if message.pointee.messageID == .msgSetupChanged { self?.refresh() }
        }, "MIDI could not start")
        // MIDI 1.0 is what keyboards speak; CoreMIDI converts the few that send MIDI 2.0.
        let status = MIDIInputPortCreateWithProtocol(client, "Keyboards" as CFString, ._1_0, &port) { [weak self] list, tag in
            self?.receive(list, from: Int32(truncatingIfNeeded: Int(bitPattern: tag)))
        }
        if status != noErr { stop() }
        try check(status, "MIDI input could not open")
        refresh()
    }
    public func stop() {
        guard client != 0 else { return }
        MIDIClientDispose(client) // Also disposes the port and its connections.
        client = 0; port = 0
        lock.lock(); defer { lock.unlock() }
        let time = ProcessInfo.processInfo.systemUptime
        for id in connected.keys { onEvents([LiveEvent(time: time, kind: .disconnected, source: id)]) }
        connected = [:]
    }

    /// Compares what is plugged in with what is connected. Runs at start and after every CoreMIDI setup change.
    private func refresh() {
        var present: [Int32: (endpoint: MIDIEndpointRef, device: Device)] = [:]
        for index in 0..<MIDIGetNumberOfSources() {
            let endpoint = MIDIGetSource(index)
            guard endpoint != 0, integer(endpoint, kMIDIPropertyOffline) != 1, let id = integer(endpoint, kMIDIPropertyUniqueID) else { continue }
            let driver = string(endpoint, kMIDIPropertyDriverOwner) ?? ""
            let device = Device(id: id, name: string(endpoint, kMIDIPropertyDisplayName) ?? "MIDI keyboard",
                                isKeyboard: !["com.apple.AppleMIDIRTPDriver", "com.apple.AppleMIDIIACDriver"].contains(driver))
            present[id] = (endpoint, device)
        }
        lock.lock()
        let before = connected
        let time = ProcessInfo.processInfo.systemUptime
        // A keyboard that was replugged between two notifications keeps its ID but gets a new endpoint.
        for (id, old) in before where present[id]?.endpoint != old.endpoint {
            connected[id] = nil
            onEvents([LiveEvent(time: time, kind: .disconnected, source: id)])
        }
        for (id, found) in present where connected[id] != nil { connected[id] = found } // Picks up renames.
        let arrivals = present.filter { connected[$0.key] == nil }
        for (id, found) in arrivals { connected[id] = found }
        lock.unlock()
        // Outside the lock: connecting can wait on the thread that is delivering events.
        for (id, old) in before where present[id]?.endpoint != old.endpoint { MIDIPortDisconnectSource(port, old.endpoint) }
        for (id, found) in arrivals where MIDIPortConnectSource(port, found.endpoint, UnsafeMutableRawPointer(bitPattern: Int(id))) != noErr {
            lock.lock(); connected[id] = nil; lock.unlock()
        }
        let devices = locked { connected.values.map(\.device) }.sorted { ($0.name, $0.id) < ($1.name, $1.id) }
        if devices != before.values.map(\.device).sorted(by: { ($0.name, $0.id) < ($1.name, $1.id) }) { onDevices(devices) }
    }

    private func receive(_ list: UnsafePointer<MIDIEventList>, from id: Int32) {
        let now = ProcessInfo.processInfo.systemUptime
        var events: [LiveEvent] = []
        // Packets vary in length, so they are read in place; copying the struct would lose words past the first 64.
        var packet = UnsafeRawPointer(list) + MemoryLayout<MIDIEventList>.offset(of: \.packet)!
        let countOffset = MemoryLayout<MIDIEventPacket>.offset(of: \.wordCount)!, wordsOffset = MemoryLayout<MIDIEventPacket>.offset(of: \.words)!
        for _ in 0..<list.pointee.numPackets {
            let stamp = packet.loadUnaligned(as: MIDITimeStamp.self)
            let count = Int(packet.loadUnaligned(fromByteOffset: countOffset, as: UInt32.self))
            let words = (0..<count).map { packet.loadUnaligned(fromByteOffset: wordsOffset + $0 * 4, as: UInt32.self) }
            events += LiveEvent.decode(words, time: HostClock.seconds(stamp, now: now), source: id)
            packet += wordsOffset + count * 4
        }
        guard !events.isEmpty else { return }
        lock.lock(); defer { lock.unlock() }
        if connected[id] != nil { onEvents(events) }
    }

    private func locked<T>(_ body: () -> T) -> T { lock.lock(); defer { lock.unlock() }; return body() }
    private func check(_ status: OSStatus, _ message: String) throws { if status != noErr { throw PianoError("\(message) (error \(status)).") } }
    private func integer(_ object: MIDIObjectRef, _ property: CFString) -> Int32? {
        var value: Int32 = 0
        return MIDIObjectGetIntegerProperty(object, property, &value) == noErr ? value : nil
    }
    private func string(_ object: MIDIObjectRef, _ property: CFString) -> String? {
        var value: Unmanaged<CFString>?
        return MIDIObjectGetStringProperty(object, property, &value) == noErr ? value?.takeRetainedValue() as String? : nil
    }
}

/// CoreMIDI stamps events in `mach_absolute_time` ticks, the same clock `systemUptime` reads in seconds.
enum HostClock {
    private static let secondsPerTick: Double = {
        var base = mach_timebase_info_data_t(); mach_timebase_info(&base)
        return Double(base.numer) / Double(base.denom) / 1_000_000_000
    }()
    /// Zero means "now". A key cannot have been pressed in the future, and a stamp seconds old is a driver
    /// that does not keep this clock, so both fall back to the time of arrival.
    static func seconds(_ stamp: MIDITimeStamp, now: Double) -> Double {
        let time = Double(stamp) * secondsPerTick
        return stamp == 0 || time > now || time < now - 2 ? now : time
    }
}
#endif
