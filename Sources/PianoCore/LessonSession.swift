import Foundation

/// What the lesson needs from the outside: a voice, a piano, a microphone and somewhere to keep takes.
/// Times are in seconds on the clock of `NoteEvent.time`.
public protocol LessonOutput: AnyObject {
    /// Say this, then call `LessonSession.finishedSpeaking(_:at:)` with the same ticket. With the voice off, wait long enough to read it.
    func speak(_ text: String, ticket: Int)
    func stopSpeaking()
    /// The teacher plays by itself. `start` is when the first note should sound.
    func perform(_ notes: [PlayedNote], start: Double)
    func stopPerforming()
    /// The teacher plays along. Note times are on the clock, and some are still ahead.
    func accompany(_ notes: [PlayedNote])
    func stopAccompanying()
    func startHearingQuestion()
    func stopHearingQuestion()
    /// A question the notes alone can't answer. The answer comes back through `LessonSession.modelSaid` and `modelPlays`.
    func askModel(_ question: String, about facts: String)
    func cancelModel()
    func keep(_ take: Take, tune: Tune?, reply: Reply?)
}

public struct LessonChoice: Equatable, Identifiable, Sendable {
    public enum Action: String, Sendable {
        case hearIt, asPlayed, firstTry, meantIt, gotAway, nextThing, joinIn, hearBoth, howItGoes, nextKey, hearAnswer
    }
    public var id: Action
    public var title: String
    public var isMain: Bool
}

/// One lesson, from the first key to letting go of a problem. It holds no timers and touches no hardware:
/// events, answers and the time come in, and everything it wants done goes out through `output`.
public final class LessonSession {
    public enum Activity: Equatable, Sendable { case together, tune(String), free }
    public struct Performance: Equatable, Sendable {
        public enum What: Equatable, Sendable { case corrected, asPlayed, tune, other }
        public var notes: [PlayedNote]
        public var start: Double
        public var end: Double
        public var what: What
    }

    public weak var output: LessonOutput?
    /// Called after anything visible changed, apart from the passing of time.
    public var onChange: (() -> Void)?

    // What the page shows.
    public private(set) var say = LessonSession.opening
    public private(set) var facts = ""
    public private(set) var choices: [LessonChoice] = []
    public private(set) var isListening = false
    public private(set) var isHearingQuestion = false
    public private(set) var isThinking = false
    /// The words should stay up even though they are playing, because they asked something.
    public private(set) var isAnswering = false
    public private(set) var tune: Tune?
    public private(set) var reply: Reply?
    public private(set) var reading: Reading?
    public private(set) var take: Take?
    public private(set) var duet: [PlayedNote] = []
    public private(set) var performance: Performance?
    public private(set) var tuneNote: Int?
    /// Printed notes they have reached in this take.
    public private(set) var heardTuneNotes: Set<Int> = []
    public private(set) var showsNextKey = true
    public private(set) var isFollowingChords = false

    static let opening = "Play something. I’ll listen until you stop."
    private var source: NoteSource
    private var recorder: TakeRecorder
    private var teacher = Teacher()
    private var accompanist: Accompanist?
    private var joinedBPM = 0, joinedLoop = 1
    private var lowNotes = 0
    private var chord: (pitches: [Int], time: Double)?
    private var firstTake: Take?, takesOfPhrase = 0
    private var lastEvent = 0.0
    private var ticket = 0
    private var demonstration: Demonstration?, playsAfterSpeech = false, playAt: Double?
    /// A take that ended while they were asking. It gets its remark after all if the question comes to nothing.
    private var unremarked: Take?
    private var question: Context?
    private var spokenAnswer: (say: String, demonstration: Demonstration?)?
    private var duetStart = 0.0

    struct Context { var reading: Reading?; var tune: Tune?; var bar: Int? }

    public init(source: NoteSource = .midi) { self.source = source; recorder = TakeRecorder(source: source) }

    public var hasStarted: Bool { tune != nil || isListening || take != nil || isAnswering || isThinking || isHearingQuestion }
    /// Printed tunes only sit above this; lower notes are the player's own left hand.
    private var split: Int { min(55, (tune?.melody.map(\.pitch).min() ?? 60)) }
    public var nextTuneNote: Int? {
        guard let tune, showsNextKey, performance == nil else { return nil }
        if !isListening { return take == nil ? 0 : nil }
        let next = (tuneNote ?? -1) + 1
        return next < tune.melody.count ? next : nil
    }
    public func soFar(at time: Double) -> Take { recorder.soFar(at: time) }

    // MARK: Choosing what to do

    public func startOver() {
        interrupt(); output?.stopHearingQuestion()
        teacher = Teacher(); recorder = TakeRecorder(source: source); accompanist = nil; tune = nil; isFollowingChords = false
        reset(); say = Self.opening; onChange?()
    }
    public func open(_ tune: Tune) {
        startOver(); self.tune = tune
        say = "Play the tune whenever you like. I’ll follow."
        facts = "I play the left hand, wait when you wait, and find you if you start again."
        choices = tuneChoices(); onChange?()
    }
    /// A different instrument, or one that can't hear touch.
    public func use(_ source: NoteSource) {
        guard source != self.source else { return }
        self.source = source; if !isListening { recorder = TakeRecorder(source: source) }
    }
    private func reset() {
        isListening = false; isAnswering = false; isThinking = false; isHearingQuestion = false
        take = nil; reply = nil; reading = nil; duet = []; facts = ""; choices = []; tuneNote = nil; lowNotes = 0; chord = nil
        firstTake = nil; takesOfPhrase = 0; unremarked = nil; question = nil; spokenAnswer = nil; demonstration = nil
    }

    // MARK: Listening

    public func hear(_ event: NoteEvent) {
        lastEvent = max(lastEvent, event.time)
        guard case let .noteOn(_, pitch, _, _, time) = event else { recorder.hear(event); return }
        // The player always wins: the teacher stops mid-word.
        if !isListening { interrupt(); begin(at: time) } else if performance != nil { stopPerformance() }
        recorder.hear(event)
        if tune != nil {
            if pitch < split {
                lowNotes += 1
                if lowNotes > 1 { output?.stopAccompanying() } // They have taken the left hand, so it steps back.
            } else { follow([pitch], at: time) }
        } else if isFollowingChords {
            if let open = chord, time - open.time < 0.032 { chord?.pitches.append(pitch) }
            else { flushChord(); chord = ([pitch], time) }
        }
        onChange?()
    }
    private func begin(at time: Double) {
        isListening = true; isAnswering = isHearingQuestion; tuneNote = nil; heardTuneNotes = []; lowNotes = 0; chord = nil; duet = []; duetStart = time
        take = nil; reply = nil; choices = []; facts = ""; spokenAnswer = nil; unremarked = nil
        if let tune { accompanist = Accompanist(tune: tune, secondsPerBeat: reading?.pulse?.secondsPerBeat ?? tune.secondsPerBeat) }
    }
    private func flushChord() {
        guard let open = chord else { return }
        chord = nil; follow(open.pitches, at: open.time)
    }
    private func follow(_ pitches: [Int], at time: Double) {
        guard var player = accompanist else { return }
        let step = player.hear(pitches, at: time); accompanist = player
        guard step.isInPlace else { return }
        tuneNote = step.tuneNote
        if let note = step.tuneNote { heardTuneNotes.insert(note) }
        guard lowNotes < 2, !isHearingQuestion else { return } // The microphone is open, so it keeps quiet.
        output?.stopAccompanying()
        let beat = step.secondsPerBeat
        // Cut short what it was going to play before they moved on.
        for i in duet.indices where duet[i].end > time { duet[i].end = max(duet[i].start, time) }
        duet.removeAll { $0.end - $0.start < 0.02 }
        let notes = (step.now + step.soon).map { note in
            PlayedNote(pitch: note.pitch, start: time + note.wait, end: time + note.wait + max(0.08, note.length * beat), loudness: note.loudness, part: .teacher)
        }
        duet += notes; output?.accompany(notes)
    }

    /// Call this often while anything is going on. It ends phrases, starts demonstrations and notices when they are over.
    public func tick(at now: Double) {
        if let open = chord, now - open.time >= 0.032 { flushChord(); onChange?() }
        if let playAt, now >= playAt { self.playAt = nil; if let demonstration { play(demonstration, as: .init(demonstration, reply), at: now) } }
        if let performance, now > performance.end + 0.4 { self.performance = nil; onChange?() }
        guard isListening else { return }
        if spokenAnswer != nil, !recorder.isHolding, now - lastEvent > 0.45 { return finishQuietly(at: now) }
        let atEnd = tune.map { tuneNote == $0.melody.count - 1 } ?? false
        if let end = recorder.endsAt(following: tune != nil, reachedEnd: atEnd), now >= end { finish(at: now) }
    }
    private func endTake(at now: Double) -> Take {
        flushChord(); output?.stopAccompanying()
        isListening = false
        var finished = recorder.finish(at: now)
        if tune != nil {
            finished = Self.melody(of: finished, above: split)
        }
        return finished
    }
    private static func melody(of take: Take, above split: Int) -> Take {
        let kept = take.notes.filter { $0.pitch >= split }
        guard let first = kept.first?.start else { return Take(notes: [], pedals: [], source: take.source, startedAt: take.startedAt) }
        let notes = kept.map { note in var n = note; n.start -= first; n.end -= first; return n }
        return Take(notes: notes, pedals: take.pedals.map { .init(pedal: $0.pedal, start: $0.start - first, end: $0.end - first) }, source: take.source, startedAt: take.startedAt + first)
    }
    private func finish(at now: Double) {
        let finished = endTake(at: now)
        if tune != nil, finished.notes.isEmpty { let current = tune!; reset(); tune = nil; return open(current) }
        take = finished
        if isHearingQuestion || isThinking { unremarked = finished; onChange?(); return }
        if isFollowingChords { finishDuet(finished) } else { remark(on: finished) }
    }
    /// They asked something while playing, and their hands have come to rest: the answer takes the place of the remark.
    private func finishQuietly(at now: Double) {
        let finished = endTake(at: now), answer = spokenAnswer
        take = finished; spokenAnswer = nil
        output?.keep(finished, tune: tune, reply: nil)
        if let answer { present(answer.say, answer.demonstration) }
    }

    // MARK: One remark

    private func remark(on take: Take) {
        unremarked = nil
        let answer = tune.map { teacher.hear(take, tune: $0) } ?? teacher.hear(take)
        if takesOfPhrase == 0 || answer.said == nil && !answer.isFixed && answer.hunch == nil { firstTake = take; takesOfPhrase = 0 }
        takesOfPhrase += 1
        self.take = take; show(answer)
        output?.keep(take, tune: tune, reply: answer)
        if answer.isFixed { takesOfPhrase = 0 }
    }
    private func show(_ answer: Reply) {
        reply = answer; reading = answer.reading ?? reading; isAnswering = false
        facts = reading?.accuracy.flatMap { $0.of > 4 ? Self.facts($0) : nil } ?? ""
        choices = choices(for: answer)
        speak(answer.say, then: answer.demonstration)
        onChange?()
    }
    private func finishDuet(_ take: Take) {
        let result = Teacher.read(take); reading = result; isFollowingChords = false; reply = nil
        duet = duet.map { note in var n = note; n.start -= take.startedAt; n.end -= take.startedAt; return n }.filter { $0.end > $0.start }
        let rounds = result.events.count / max(1, joinedLoop), now = accompanist.map { Int((60 / $0.secondsPerBeat).rounded()) } ?? joinedBPM
        accompanist = nil
        let line: String
        if rounds < 1 { line = "I lost you there. Start from the first chord and I’ll find you." }
        else {
            let times = rounds == 1 ? "Once round." : rounds == 2 ? "Twice round." : "\(Self.count(rounds).capitalizedFirst) times round."
            line = times + (abs(now - joinedBPM) > 4 ? " You drifted from \(joinedBPM) to \(now), and I came with you." : " You held \(now) all the way, so I could play freely.")
        }
        choices = []
        if canJoin(result) { choices.append(.init(id: .joinIn, title: "Go round again", isMain: true)) }
        if !duet.isEmpty { choices.append(.init(id: .hearBoth, title: "Hear us both", isMain: false)) }
        choices.append(.init(id: .asPlayed, title: "You, as played", isMain: false))
        output?.keep(take, tune: nil, reply: nil)
        speak(line, then: nil); onChange?()
    }

    private func choices(for answer: Reply) -> [LessonChoice] {
        var list: [LessonChoice] = []
        func add(_ id: LessonChoice.Action, _ title: String, main: Bool = false) { list.append(.init(id: id, title: title, isMain: main)) }
        if answer.asksIfMeant { add(.meantIt, "I meant it", main: true); add(.gotAway, "It got away from me") }
        if let demo = answer.demonstration { add(.hearIt, demo.title, main: true) }
        if answer.isFixed, answer.next != nil { add(.nextThing, "What’s next to fix?", main: true) }
        if tune == nil, answer.demonstration == nil, !answer.asksIfMeant, let reading, canJoin(reading) {
            add(.joinIn, "Keep it going, I’ll join in", main: !list.contains(where: \.isMain))
        }
        if (reading?.events.count ?? 0) > 2 { add(.asPlayed, "You, as played") }
        if answer.isFixed, firstTake != nil, takesOfPhrase > 1 { add(.firstTry, "Your first try") }
        return list + (tune == nil ? [] : tuneChoices())
    }
    private func tuneChoices() -> [LessonChoice] {
        [.init(id: .howItGoes, title: "How it goes", isMain: false),
         .init(id: .nextKey, title: showsNextKey ? "Hide the next key" : "Show the next key", isMain: false)]
    }
    private func canJoin(_ reading: Reading) -> Bool {
        let count = reading.loop ?? reading.events.count
        guard (2...8).contains(count), reading.events.count >= count, let pulse = reading.pulse, pulse.confidence > 0.3 else { return false }
        return reading.events.prefix(count).allSatisfy { $0.chord != nil || $0.notes.count > 2 }
    }

    public func choose(_ action: LessonChoice.Action, at now: Double) {
        switch action {
        case .hearIt: if let demo = reply?.demonstration { play(demo, as: .init(demo, reply), at: now) }
        case .hearAnswer: if let demonstration { play(demonstration, as: .init(demonstration, reply), at: now) }
        case .asPlayed: if let take { play(Demonstration(title: "You", notes: take.notes.map(PlayedNote.init)), as: .asPlayed, at: now) }
        case .firstTry: if let firstTake { play(Demonstration(title: "Your first try", notes: firstTake.notes.map(PlayedNote.init)), as: .other, at: now) }
        case .hearBoth: if let take { play(Demonstration(title: "Both of us", notes: take.notes.map(PlayedNote.init) + duet), as: .asPlayed, at: now) }
        case .howItGoes: if let tune { play(tune.demonstration(), as: .tune, at: now) }
        case .meantIt, .gotAway: interrupt(); show(teacher.answer(meantIt: action == .meantIt))
        case .nextThing: if let next = reply?.next, let reading { interrupt(); takesOfPhrase = 1; firstTake = take; show(teacher.workOn(next, in: reading)) }
        case .nextKey:
            showsNextKey.toggle()
            if let i = choices.firstIndex(where: { $0.id == .nextKey }) { choices[i].title = showsNextKey ? "Hide the next key" : "Show the next key" }
        case .joinIn: if let reading { joinIn(over: reading) }
        }
        onChange?()
    }
    private func joinIn(over reading: Reading) {
        guard let player = Accompanist(over: reading) else { return }
        interrupt(); accompanist = player; isFollowingChords = true
        joinedBPM = Int((60 / player.secondsPerBeat).rounded()); joinedLoop = max(1, reading.loop ?? reading.events.count)
        take = nil; reply = nil; duet = []; choices = []; facts = ""
        speak("Go round again. I’ll play over the top, wherever you take it.", then: nil)
    }

    // MARK: Speaking and playing

    /// Stop whatever the teacher is doing.
    public func interrupt() {
        ticket += 1; playAt = nil; playsAfterSpeech = false; demonstration = nil
        output?.stopSpeaking(); output?.stopAccompanying(); stopPerformance()
        if isThinking { isThinking = false; output?.cancelModel() }
    }
    private func stopPerformance() { performance = nil; output?.stopPerforming() }
    private func speak(_ text: String, then demo: Demonstration?) {
        ticket += 1; say = text; demonstration = demo; playsAfterSpeech = demo != nil; playAt = nil
        output?.stopSpeaking(); output?.speak(text, ticket: ticket)
    }
    public func finishedSpeaking(_ ticket: Int, at now: Double) {
        guard ticket == self.ticket, playsAfterSpeech, !isListening else { return }
        playsAfterSpeech = false; playAt = now + 0.25
    }
    private func play(_ demo: Demonstration, as what: Performance.What, at now: Double) {
        guard let first = demo.notes.map(\.start).min(), !isListening else { return }
        let kept = demonstration
        ticket += 1; playAt = nil; playsAfterSpeech = false; output?.stopSpeaking(); stopPerformance(); demonstration = kept
        let notes = demo.notes.map { note in var n = note; n.start -= first; n.end -= first; return n }.sorted { $0.start < $1.start }
        let start = now + 0.08
        performance = Performance(notes: notes, start: start, end: start + (notes.map(\.end).max() ?? 0), what: what)
        output?.perform(notes, start: start); onChange?()
    }

    // MARK: Questions

    /// The pedal, the lowest key or the button went down. The question belongs to this moment.
    public func holdToAsk(at now: Double) {
        guard !isHearingQuestion else { return }
        question = context(at: now)
        if isListening { output?.stopAccompanying() } else { interrupt(); if reply != nil || unremarked != nil { unremarked = take } }
        isHearingQuestion = true; onChange?(); output?.startHearingQuestion()
    }
    public func releaseAsk() { guard isHearingQuestion else { return }; output?.stopHearingQuestion() }
    /// What was understood, once they let go. Empty if nothing was.
    public func heardQuestion(_ text: String, at now: Double) {
        guard isHearingQuestion else { return }
        isHearingQuestion = false
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines), about = question; question = nil
        if !words.isEmpty { return ask(words, about: about ?? context(at: now)) }
        isAnswering = false
        // Nothing was said, so the lesson carries on where it was.
        if !isListening, let take = unremarked {
            unremarked = nil
            if let reply { choices = choices(for: reply) } else if isFollowingChords { finishDuet(take) } else { remark(on: take) }
        }
        onChange?()
    }
    public func ask(_ text: String, at now: Double) {
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !words.isEmpty { ask(words, about: context(at: now)) }
    }
    private func ask(_ words: String, about context: Context) {
        if !isListening { interrupt() } else if isThinking { output?.cancelModel() }
        unremarked = nil; isAnswering = true; isThinking = false; spokenAnswer = nil; facts = ""; choices = []
        if let answer = Questions.answer(words, about: context.reading, tune: context.tune, bar: context.bar) {
            return deliver(answer.say, answer.demonstration)
        }
        isThinking = true; say = "Let me think."
        output?.askModel(words, about: Self.describe(context)); onChange?()
    }
    /// The answer appears at once. If they are playing, the sound waits until their hands rest.
    private func deliver(_ text: String, _ demo: Demonstration?) {
        isThinking = false
        if isListening { spokenAnswer = (text, demo); say = text; onChange?() } else { present(text, demo) }
    }
    private func present(_ text: String, _ demo: Demonstration?) {
        isAnswering = true; reply = nil
        choices = demo.map { [.init(id: .hearAnswer, title: $0.title, isMain: true)] } ?? []
        if (take?.notes.count ?? 0) > 2 { choices.append(.init(id: .asPlayed, title: "You, as played", isMain: false)) }
        speak(text, then: demo); onChange?()
    }
    /// The language model's words so far.
    public func modelIsSaying(_ text: String) { guard isThinking, !text.isEmpty else { return }; say = text; onChange?() }
    /// Its whole answer, with anything it wants to play.
    public func modelAnswered(_ text: String, playing demo: Demonstration?) { guard isThinking else { return }; deliver(text, demo) }

    private func context(at now: Double) -> Context {
        guard isListening else { return Context(reading: reading, tune: tune, bar: reply?.said?.bar) }
        let heard = recorder.soFar(at: now)
        if let tune {
            let melody = Self.melody(of: heard, above: split)
            return Context(reading: melody.notes.count > 4 ? Teacher.read(melody, tune: tune) : nil, tune: tune, bar: tuneNote.map { tune.melody[$0].bar })
        }
        return Context(reading: heard.notes.isEmpty ? nil : Teacher.read(heard), tune: nil, bar: nil)
    }

    // MARK: Words

    static func count(_ n: Int) -> String { ["no", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten"].indices.contains(n) ? ["no", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten"][n] : String(n) }
    static func facts(_ a: Accuracy) -> String {
        var parts = [a.right == a.of ? "All \(a.of) notes right" : "\(a.right) of \(a.of) notes right", "steady to within \(a.steadiness) ms"]
        if a.stops > 0 { parts.append("\(count(a.stops)) \(a.stops == 1 ? "stop" : "stops")") }
        if a.wentBack > 0 { parts.append("went back \(a.wentBack == 1 ? "once" : a.wentBack == 2 ? "twice" : count(a.wentBack) + " times")") }
        return parts.joined(separator: ", ")
    }
    /// The facts behind a question, for the language model. It is told what happened, not asked to judge.
    static func describe(_ context: Context) -> String {
        var lines: [String] = []
        func f(_ value: Double) -> String { String(format: "%.2f", value) }
        if let tune = context.tune {
            lines.append("They are learning \(tune.name) by \(tune.composer), \(Int(tune.beatsPerBar)) beats in a bar\(context.bar.map { ", and were in bar \($0 + 1)" } ?? "").")
            let near = tune.melody.filter { note in context.bar.map { abs(note.bar - $0) < 3 } ?? true }
            lines.append("Printed melody as name@bar.beat: " + near.map { "\(Note.name($0.pitch))@\($0.bar + 1).\(f($0.beat - Double($0.bar) * tune.beatsPerBar + 1))" }.joined(separator: " "))
        }
        guard let reading = context.reading, !reading.events.isEmpty else { lines.append("They have not played anything yet."); return lines.joined(separator: "\n") }
        if let pulse = reading.pulse, pulse.confidence > 0.25 { lines.append("Beat heard: about \(pulse.bpm) a minute.") }
        if let a = reading.accuracy { lines.append("Accuracy: \(facts(a)).") }
        lines.append("What they played, as seconds: notes (loudness of 127) [chord]:")
        lines += reading.events.suffix(40).map { event in
            "\(f(event.time)): " + event.notes.map { "\(Note.name($0.pitch))\(reading.canJudgeTouch ? "(\($0.loudness))" : "")" }.joined(separator: " ") + (event.chord.map { " [\($0)]" } ?? "")
        }
        let found = reading.findings.prefix(6).map { "\($0.place): \($0.evidence)" }
        if !found.isEmpty { lines.append("Measured: " + found.joined(separator: "; ") + ".") }
        if !reading.canJudgeTouch { lines.append("This keyboard doesn't report loudness, so say nothing about touch.") }
        return lines.joined(separator: "\n")
    }
}

extension LessonSession.Performance.What {
    init(_ demo: Demonstration, _ reply: Reply?) {
        // The corrected take can be drawn over the original only when it runs at the same speed.
        if let corrected = reply?.corrected, corrected.count == demo.notes.count, let a = corrected.map(\.end).max(), let b = demo.notes.map(\.end).max(), abs(a - b) < 0.3 { self = .corrected }
        else if demo.notes.contains(where: { $0.tuneNote != nil }) { self = .tune } else { self = .other }
    }
}
extension String { var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() } }
