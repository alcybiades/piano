import XCTest
@testable import PianoCore

final class TeacherTests: XCTestCase {
    private var player = SimulatedPlayer(seed: 1)
    private let pop = SimulatedPlayer.pop, amen = SimulatedPlayer.amen

    // MARK: Playing freely

    func testSaysOneThingAndPlaysItBackWithOnlyThatChanged() throws {
        var teacher = Teacher()
        let take = player.play(pop, off: [2: 0.18]), reply = teacher.hear(take)
        XCTAssertEqual(reply.say, "The third chord came in late.")
        XCTAssertEqual(reply.demonstration?.title, "You, with the third chord on time")
        let corrected = try XCTUnwrap(reply.corrected)
        XCTAssertEqual(corrected.count, take.notes.count)
        for note in corrected {
            let heard = take.notes[try XCTUnwrap(note.heard)]
            XCTAssertEqual(note.pitch, heard.pitch); XCTAssertEqual(note.loudness, heard.loudness)
            XCTAssertEqual(note.changed, reply.reading!.events[2].notes.contains(heard))
            XCTAssertEqual(note.start, heard.start - (note.changed ? 0.18 : 0), accuracy: 0.03)
        }
    }
    func testFixedOrLetGoAfterThreeTries() {
        var teacher = Teacher()
        _ = teacher.hear(player.play(pop, off: [2: 0.2]))
        let closer = teacher.hear(player.play(pop, off: [2: 0.12]))
        XCTAssertEqual(closer.say, "Closer. Take only this corner, slowly.")
        XCTAssertLessThan(closer.demonstration!.notes.count, closer.corrected!.count + 1)
        let fixed = teacher.hear(player.play(pop))
        XCTAssertTrue(fixed.isFixed); XCTAssertEqual(fixed.say, "There. The third chord landed with the others.")

        teacher = Teacher()
        let tries = (0..<4).map { _ in teacher.hear(player.play(pop, off: [2: 0.2])) }
        XCTAssertTrue(tries[1].say.hasPrefix("Not yet.")); XCTAssertTrue(tries[2].say.hasPrefix("Not yet."))
        XCTAssertTrue(tries[3].say.hasPrefix("Leave that one for today."))
    }
    func testDoubtfulSlipIsHeardAgainFirst() {
        var teacher = Teacher()
        let first = teacher.hear(player.play(amen, off: [2: 0.1]))
        XCTAssertEqual(first.say, "Play that once more. I want to check something.")
        XCTAssertNil(first.said); XCTAssertEqual(first.hunch?.event, 2)
        XCTAssertNil(teacher.hear(player.play(amen)).said)
        _ = teacher.hear(player.play(pop, off: [2: 0.1]))
        XCTAssertEqual(teacher.hear(player.play(pop, off: [2: 0.1])).said?.event, 2)
    }
    func testAsksAboutAWaitBeforeTheEnding() throws {
        var teacher = Teacher()
        let reply = teacher.hear(player.play(amen, off: [4: 0.25]))
        XCTAssertTrue(reply.asksIfMeant); XCTAssertNil(reply.demonstration)
        let longer = try XCTUnwrap(teacher.answer(meantIt: true))
        XCTAssertGreaterThan(longer.corrected!.map(\.start).max()!, reply.reading!.events[4].time + 0.1)
        XCTAssertNil(teacher.answer(meantIt: true), "Already answered")
        let again = teacher.hear(player.play(amen, off: [4: 0.35]))
        XCTAssertNil(again.said); XCTAssertTrue(again.say.hasPrefix("You took your time"))
    }
    func testHabitIsOneThingToSay() {
        var teacher = Teacher()
        let reply = teacher.hear(player.play(pop + pop + pop, off: [2: 0.14, 6: 0.14, 10: 0.14]))
        XCTAssertEqual(reply.say, "Each time round, the third chord comes in late.")
        XCTAssertEqual(reply.reading?.loop, 4)
        let starts = Cluster.group(reply.corrected!).map(\.time)
        for i in [2, 6, 10] { XCTAssertEqual(starts[i] - starts[i - 1], 0.66, accuracy: 0.04) }
    }
    func testHabitThatStartsInTheSecondRoundIsFixedWhereItHappens() {
        let reading = Reading(player.play(pop + pop + pop, off: [6: 0.16, 10: 0.16])), habit = reading.findings.first { $0.habit == 2 }
        XCTAssertEqual(habit?.event, 6)
        let starts = Cluster.group(reading.corrected(habit!)).map(\.time)
        XCTAssertEqual(starts[2], reading.events[2].time, accuracy: 0.001)
        XCTAssertEqual(starts[6] - starts[5], 0.66, accuracy: 0.05)
    }
    func testSpeedingUp() {
        var teacher = Teacher()
        let reply = teacher.hear(player.play(pop + amen, drift: -0.3))
        XCTAssertEqual(reply.said?.kind, .speeding)
        let gaps = zip(Cluster.group(reply.corrected!).map(\.time).dropFirst(), Cluster.group(reply.corrected!).map(\.time)).map { $0 - $1 }
        XCTAssertLessThan(gaps.max()! - gaps.min()!, 0.06)
    }

    // MARK: What the source can hear

    func testNeverJudgesTouchItCannotHear() {
        var buried = player.play(amen, top: 45, rest: 75)
        XCTAssertEqual(Reading(buried).findings.first?.kind, .buried)
        buried.source = NoteSource(name: "Microphone", cannotHear: [.loudness])
        XCTAssertFalse(Reading(buried).canJudgeTouch)
        XCTAssertFalse(Reading(buried).findings.contains { $0.kind == .buried })
        XCTAssertFalse(Questions.facts(about: Reading(buried)).contains("loudness"))
        for i in buried.notes.indices { buried.notes[i].loudness = 64 }
        buried.source = .midi
        XCTAssertFalse(Reading(buried).canJudgeTouch, "A keyboard with one fixed loudness")
    }
    func testDoubtfulNotesCarryLessWeight() {
        var take = player.play(pop, off: [2: 0.18])
        for i in take.notes.indices { take.notes[i].certainty = 0.3 }
        var teacher = Teacher()
        XCTAssertNil(teacher.hear(take).said)
    }
    func testTooLittleToGoOn() {
        var teacher = Teacher()
        for take in [Take(notes: []), player.play([[60]]), player.play([[60], [62]])] {
            XCTAssertEqual(teacher.hear(take).say, "I need a little more than that. Play me a phrase.")
            XCTAssertTrue(teacher.hear(take, tune: .odeToJoy).say.hasPrefix("I couldn’t find that"))
            _ = Questions.facts(about: Reading(take)); _ = Questions.answer("what key is this", about: Reading(take))
        }
    }

    // MARK: A known tune

    func testBuiltInTunes() {
        XCTAssertEqual(Tune.odeToJoy.barCount, 16); XCTAssertEqual(Tune.minuetInG.barCount, 16)
        for tune in Tune.builtIn {
            XCTAssertEqual(tune.melody.last.map { $0.beat + $0.length }, 16 * tune.beatsPerBar)
            XCTAssertEqual(tune.leftHand.last.map { $0.beat + $0.length }, 16 * tune.beatsPerBar)
        }
    }
    func testAccuracyInATune() {
        var teacher = Teacher()
        let ode = Tune.odeToJoy
        let reply = teacher.hear(player.play(ode, .init(uneven: 0.005, wrong: [20: 62], range: 0...29)).take, tune: ode)
        XCTAssertEqual(reply.say, "Bar 6, beat 2: it’s F, and you played D.")
        XCTAssertEqual(reply.reading?.accuracy?.right, 29); XCTAssertEqual(reply.reading?.accuracy?.of, 30)
        XCTAssertNil(reply.corrected)
        XCTAssertTrue(reply.demonstration!.notes.contains { $0.tuneNote == 20 && $0.changed && $0.pitch == ode.melody[20].pitch })
        XCTAssertTrue(reply.demonstration!.notes.contains { $0.part == .teacher })
        let fixed = teacher.hear(player.play(ode, .init(uneven: 0.005)).take, tune: ode)
        XCTAssertTrue(fixed.isFixed); XCTAssertEqual(fixed.reading?.accuracy?.summary.prefix(20), "All 62 notes right, ")
    }
    func testGoalWaitsUntilTheyPlayThatPart() {
        var teacher = Teacher()
        let ode = Tune.odeToJoy
        XCTAssertEqual(teacher.hear(player.play(ode, .init(pause: [30: 1], range: 15...45)).take, tune: ode).said?.kind, .pause)
        XCTAssertFalse(teacher.hear(player.play(ode, .init(range: 0...13)).take, tune: ode).isFixed)
    }
    func testGoingBackAndSelfCorrection() {
        let ode = Tune.odeToJoy
        let reading = Reading(player.play(ode, .init(back: [18: 15], slip: 26, range: 0...29)).take, tune: ode)
        XCTAssertEqual(reading.accuracy?.wentBack, 1); XCTAssertEqual(reading.accuracy?.right, 30)
        XCTAssertTrue(reading.findings.contains { $0.kind == .slip && $0.tuneNote == 26 && $0.quiet != nil })
        XCTAssertEqual(reading.findings.first?.kind, .brokeOff)
    }

    // MARK: Playing along

    func testLeftHandWaitsAndFollows() {
        let ode = Tune.odeToJoy
        var accompanist = Accompanist(tune: ode)
        let first = accompanist.hear([64], at: 0)
        XCTAssertEqual(first.now.map(\.pitch), [48]); XCTAssertEqual(first.tuneNote, 0); XCTAssertEqual(first.soon, [])
        for i in 1..<8 { _ = accompanist.hear([ode.melody[i].pitch], at: Double(i) * 0.8) }
        XCTAssertEqual(accompanist.secondsPerBeat, 0.8, accuracy: 0.02)
        XCTAssertFalse(accompanist.hear([30], at: 6.5).isInPlace)
    }
    func testPlaysOverTheirChords() throws {
        let reading = Reading(player.play(pop + pop, uneven: 0.005))
        var accompanist = try XCTUnwrap(Accompanist(over: reading)), played = 0
        for (i, chord) in (pop + pop + pop).enumerated() {
            let step = accompanist.hear(chord, at: Double(i) * 0.7)
            XCTAssertTrue(step.isInPlace); XCTAssertNil(step.tuneNote)
            for cue in step.now + step.soon {
                XCTAssertTrue(chord.contains { $0 % 12 == cue.pitch % 12 }); XCTAssertGreaterThan(cue.pitch, chord.max()!)
                played += 1
            }
        }
        XCTAssertGreaterThan(played, 20)
        XCTAssertTrue(accompanist.afterwards(player.play(pop + pop + pop, beat: 0.7)).say.hasPrefix("Three times round. You slowed down from 91 to 86 beats a minute"))
        XCTAssertNil(Accompanist(over: Reading(player.play(SimulatedPlayer.sixNotes))))
    }

    // MARK: Questions

    func testQuestionsAboutTheirPlaying() {
        let reading = Reading(player.play(pop))
        func ask(_ question: String) -> Questions.Answer? { Questions.answer(question, about: reading) }
        XCTAssertEqual(ask("What key is this?")?.say, "It sounds like C major.")
        XCTAssertEqual(ask("Which chords did I play?")?.say, "C, G over B, A minor, then F.")
        XCTAssertEqual(ask("What would that sound like in minor?")?.demonstration?.notes.filter(\.changed).map { $0.pitch % 12 }.contains(3), true)
        XCTAssertEqual(ask("What could come next?")?.say, "Try G seven, then home to C.")
        XCTAssertEqual(ask("Can I hear just the bass?")?.demonstration?.notes.map(\.pitch), [48, 47, 45, 41])
        XCTAssertEqual(ask("What was that chord?")?.say, "F: F, A, C.")
        XCTAssertEqual(ask("Was that steady?")?.say, "About \(reading.pulse!.bpm) beats a minute. Even all the way.")
        XCTAssertEqual(ask("Play me again")?.demonstration?.title, "You, as played")
        XCTAssertNil(ask("Why does that sound sad?"))
        XCTAssertNil(Questions.answer("What key is this?", about: nil))
    }
    func testQuestionsAboutATune() {
        let minuet = Tune.minuetInG
        func ask(_ question: String, bar: Int? = nil) -> Questions.Answer? { Questions.answer(question, about: nil, tune: minuet, bar: bar) }
        XCTAssertEqual(ask("How does this bar go?", bar: 4)?.demonstration?.title, "Play bar 5")
        XCTAssertEqual(Set(ask("How does this bar go?", bar: 4)!.demonstration!.notes.compactMap(\.tuneNote).map { minuet.melody[$0].bar }), [4, 5])
        XCTAssertEqual(ask("What notes are in measure seven?")?.say, "Bar 7: F♯, G, A, B, G.")
        XCTAssertEqual(ask("Show me the left hand slowly")?.demonstration?.notes.allSatisfy { $0.tuneNote == nil }, true)
        XCTAssertEqual(ask("How does it go?")?.demonstration?.title, "How it goes")
        XCTAssertNil(ask("Why is it called a minuet?"))
        XCTAssertTrue(Questions.facts(about: nil, tune: minuet, bar: 2).contains("\"barTheyAreIn\":3"))
    }

    func testTeacherAndReadingsCanBeSaved() throws {
        var teacher = Teacher()
        let reply = teacher.hear(player.play(pop, off: [2: 0.18]))
        XCTAssertEqual(try JSONDecoder().decode(Reply.self, from: JSONEncoder().encode(reply)), reply)
        XCTAssertEqual(try JSONDecoder().decode(Teacher.self, from: JSONEncoder().encode(teacher)), teacher)
    }
}
