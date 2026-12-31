import SwiftUI
import AVFoundation
import PianoCore

/// Connects a lesson to this Mac: the keyboard, the speakers, the microphone, the workspace and the tutor's language model.
@MainActor
final class LessonModel: ObservableObject, @preconcurrency LessonOutput {
    let session = LessonSession()
    let keyboard = LiveKeyboard()
    let speech = SpeechInput()
    private let app: AppModel
    private let voice = LessonVoice()
    private let sound = LessonSound()
    @Published var voiceOn: Bool { didSet { UserDefaults.standard.set(voiceOn, forKey: "lessonVoice"); if !voiceOn { voice.stop() } } }
    @Published private(set) var heardSoFar = ""
    @Published private(set) var student: MadeUpStudent?
    @Published private(set) var studentTake = 0
    /// Keys pressed with the mouse, the computer keyboard or by a made-up student.
    @Published private(set) var localKeys: Set<Int> = []
    /// False while the studio is on screen, where playing isn't a lesson.
    var isShowing = false { didSet { if !isShowing { quiet() } } }
    private var record = LessonRecord()
    private var timer: Timer?
    private var studentEvents: [NoteEvent] = []
    private var speechStart: Task<Void, Never>?
    static let askKey = 21

    init(app: AppModel) {
        self.app = app
        voiceOn = UserDefaults.standard.object(forKey: "lessonVoice") as? Bool ?? true
        session.output = self
        session.onChange = { [weak self] in self?.objectWillChange.send(); self?.wake() }
        app.lessonAnswer = { [weak self] answer in self?.answered(answer) }
    }
    nonisolated static var now: Double { ProcessInfo.processInfo.systemUptime }
    var isMoving: Bool { session.isListening || session.performance != nil }

    func start() {
        keyboard.reservedPitches = [Self.askKey]
        keyboard.onEvents = { [weak self] events in self?.hear(events) }
        keyboard.start(playing: app.transport)
    }
    func stop() { quiet(); keyboard.stop() }
    private func quiet() { stopStudent(); releaseLocalKeys(); session.interrupt(); if session.isListening || session.isHearingQuestion { session.startOver() } }

    // MARK: Keys

    private func hear(_ events: [LiveEvent]) {
        guard isShowing else { return }
        for event in events {
            let line = Int(event.source &* 31) &+ event.channel, time = event.time
            switch event.kind {
            case .noteOn(Self.askKey, _): session.holdToAsk(at: time)
            case .noteOff(Self.askKey): session.releaseAsk()
            case let .noteOn(pitch, velocity):
                stopStudent()
                session.use(keyboard.recorder.reportsTouch == false ? NoteSource(name: "MIDI keyboard", cannotHear: [.loudness]) : .midi)
                session.hear(.noteOn(key: line &* 128 &+ pitch, pitch: pitch, loudness: velocity, time: time))
            case let .noteOff(pitch): session.hear(.noteOff(key: line &* 128 &+ pitch, time: time))
            case let .pedal(.sustain, value): session.hear(.pedal(.sustain, down: value >= 64, time: time))
            // The left and middle pedals open the microphone.
            case let .pedal(_, value): value >= 64 ? session.holdToAsk(at: time) : session.releaseAsk()
            case .allNotesOff, .disconnected: session.hear(.lost(time: time)); session.releaseAsk()
            }
        }
        wake()
    }
    func press(_ pitch: Int, loudness: Int = 76, time: Double = LessonModel.now) {
        guard !localKeys.contains(pitch) else { return }
        stopStudent(); localKeys.insert(pitch); app.transport.playerSampler.startNote(UInt8(pitch), withVelocity: UInt8(loudness), onChannel: 14)
        session.hear(.noteOn(key: 9000 + pitch, pitch: pitch, loudness: loudness, time: time)); wake()
    }
    func release(_ pitch: Int, time: Double = LessonModel.now) {
        guard localKeys.remove(pitch) != nil else { return }
        app.transport.playerSampler.stopNote(UInt8(pitch), onChannel: 14)
        session.hear(.noteOff(key: 9000 + pitch, time: time)); wake()
    }
    func releaseLocalKeys() { for pitch in localKeys { release(pitch) } }

    // MARK: Made-up students

    var hasAnotherTry: Bool { student.map { studentTake < $0.takes.count } ?? false }
    func watch(_ student: MadeUpStudent) { session.startOver(); self.student = student; studentTake = 0; nextTry() }
    func watchTune() {
        guard let tune = session.tune else { return }
        // They hesitate before bar 4, then play a wrong note, then get it right.
        let bar4 = tune.melody.firstIndex { $0.bar == 3 } ?? 12, late = min(tune.melody.count - 1, bar4 + 8), last = min(tune.melody.count - 1, bar4 + 17)
        student = MadeUpStudent(id: tune.id, name: tune.name, note: "", takes: [
            MadeUpStudent.play(tune, upTo: last, pauses: [bar4: 0.9]),
            MadeUpStudent.play(tune, upTo: last, wrong: [late: tune.melody[late].pitch + 2], seed: 5),
            MadeUpStudent.play(tune, seed: 9)])
        studentTake = 0; nextTry()
    }
    func nextTry() {
        guard let student, studentTake < student.takes.count else { return }
        session.interrupt()
        studentEvents = MadeUpStudent.events(for: student.takes[studentTake], from: Self.now + 0.6); studentTake += 1; wake()
    }
    private func stopStudent() {
        guard student != nil else { return }
        let pitches = localKeys; studentEvents = []; student = nil
        for pitch in pitches { app.transport.playerSampler.stopNote(UInt8(pitch), onChannel: 14); session.hear(.noteOff(key: 5000 + pitch, time: Self.now)) }
        localKeys = []
    }
    private func playStudent(until now: Double) {
        while let event = studentEvents.first, event.time <= now {
            studentEvents.removeFirst()
            if case let .noteOn(_, pitch, loudness, _, _) = event { localKeys.insert(pitch); app.transport.playerSampler.startNote(UInt8(pitch), withVelocity: UInt8(loudness), onChannel: 14) }
            if case let .noteOff(key, _) = event { localKeys.remove(key - 5000); app.transport.playerSampler.stopNote(UInt8(key - 5000), onChannel: 14) }
            session.hear(event)
        }
    }

    // MARK: Time

    private func wake() {
        guard timer == nil else { return }
        let timer = Timer(timeInterval: 1.0 / 120, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
        RunLoop.main.add(timer, forMode: .common); self.timer = timer
    }
    private var idleTicks = 0
    private func tick() {
        let now = Self.now
        playStudent(until: now); session.tick(at: now)
        idleTicks = isMoving || !studentEvents.isEmpty ? 0 : idleTicks + 1
        // Nothing has happened for a while, so stop until something does. Starting to play after speaking wakes it again.
        if idleTicks > 240 { timer?.invalidate(); timer = nil; idleTicks = 0 }
    }

    // MARK: What can be done

    func open(_ tune: Tune) { stopStudent(); session.open(tune) }
    func startOver() { stopStudent(); saveRecord(); record = LessonRecord(); session.startOver() }
    func choose(_ action: LessonChoice.Action) { session.choose(action, at: Self.now) }
    func ask(_ question: String) { session.ask(question, at: Self.now) }
    func holdToAsk() { session.holdToAsk(at: Self.now) }
    func releaseAsk() { session.releaseAsk() }

    // MARK: LessonOutput

    func speak(_ text: String, ticket: Int) {
        voice.say(text, aloud: voiceOn) { [weak self] in self?.session.finishedSpeaking(ticket, at: Self.now); self?.wake() }
    }
    func stopSpeaking() { voice.stop() }
    func perform(_ notes: [PlayedNote], start: Double) { sound.volume = Float(app.transport.volume); sound.play(notes, from: start, part: .solo); wake() }
    func stopPerforming() { sound.stop(.solo) }
    func accompany(_ notes: [PlayedNote]) { sound.volume = Float(app.transport.volume); sound.play(notes, from: 0, part: .along) }
    func stopAccompanying() { sound.stop(.along) }
    func startHearingQuestion() {
        heardSoFar = ""
        speechStart = Task { await speech.start(expecting: Self.musicWords) { [weak self] in self?.heardSoFar = $0 } }
    }
    func stopHearingQuestion() {
        Task {
            await speechStart?.value
            let words = await speech.finish()
            heardSoFar = ""; session.heardQuestion(words, at: Self.now); wake()
        }
    }
    func askModel(_ question: String, about facts: String) { app.askFromLesson(question, facts: facts) }
    func cancelModel() { app.cancelLessonQuestion() }
    func keep(_ take: Take, tune: Tune?, reply: Reply?) {
        guard student == nil, take.notes.count > 2 else { return } // Invented students aren't this player's history.
        record.add(take, tune: tune, reply: reply); saveRecord()
    }
    private func saveRecord() { do { try app.workspace.save(record) } catch { app.error = "Could not save the lesson: \(error.localizedDescription)" } }
    private func answered(_ answer: AppModel.LessonAnswer) {
        switch answer {
        case .soFar(let text): session.modelIsSaying(Self.plain(text))
        case .finished(let text, let score): session.modelAnswered(Self.plain(text), playing: score.map(Self.demonstration)); wake()
        case .failed(let reason): session.modelAnswered(reason, playing: nil)
        }
    }
    static func demonstration(_ score: Score) -> Demonstration {
        let timeline = Timeline(score)
        return Demonstration(title: score.title, notes: score.notes.map {
            PlayedNote(pitch: $0.pitch, start: timeline.seconds(at: $0.start), end: timeline.seconds(at: $0.end), loudness: $0.velocity, part: .teacher)
        })
    }
    /// The answer is spoken and set large, so links and emphasis marks come out.
    static func plain(_ text: String) -> String {
        var line = text.replacingOccurrences(of: "\\[([^\\]]+)\\]\\([^)]*\\)", with: "$1", options: .regularExpression)
        for mark in ["**", "__", "`"] { line = line.replacingOccurrences(of: mark, with: "") }
        return line.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces)
    }
    private static let musicWords: [String] = ["C sharp", "D flat", "E flat", "F sharp", "G sharp", "A flat", "B flat", "in minor", "in major", "bar", "measure", "left hand", "right hand", "chord", "seventh", "arpeggio", "cadence", "inversion", "rubato", "legato", "staccato", "Chopin", "Debussy", "Satie", "nocturne", "minuet", "slower"]
}
