import XCTest
@testable import PianoCore

/// Whole lessons with an invented student and a clock that only moves when the test says so.
final class LessonSessionTests: XCTestCase {
    private final class Room: LessonOutput {
        var said: [String] = [], tickets: [Int] = [], performed: [[PlayedNote]] = [], along: [PlayedNote] = []
        var questions: [(String, String)] = [], kept: [(Take, Reply?)] = [], log: [String] = []
        func speak(_ text: String, ticket: Int) { said.append(text); tickets.append(ticket); log.append("speak") }
        func stopSpeaking() { log.append("hush") }
        func perform(_ notes: [PlayedNote], start: Double) { performed.append(notes); log.append("perform") }
        func stopPerforming() { log.append("stop") }
        func accompany(_ notes: [PlayedNote]) { along += notes }
        func stopAccompanying() { log.append("stop along") }
        func startHearingQuestion() { log.append("microphone on") }
        func stopHearingQuestion() { log.append("microphone off") }
        func askModel(_ question: String, about facts: String) { questions.append((question, facts)) }
        func cancelModel() { log.append("cancel") }
        func keep(_ take: Take, tune: Tune?, reply: Reply?) { kept.append((take, reply)) }
    }
    private let room = Room(), session = LessonSession()
    private var now = 100.0
    override func setUp() { session.output = room }

    /// Plays the notes and lets time run on afterwards.
    private func play(_ notes: [HeardNote], then rest: Double = 4) {
        for event in MadeUpStudent.events(for: notes, from: now + 0.2) { run(to: event.time); session.hear(event) }
        run(to: now + rest)
    }
    private func run(to time: Double) { while now + 0.01 < time { now += 0.01; session.tick(at: now) }; now = max(now, time) }
    private func finishSpeaking() { session.finishedSpeaking(room.tickets.last ?? -1, at: now); run(to: now + 0.3) }
    private var late: [[HeardNote]] { MadeUpStudent.all[0].takes }

    func testOneRemarkThenTheirOwnTakeCorrected() throws {
        play(late[0])
        XCTAssertFalse(session.isListening)
        XCTAssertEqual(room.said, ["The third chord came in late."])
        XCTAssertTrue(room.performed.isEmpty, "The sound waits for the words")
        finishSpeaking()
        let played = try XCTUnwrap(room.performed.first), mine = try XCTUnwrap(session.take?.notes)
        XCTAssertEqual(played.count, mine.count)
        XCTAssertEqual(played.map(\.pitch).sorted(), mine.map(\.pitch).sorted())
        XCTAssertEqual(session.performance?.what, .corrected)
        XCTAssertEqual(session.choices.first?.isMain, true)
    }
    func testFixingItIsNoticed() {
        for take in late { play(take) }
        XCTAssertEqual(session.reply?.isFixed, true)
        XCTAssertTrue(session.choices.contains { $0.id == .firstTry })
        XCTAssertEqual(room.kept.count, 3)
    }
    func testPlayingInterruptsTheTeacher() {
        play(late[0]); finishSpeaking()
        XCTAssertNotNil(session.performance)
        room.log = []
        session.hear(.noteOn(key: 1, pitch: 60, loudness: 70, time: now))
        XCTAssertNil(session.performance); XCTAssertTrue(session.isListening)
        XCTAssertTrue(room.log.contains("stop") && room.log.contains("hush"))
        // Words that finish late must not start anything.
        let performed = room.performed.count
        session.finishedSpeaking(room.tickets.last!, at: now); run(to: now + 1)
        XCTAssertEqual(room.performed.count, performed)
    }
    func testNothingIsSaidWhileTheyPlay() {
        let notes = late[0]
        for event in MadeUpStudent.events(for: notes, from: now) { run(to: event.time); session.hear(event); XCTAssertTrue(room.said.isEmpty) }
    }
    func testLeftHandFollowsATune() {
        let tune = Tune.odeToJoy
        session.open(tune)
        XCTAssertEqual(session.nextTuneNote, 0)
        play(MadeUpStudent.play(tune, upTo: 14))
        let first = room.along.first
        XCTAssertEqual(first?.pitch, tune.leftHand.first?.pitch)
        XCTAssertGreaterThan(room.along.count, 5)
        XCTAssertEqual(session.reading?.accuracy?.right, 15)
        XCTAssertFalse(session.facts.isEmpty)
    }
    func testAskingWhilePlayingWaitsForTheirHands() {
        session.open(.odeToJoy)
        for event in MadeUpStudent.events(for: MadeUpStudent.play(.odeToJoy, upTo: 9), from: now + 0.1) { run(to: event.time); session.hear(event) }
        session.holdToAsk(at: now)
        XCTAssertTrue(room.log.contains("microphone on"))
        session.releaseAsk()
        session.hear(.noteOn(key: 1, pitch: 60, loudness: 70, time: now))
        session.heardQuestion("How does this bar go?", at: now)
        XCTAssertTrue(session.isAnswering); XCTAssertTrue(session.isListening)
        XCTAssertTrue(room.said.isEmpty, "The answer is written at once, but not spoken over them")
        session.hear(.noteOff(key: 1, time: now + 0.2)); run(to: now + 0.9)
        XCTAssertFalse(session.isListening)
        XCTAssertEqual(room.said.count, 1)
        finishSpeaking()
        XCTAssertEqual(room.performed.count, 1)
    }
    func testSayingNothingBringsTheRemarkBack() {
        for event in MadeUpStudent.events(for: late[0], from: now + 0.1) { run(to: event.time); session.hear(event) }
        session.holdToAsk(at: now); run(to: now + 4)
        XCTAssertFalse(session.isListening); XCTAssertTrue(room.said.isEmpty)
        session.releaseAsk(); session.heardQuestion("", at: now)
        XCTAssertEqual(room.said, ["The third chord came in late."])
    }
    func testOpenQuestionsGoToTheModelWithTheFacts() {
        play(late[0])
        session.ask("Why does that sound hopeful?", at: now)
        XCTAssertTrue(session.isThinking)
        XCTAssertEqual(room.questions.count, 1)
        XCTAssertTrue(room.questions[0].1.contains("[C]"), room.questions[0].1)
        let demo = Demonstration(title: "Without the F", notes: [PlayedNote(pitch: 60, start: 0, end: 1, loudness: 70, part: .teacher)])
        session.modelAnswered("The last chord leans back towards the first.", playing: demo)
        finishSpeaking()
        XCTAssertEqual(room.performed.last?.count, 1)
        XCTAssertEqual(session.choices.first?.title, "Without the F")
    }
    func testPlayingCancelsAQuestion() {
        play(late[0]); session.ask("Why does that sound hopeful?", at: now)
        session.hear(.noteOn(key: 1, pitch: 60, loudness: 70, time: now))
        XCTAssertTrue(room.log.contains("cancel")); XCTAssertFalse(session.isThinking)
        let said = session.say
        session.modelAnswered("Too late.", playing: nil)
        XCTAssertEqual(session.say, said)
    }
    func testJoiningInOverTheirChords() {
        let rounds = MadeUpStudent.all[1].takes
        play(rounds[0]); play(rounds[1])
        XCTAssertTrue(session.choices.contains { $0.id == .joinIn }, session.say)
        session.choose(.joinIn, at: now)
        XCTAssertTrue(session.isFollowingChords)
        room.along = []
        play(rounds[1])
        XCTAssertGreaterThan(room.along.count, 4)
        XCTAssertTrue(room.along.allSatisfy { $0.pitch > 67 }, "Its tune stays above their chords")
        XCTAssertFalse(session.isFollowingChords)
        XCTAssertTrue(session.say.contains("round"))
    }
    func testThePageDrawsEveryState() {
        let size = CGSize(width: 1100, height: 420)
        play(late[0])
        let page = LessonPage.draw(session, size: size, now: now).page
        let blue = page.marks.filter { $0.color == .pencil }
        XCTAssertGreaterThan(blue.count, 4)
        session.open(.minuetInG)
        XCTAssertGreaterThan(LessonPage.draw(session, size: size, now: now).page.marks.count, 100)
    }
    func testTheirNotesAreKept() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("lesson-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let workspace = try Workspace(root: root); var record = LessonRecord()
        play(late[0]); record.add(try XCTUnwrap(room.kept.first).0, tune: nil, reply: room.kept[0].1)
        try workspace.save(record)
        let file = try XCTUnwrap(FileManager.default.contentsOfDirectory(at: workspace.lessonsURL, includingPropertiesForKeys: nil).first)
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
        XCTAssertEqual(try decoder.decode(LessonRecord.self, from: Data(contentsOf: file)).entries.first?.take.notes.count, 16)
    }
}
