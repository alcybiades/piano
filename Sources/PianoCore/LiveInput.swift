import Foundation

/// One thing a player did at a live keyboard. `time` is in seconds on the clock of `ProcessInfo.systemUptime`,
/// taken from the keyboard's own timestamp rather than from when the app got round to handling it.
public struct LiveEvent: Equatable, Sendable {
    public enum Pedal: Int, Sendable { case sustain = 64, sostenuto = 66, soft = 67 }
    public enum Kind: Equatable, Sendable {
        case noteOn(pitch: Int, velocity: Int)
        case noteOff(pitch: Int)
        /// 0 is up and 127 is fully down. Continuous pedals send the positions between.
        case pedal(Pedal, value: Int)
        /// Every key was released (MIDI "all notes off").
        case allNotesOff
        /// The keyboard was unplugged. Anything it held is over.
        case disconnected
    }
    public var time: Double
    public var kind: Kind
    public var source: Int32
    public var channel: Int
    public init(time: Double, kind: Kind, source: Int32 = 0, channel: Int = 0) {
        self.time = time; self.kind = kind; self.source = source; self.channel = channel
    }

    /// Decodes Universal MIDI Packet words carrying MIDI 1.0 messages. Clock, active sensing, SysEx, and
    /// controllers other than pedals are skipped, each by its own length so what follows is still read.
    public static func decode<Words: Collection>(_ words: Words, time: Double, source: Int32) -> [LiveEvent] where Words.Element == UInt32 {
        let lengths = [1, 1, 1, 2, 2, 4, 1, 1, 2, 2, 2, 3, 3, 4, 4, 4]
        var result: [LiveEvent] = [], i = words.startIndex
        while i != words.endIndex {
            let word = words[i], type = Int(word >> 28)
            i = words.index(i, offsetBy: lengths[type], limitedBy: words.endIndex) ?? words.endIndex
            guard type == 2 else { continue }
            let status = Int(word >> 20) & 15, channel = Int(word >> 16) & 15, a = Int(word >> 8) & 127, b = Int(word) & 127
            let kind: Kind
            switch status {
            case 9 where b > 0: kind = .noteOn(pitch: a, velocity: b)
            case 8, 9: kind = .noteOff(pitch: a)
            case 11:
                if let pedal = Pedal(rawValue: a) { kind = .pedal(pedal, value: b) }
                else if a == 120 || a == 123 { kind = .allNotesOff }
                else { continue }
            default: continue
            }
            result.append(LiveEvent(time: time, kind: kind, source: source, channel: channel))
        }
        return result
    }
}

/// A note the player struck. Times share the clock of `LiveEvent.time`.
public struct RecordedNote: Identifiable, Equatable, Sendable {
    public let id: Int
    public var pitch: Int
    public var velocity: Int
    public var start: Double
    /// When the finger left the key; nil while it is held.
    public var release: Double?
    /// When the sound stopped, which the sustain pedal can put well after `release`; nil while it still sounds.
    public var end: Double?
    /// The keyboard went away mid-note, so its length says nothing about the player.
    public var cut = false
    public var source: Int32
    public var channel: Int
}

public struct PedalChange: Equatable, Sendable {
    public var time: Double
    public var pedal: LiveEvent.Pedal
    public var value: Int
    public var isDown: Bool { value >= 64 }
}

/// Turns live events into notes and remembers the recent ones. Safe to call from any thread.
/// Sostenuto and soft pedals are recorded but do not change note lengths.
public final class LiveRecorder: @unchecked Sendable {
    private struct Key: Hashable { var source: Int32; var channel: Int; var pitch: Int }
    private struct Line: Hashable { var source: Int32; var channel: Int }
    private let lock = NSLock()
    private let history: Double, capacity: Int
    private var played: [RecordedNote] = [], pedalLog: [PedalChange] = []
    private var pressed: [Key: Int] = [:], ringing: [Key: Int] = [:]
    private var pedalDown = Set<Line>()
    private var reserved = Set<Int>()
    private var nextID = 0, latest: Double?
    private var velocities = Set<Int>(), velocityCount = 0

    /// Keeps the last ten minutes unless told otherwise. `capacity` bounds memory if a device floods notes.
    public init(history: Double = 600, capacity: Int = 20_000) { self.history = history; self.capacity = max(1, capacity) }

    public func receive(_ events: [LiveEvent]) {
        lock.lock(); defer { lock.unlock() }
        for event in events { apply(event) }
        prune()
    }

    /// Notes struck at or after `time`, in the order they were struck.
    public func notes(since time: Double = -.infinity) -> [RecordedNote] { locked { played.filter { $0.start >= time } } }
    public func pedals(since time: Double = -.infinity) -> [PedalChange] { locked { pedalLog.filter { $0.time >= time } } }
    /// Keys under a finger right now.
    public var heldPitches: Set<Int> { locked { Set(pressed.keys.map(\.pitch)) } }
    /// When the player last pressed or released a key or moved a pedal.
    public var lastActivity: Double? { locked { latest } }
    /// False when a keyboard sends the same loudness for every note, so touch cannot be judged. Nil until 12 notes are heard.
    public var reportsTouch: Bool? { locked { velocities.count > 1 ? true : velocityCount >= 12 ? false : nil } }
    /// Keys used as controls, such as holding the lowest A to talk. They are still delivered as events but never recorded as playing.
    public var reservedPitches: Set<Int> {
        get { locked { reserved } }
        set { locked { reserved = newValue } }
    }
    /// Forgets what was played. Keys still down are forgotten too, and their release is ignored.
    public func clear() { locked { played = []; pedalLog = []; pressed = [:]; ringing = [:]; latest = nil } }

    private func locked<T>(_ body: () -> T) -> T { lock.lock(); defer { lock.unlock() }; return body() }

    private func apply(_ event: LiveEvent) {
        let line = Line(source: event.source, channel: event.channel), time = event.time
        switch event.kind {
        case let .noteOn(pitch, velocity):
            guard !reserved.contains(pitch) else { return }
            let key = Key(source: event.source, channel: event.channel, pitch: pitch)
            // Striking a string again ends its earlier sound.
            if let id = pressed.removeValue(forKey: key) { update(id) { $0.release = max($0.start, time); $0.end = $0.release } }
            if let id = ringing.removeValue(forKey: key) { update(id) { $0.end = max($0.release ?? $0.start, time) } }
            let note = RecordedNote(id: nextID, pitch: pitch, velocity: velocity, start: time, source: event.source, channel: event.channel)
            nextID += 1; pressed[key] = note.id
            // Two keyboards can deliver slightly out of order.
            var index = played.count
            while index > 0, played[index - 1].start > time { index -= 1 }
            played.insert(note, at: index)
            velocities.insert(velocity); velocityCount += 1
        case let .noteOff(pitch):
            release(Key(source: event.source, channel: event.channel, pitch: pitch), at: time)
        case let .pedal(pedal, value):
            pedalLog.append(PedalChange(time: time, pedal: pedal, value: value))
            guard pedal == .sustain else { break }
            if value >= 64 { pedalDown.insert(line) }
            else { pedalDown.remove(line); damp(at: time) { $0.source == line.source && $0.channel == line.channel } }
        case .allNotesOff:
            for key in pressed.keys where key.source == line.source && key.channel == line.channel { release(key, at: time) }
        case .disconnected:
            for (key, id) in pressed where key.source == event.source {
                pressed[key] = nil
                update(id) { $0.release = max($0.start, time); $0.end = $0.release; $0.cut = true }
            }
            for (key, id) in ringing where key.source == event.source {
                ringing[key] = nil
                update(id) { $0.end = max($0.release ?? $0.start, time); $0.cut = true }
            }
            pedalDown = pedalDown.filter { $0.source != event.source }
            velocities = []; velocityCount = 0
            return // Unplugging is not playing.
        }
        latest = max(latest ?? time, time)
    }
    private func release(_ key: Key, at time: Double) {
        guard let id = pressed.removeValue(forKey: key) else { return }
        let sustained = pedalDown.contains(Line(source: key.source, channel: key.channel))
        update(id) { $0.release = max($0.start, time); if !sustained { $0.end = $0.release } }
        if sustained { ringing[key] = id }
    }
    private func damp(at time: Double, where matches: (Key) -> Bool) {
        for (key, id) in ringing where matches(key) { ringing[key] = nil; update(id) { $0.end = max($0.release ?? $0.start, time) } }
    }
    private func update(_ id: Int, _ change: (inout RecordedNote) -> Void) {
        if let index = played.lastIndex(where: { $0.id == id }) { change(&played[index]) }
    }
    private func prune() {
        guard let latest else { return }
        let cutoff = latest - history
        if let first = played.first, first.start < cutoff { played.removeAll { ($0.end ?? .infinity) < cutoff } }
        if played.count > capacity { played.removeFirst(played.count - capacity) }
        if let first = pedalLog.first, first.time < cutoff { pedalLog.removeAll { $0.time < cutoff } }
        if pedalLog.count > capacity { pedalLog.removeFirst(pedalLog.count - capacity) }
    }
}
