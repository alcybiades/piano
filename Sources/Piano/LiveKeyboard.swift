import AVFoundation
import SwiftUI
import PianoCore

/// The app's live piano input: which keyboards are plugged in, what is held now, and what was played recently.
@MainActor
final class LiveKeyboard: ObservableObject {
    @Published private(set) var devices: [MIDIKeyboardSource.Device] = []
    @Published private(set) var held: Set<Int> = []
    @Published private(set) var problem: String?
    /// Sounds the player's keys through the Mac. Turn it off for a digital piano that makes its own sound.
    @Published var playsThroughMac: Bool {
        didSet { UserDefaults.standard.set(playsThroughMac, forKey: "playKeyboardThroughMac"); voice?.enabled = playsThroughMac }
    }
    /// Keys used as controls, such as holding the lowest A to talk. `onEvents` still reports them, but they make no sound,
    /// do not light up, and are not recorded as playing.
    var reservedPitches: Set<Int> = [] { didSet { recorder.reservedPitches = reservedPitches; voice?.reserved = reservedPitches } }
    /// Recent notes and pedaling with their exact times. Readable from any thread.
    nonisolated let recorder = LiveRecorder()
    /// Called on the main thread, in playing order, after `recorder` has the events. Use each event's own `time`.
    var onEvents: (([LiveEvent]) -> Void)?
    var keyboard: MIDIKeyboardSource.Device? { devices.first(where: \.isKeyboard) }
    private var source: MIDIKeyboardSource?
    private var voice: PlayerVoice?

    init() { playsThroughMac = UserDefaults.standard.object(forKey: "playKeyboardThroughMac") as? Bool ?? true }

    func start(playing transport: Transport) {
        guard source == nil else { return }
        let voice = PlayerVoice(transport.playerSampler), recorder = recorder
        voice.enabled = playsThroughMac; voice.reserved = reservedPitches; self.voice = voice
        let source = MIDIKeyboardSource(onEvents: { [weak self, weak transport] events in
            // Sound and record on the MIDI thread, so a busy screen can delay neither.
            voice.play(events); recorder.receive(events)
            DispatchQueue.main.async {
                guard let self else { return }
                let held = recorder.heldPitches
                if held != self.held { self.held = held; transport?.playerKeys = held }
                self.onEvents?(events)
            }
        }, onDevices: { [weak self] devices in
            DispatchQueue.main.async { self?.devices = devices }
        })
        self.source = source
        do { try source.start() } catch { problem = error.localizedDescription; self.source = nil }
    }
    func stop() { source?.stop(); source = nil }

    /// Recent playing as compact text for the tutor, or nil if nothing was played in the last two minutes.
    func recentPlaying(limit: Int = 96) -> String? {
        let notes = recorder.notes(since: ProcessInfo.processInfo.systemUptime - 120).suffix(limit)
        guard let first = notes.first else { return nil }
        let rows = notes.map { note in
            "\(Note.name(note.pitch)) \(String(format: "%.3f", note.start - first.start)) \(note.release.map { String(format: "%.3f", $0 - note.start) } ?? "held") \(note.velocity)"
        }.joined(separator: "; ")
        let touch = recorder.reportsTouch == false ? " This keyboard sends one loudness for every note, so do not comment on touch." : ""
        return "Last \(notes.count) notes, as: name, seconds from the first, seconds held, loudness 1-127.\(touch)\n\(rows)"
    }
}

/// Plays the learner's own keys, separately from the tutor's playback so that stopping one never silences the other.
final class PlayerVoice: @unchecked Sendable {
    private let sampler: AVAudioUnitSampler
    private let lock = NSLock()
    private var on = true
    private var silentPitches = Set<Int>()
    init(_ sampler: AVAudioUnitSampler) { self.sampler = sampler }
    var enabled: Bool {
        get { lock.lock(); defer { lock.unlock() }; return on }
        set { lock.lock(); defer { lock.unlock() }; on = newValue; if !newValue { silence() } }
    }
    var reserved: Set<Int> {
        get { lock.lock(); defer { lock.unlock() }; return silentPitches }
        set { lock.lock(); defer { lock.unlock() }; silentPitches = newValue }
    }
    func play(_ events: [LiveEvent]) {
        lock.lock(); defer { lock.unlock() }
        guard on else { return }
        for event in events {
            let channel = UInt8(event.channel)
            switch event.kind {
            case let .noteOn(pitch, velocity) where !silentPitches.contains(pitch): sampler.startNote(UInt8(pitch), withVelocity: UInt8(velocity), onChannel: channel)
            case .noteOn: break
            case let .noteOff(pitch): sampler.stopNote(UInt8(pitch), onChannel: channel)
            case let .pedal(pedal, value): sampler.sendController(UInt8(pedal.rawValue), withValue: UInt8(value), onChannel: channel)
            case .allNotesOff: sampler.sendController(123, withValue: 0, onChannel: channel)
            case .disconnected: silence()
            }
        }
    }
    private func silence() {
        for channel in UInt8(0)...15 { for control in [UInt8(64), 66, 67, 123, 120] { sampler.sendController(control, withValue: 0, onChannel: channel) } }
    }
}

/// Small status pill: shows whether a keyboard is heard, and lights while keys are down.
struct KeyboardStatus: View {
    @ObservedObject var keyboard: LiveKeyboard
    var body: some View {
        Menu {
            if let problem = keyboard.problem { Text(problem) }
            else if keyboard.devices.isEmpty { Text("Plug in a MIDI keyboard at any time") }
            ForEach(keyboard.devices) { Text($0.name) }
            Divider()
            Toggle("Play my keyboard through this Mac", isOn: $keyboard.playsThroughMac)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "pianokeys").font(.system(size: 10))
                Text(keyboard.keyboard?.name ?? "No keyboard").font(.system(size: 10)).lineLimit(1)
            }.foregroundStyle(keyboard.held.isEmpty ? (keyboard.keyboard == nil ? Studio.muted : .white) : Studio.mint)
        }
        .menuStyle(.borderlessButton).fixedSize()
        .padding(.horizontal, 12).padding(.vertical, 8).background(Studio.background.opacity(0.85), in: Capsule())
        .help("MIDI keyboard")
        .accessibilityLabel(keyboard.keyboard.map { "MIDI keyboard: \($0.name)" } ?? "No MIDI keyboard connected")
    }
}
