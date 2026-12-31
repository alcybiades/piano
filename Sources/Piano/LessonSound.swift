import AVFoundation
import PianoCore

/// The teacher's piano in a lesson. Notes are handed to the audio unit a little ahead with exact sample times,
/// because a teacher who talks about 50 ms can't be 10 ms out itself.
final class LessonSound: @unchecked Sendable {
    enum Part { case solo, along }
    private struct Event { var time: Double; var on: Bool; var pitch: UInt8; var loudness: UInt8; var part: Part; var id: Int }
    private let engine = AVAudioEngine()
    private let sampler = AVAudioUnitSampler()
    private let queue = DispatchQueue(label: "piano.lesson.sound", qos: .userInteractive)
    private var timer: DispatchSourceTimer?
    private var waiting: [Event] = []
    /// Notes already handed over whose release is still to come, with the time they sound.
    private var sounding: [Int: (event: Event, end: Event)] = [:]
    private var nextID = 0
    private let ahead = 0.045
    private(set) var problem: String?
    var volume: Float { get { engine.mainMixerNode.outputVolume } set { engine.mainMixerNode.outputVolume = newValue } }

    init() {
        engine.attach(sampler); engine.connect(sampler, to: engine.mainMixerNode, format: nil)
        engine.mainMixerNode.outputVolume = 0.7
        do {
            let bank = URL(fileURLWithPath: "/System/Library/Components/CoreAudio.component/Contents/Resources/gs_instruments.dls")
            try sampler.loadSoundBankInstrument(at: bank, program: 0, bankMSB: UInt8(kAUSampler_DefaultMelodicBankMSB), bankLSB: 0)
            try engine.start()
        } catch { problem = "The teacher’s piano could not start: \(error.localizedDescription)" }
        NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
            guard let self else { return }
            self.stop(.solo); self.stop(.along); try? self.engine.start()
        }
    }

    /// Plays notes whose times are on the clock of `ProcessInfo.systemUptime`.
    func play(_ notes: [PlayedNote], from start: Double, part: Part) {
        queue.async { [self] in
            if !engine.isRunning { try? engine.start() }
            for note in notes where (0...127).contains(note.pitch) {
                nextID += 1
                let pitch = UInt8(note.pitch), loudness = UInt8(min(127, max(1, note.loudness)))
                waiting.append(Event(time: start + note.start, on: true, pitch: pitch, loudness: loudness, part: part, id: nextID))
                waiting.append(Event(time: start + note.end, on: false, pitch: pitch, loudness: 0, part: part, id: nextID))
            }
            // A release comes before a new strike of the same key.
            waiting.sort { $0.time == $1.time ? !$0.on && $1.on : $0.time < $1.time }
            pump(); run()
        }
    }
    func stop(_ part: Part) {
        queue.async { [self] in
            waiting.removeAll { $0.part == part && ($0.on || sounding[$0.id] == nil) }
            let now = ProcessInfo.processInfo.systemUptime
            for (id, note) in sounding where note.event.part == part {
                waiting.removeAll { $0.id == id }
                send(Event(time: max(now, note.event.time + 0.002), on: false, pitch: note.event.pitch, loudness: 0, part: part, id: id))
                sounding[id] = nil
            }
        }
    }
    private func run() {
        guard timer == nil else { return }
        let source = DispatchSource.makeTimerSource(flags: .strict, queue: queue)
        source.schedule(deadline: .now(), repeating: .milliseconds(8), leeway: .milliseconds(1))
        source.setEventHandler { [weak self] in self?.pump() }
        source.resume(); timer = source
    }
    private func pump() {
        let limit = ProcessInfo.processInfo.systemUptime + ahead
        while let event = waiting.first, event.time <= limit {
            waiting.removeFirst()
            if event.on {
                if let end = waiting.first(where: { $0.id == event.id && !$0.on }) { sounding[event.id] = (event, end) }
                send(event)
            } else if sounding.removeValue(forKey: event.id) != nil {
                // Another note may have taken over the same key meanwhile.
                if !sounding.values.contains(where: { $0.event.pitch == event.pitch }) { send(event) }
            }
        }
        if waiting.isEmpty { timer?.cancel(); timer = nil }
    }
    private func send(_ event: Event) {
        guard let schedule = sampler.auAudioUnit.scheduleMIDIEventBlock else { return }
        var bytes: [UInt8] = [event.on ? 0x90 : 0x80, event.pitch, event.loudness]
        schedule(sampleTime(event.time), 0, 3, &bytes)
    }
    private func sampleTime(_ time: Double) -> AUEventSampleTime {
        guard let last = sampler.lastRenderTime, last.isSampleTimeValid, last.isHostTimeValid else { return AUEventSampleTimeImmediate }
        let rendered = AVAudioTime.seconds(forHostTime: last.hostTime), latency = 0.0
        let sample = Double(last.sampleTime) + (time + latency - rendered) * last.sampleRate
        return time <= ProcessInfo.processInfo.systemUptime ? AUEventSampleTimeImmediate : AUEventSampleTime(sample)
    }
}
