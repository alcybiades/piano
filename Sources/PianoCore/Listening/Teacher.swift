import Foundation

/// Decides what to say after each take. At most one thing, and it stays with that thing until it's fixed or has had three tries.
public struct Teacher: Codable, Equatable, Sendable {
    private var last: Reading?
    private var goal: Finding?
    private var tries = 0
    /// The wait before the ending is theirs, on purpose.
    private var waitIsTheirs = false
    private var lastWait: Double?
    private var question: Finding?
    private var hunch: Finding?
    private var tuneID: String?
    private var tuneSpeed: Double?
    public init() {}

    /// The speed they last played the current tune at, for `Accompanist`.
    public var secondsPerBeat: Double? { tuneSpeed }

    /// Only looks. For questions asked while they're still playing.
    public static func read(_ take: Take, tune: Tune? = nil) -> Reading { tune.map { Reading(take, tune: $0) } ?? Reading(take) }

    private static func withheld(_ reading: Reading, except said: Finding? = nil) -> [Reply.Withheld] {
        reading.findings.filter { $0.id != said?.id }.map { finding in
            let why = finding.quiet ?? (finding.kind == said?.kind ? "One example of it is enough." : finding.severity < 0.4 ? "Too small to matter. People are not metronomes." : "True, but it can wait. One thing at a time.")
            return Reply.Withheld(finding: finding, why: why)
        }
    }
    private static func reply(_ reading: Reading, _ say: String, about finding: Finding? = nil) -> Reply {
        Reply(say: say, said: finding, withheld: withheld(reading, except: finding), reading: reading)
    }
    /// Says it, and plays their own take back with only that changed.
    private static func show(_ reading: Reading, _ finding: Finding, say: String? = nil) -> Reply {
        var reply = reply(reading, say ?? finding.say, about: finding)
        let notes = reading.corrected(finding)
        reply.demonstration = Demonstration(title: finding.kind == .brokeOff ? finding.label.capitalizedFirst : "You, \(finding.label)", notes: notes)
        reply.corrected = reading.tune == nil ? notes : nil
        return reply
    }
    private mutating func workOn(_ finding: Finding) { goal = finding; tries = 0 }

    // MARK: Playing freely

    public mutating func hear(_ take: Take) -> Reply {
        if tuneID != nil { self = Teacher() }
        var reading = Reading(take)
        let isSame = last.map { $0.isSamePhrase(as: reading) } ?? false
        if isSame, last?.pulse != nil { reading = Reading(take, before: last) }
        if !isSame { goal = nil; tries = 0; waitIsTheirs = false; hunch = nil; lastWait = nil }
        question = nil
        defer { last = reading }
        guard reading.events.count >= 3 else { return Reply(say: "I need a little more than that. Play me a phrase.", reading: reading) }
        if let goal { return check(goal, &reading) }

        let wait = reading.findings.first { $0.kind == .stretch && $0.severity >= 0.4 }
        if let wait {
            if waitIsTheirs {
                let i = reading.findings.firstIndex { $0.id == wait.id }!
                reading.findings[i].severity = 0; reading.findings[i].quiet = "You told me that is yours."
            } else if isSame, let lastWait, abs(lastWait - wait.amount) < 0.4 * lastWait {
                waitIsTheirs = true
                return Self.reply(reading, "You waited there again, by the same amount. I’ll take it as yours.", about: wait)
            }
        }
        guard let finding = reading.findings.first(where: { !$0.say.isEmpty && $0.severity * $0.confidence >= 0.3 && $0.severity >= 0.4 }) else {
            if waitIsTheirs, wait != nil { return Self.reply(reading, "You took your time, and everything before it held steady. That’s how it should feel.") }
            guard let pulse = reading.pulse, pulse.confidence > 0.5 else { return Self.reply(reading, "I heard you, but not a pulse I’d trust. Were you exploring, or is there a beat?") }
            return Self.reply(reading, "That was steady, at about \(pulse.bpm). Now try it slower. Slower is harder.")
        }
        if finding.kind == .stretch {
            lastWait = finding.amount; question = finding
            var reply = Self.reply(reading, finding.say, about: finding)
            reply.asksIfMeant = true
            return reply
        }
        // Not certain? Then ask to hear it again. A slip that doesn't come back was never worth a word.
        let cameBack = isSame && hunch?.kind == finding.kind && hunch?.event == finding.event
        if [.late, .early, .pause, .jump].contains(finding.kind), finding.habit == nil, finding.amount < 0.22, !cameBack {
            if hunch != nil, isSame {
                hunch = nil
                return Self.reply(reading, (reading.pulse?.confidence ?? 0) > 0.5 ? "That’s fine. What I was listening for didn’t come back." : "That’s fine. Carry on.")
            }
            hunch = finding
            var reply = Self.reply(reading, "Play that once more. I want to check something.", about: finding)
            reply.said = nil; reply.hunch = finding
            return reply
        }
        hunch = nil
        workOn(finding)
        return Self.show(reading, finding)
    }

    /// They're trying again, so listen for that one thing first.
    private mutating func check(_ goal: Finding, _ reading: inout Reading) -> Reply {
        func position(_ finding: Finding) -> Int { finding.habit ?? finding.event ?? 0 }
        let now = reading.findings.first { $0.kind == goal.kind && (goal.event == nil || abs(position($0) - position(goal)) <= 1) && $0.severity >= 0.4 }
        guard let now else {
            self.goal = nil; tries = 0
            var reply = Self.reply(reading, Self.praise(goal))
            reply.isFixed = true
            reply.next = reading.findings.first { !$0.say.isEmpty && $0.severity >= 0.4 && $0.kind != .stretch }
            return reply
        }
        guard let better = tryAgain(now) else { return Self.reply(reading, "Leave that one for today. It often settles overnight. Play me something you like.", about: now) }
        let corrected = reading.corrected(now), corner = now.event.map { reading.around($0, in: corrected) }
        var reply = Self.reply(reading, (better ? "Closer. " : "Not yet. ") + (corner == nil ? "Try it at half the speed." : "Take only this corner, slowly."), about: now)
        reply.demonstration = corner.map { Demonstration(title: "That corner, slowly", notes: $0.slowed(by: 1.6)) } ?? Demonstration(title: "You, at half speed", notes: corrected.slowed(by: 2))
        reply.corrected = corrected
        return reply
    }
    /// Whether it got better, or nil once it has had its three tries.
    private mutating func tryAgain(_ now: Finding) -> Bool? {
        tries += 1
        guard tries <= 2, let before = goal?.amount else { goal = nil; tries = 0; return nil }
        goal?.amount = now.amount
        return now.amount < before * 0.75
    }

    private static func praise(_ goal: Finding) -> String {
        let place = goal.place.capitalizedFirst
        switch goal.kind {
        case .late: return "There. \(place) landed with the others."
        case .early: return "There. You let \(goal.place) wait its turn."
        case .pause: return "You went straight through. \(place) is no longer a wall."
        case .buried: return "Now I hear the tune."
        case .speeding, .slowing: return "You held it. Same speed at the end as at the start."
        case .uneven: return "Much steadier. I could walk to that."
        case .ragged: return "Clean. All together that time."
        default: return "That fixed it. \(place) is right now."
        }
    }

    // MARK: A known tune

    /// The same manners, with a score to go by.
    public mutating func hear(_ take: Take, tune: Tune) -> Reply {
        if tuneID != tune.id { self = Teacher(); tuneID = tune.id }
        let reading = Reading(take, tune: tune, secondsPerBeat: tuneSpeed), accuracy = reading.accuracy!
        guard accuracy.of >= 5, Double(accuracy.right) >= Double(accuracy.of) * 0.4 else {
            return Reply(say: "I couldn’t find that in the tune. Start anywhere you like, and I’ll find you.", reading: reading)
        }
        tuneSpeed = reading.pulse?.secondsPerBeat
        let worst = reading.findings.first { $0.severity >= 0.4 }
        // Only judge the goal if they played that part again.
        if let goal, goal.tuneNote == nil || (accuracy.fromBar...accuracy.toBar).contains(goal.bar! + 1) {
            let now = reading.findings.first { $0.kind == goal.kind && (goal.tuneNote == nil || abs($0.tuneNote! - goal.tuneNote!) <= 2) && $0.severity >= 0.4 }
            guard let now else {
                self.goal = nil; tries = 0
                var reply = Self.reply(reading, Self.praiseInTune(goal))
                reply.isFixed = true; reply.next = worst
                return reply
            }
            guard let better = tryAgain(now) else { return Self.reply(reading, "Leave that one for today. It often settles overnight. Play the part you like best.", about: now) }
            var reply = Self.show(reading, now, say: (better ? "Closer. " : "Not yet. ") + "Take only this corner, slowly.")
            reply.demonstration = Demonstration(title: "That corner, slowly", notes: reading.corrected(now).slowed(by: 1.4))
            return reply
        }
        if let worst { workOn(worst); return Self.show(reading, worst) }
        guard accuracy.right == accuracy.of, accuracy.of > 8 else { return Self.reply(reading, "That held together well. Play it once more, softer.") }
        return Self.reply(reading, accuracy.reachedEnd ? "Every note, and steady all the way. Now play it softer, without letting it slow down." : "Every note right, up to bar \(accuracy.toBar). Carry on from there.")
    }

    private static func praiseInTune(_ goal: Finding) -> String {
        let bar = (goal.bar ?? 0) + 1
        switch goal.kind {
        case .wrong: return "That’s the right note now, in bar \(bar)."
        case .pause: return "You went straight through into bar \(bar)."
        case .brokeOff: return "You got through bar \(bar) without going back."
        case .runs: return "The running notes stayed inside the beat."
        case .drag: return "The quick notes kept up this time."
        case .limp: return "Even pairs. Much better."
        default: return "You held one speed from start to end."
        }
    }

    // MARK: The player answers

    /// After `asksIfMeant`: was the wait on purpose?
    public mutating func answer(meantIt: Bool) -> Reply? {
        guard let finding = question, let reading = last else { return nil }
        question = nil
        guard meantIt else { workOn(finding); return Self.show(reading, finding, say: "Then keep the beat going through it.") }
        waitIsTheirs = true
        let more = Reading.moved(reading.asPlayed, [.init(event: finding.event!, by: finding.error! * 0.7, andAfter: false)])
        var reply = Self.reply(reading, "Good. Then trust it, and wait longer. Here’s yours with more.", about: finding)
        reply.demonstration = Demonstration(title: "You, waiting longer", notes: more); reply.corrected = more
        return reply
    }

    /// Takes up `Reply.next`, or anything else from a reading.
    public mutating func workOn(_ finding: Finding, in reading: Reading) -> Reply {
        workOn(finding)
        return Self.show(reading, finding)
    }
}
