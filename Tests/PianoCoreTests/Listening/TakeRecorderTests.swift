import XCTest
@testable import PianoCore

final class TakeRecorderTests: XCTestCase {
    private func on(_ pitch: Int, _ time: Double) -> NoteEvent { .noteOn(key: pitch, pitch: pitch, loudness: 70, time: time) }
    private func off(_ pitch: Int, _ time: Double) -> NoteEvent { .noteOff(key: pitch, time: time) }

    func testTakeCountsFromItsFirstNote() {
        var recorder = TakeRecorder(source: .midi)
        XCTAssertNil(recorder.endsAt())
        for event in [on(60, 100), on(64, 100.02), off(60, 100.5), off(64, 100.6)] { recorder.hear(event) }
        let take = recorder.finish(at: 102)
        XCTAssertEqual(take.startedAt, 100)
        XCTAssertEqual(take.notes.map(\.pitch), [60, 64]); XCTAssertEqual(take.notes.map(\.id), [0, 1])
        XCTAssertEqual(take.notes[1].start, 0.02, accuracy: 1e-9); XCTAssertEqual(take.notes[1].end, 0.6, accuracy: 1e-9)
        XCTAssertTrue(recorder.isEmpty)
    }
    func testWaitsTwoOfThePlayersOwnBeats() throws {
        var slow = TakeRecorder(source: .midi), quick = TakeRecorder(source: .midi)
        for i in 0..<4 {
            slow.hear(on(60 + i, Double(i))); slow.hear(off(60 + i, Double(i) + 0.9))
            quick.hear(on(60 + i, Double(i) * 0.3)); quick.hear(off(60 + i, Double(i) * 0.3 + 0.2))
        }
        XCTAssertEqual(try XCTUnwrap(slow.endsAt()), 3.9 + 2, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(quick.endsAt()), 1.1 + 1.1, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(quick.endsAt(following: true)), 1.1 + 3, accuracy: 1e-9)
        quick.hear(on(72, 1.5))
        XCTAssertNil(quick.endsAt(), "A held key is still playing")
    }
    func testSameKeyAgainEndsTheFirstNote() {
        var recorder = TakeRecorder(source: .midi)
        for event in [on(60, 0), on(60, 0.5), off(60, 1)] { recorder.hear(event) }
        let notes = recorder.finish(at: 3).notes
        XCTAssertEqual(notes.map(\.end), [0.5, 1])
    }
    func testLosingTheSourceEndsHeldNotesAndPedals() {
        var recorder = TakeRecorder(source: .midi)
        for event in [on(60, 1), .pedal(.sustain, down: true, time: 1.2), .lost(time: 2)] { recorder.hear(event) }
        XCTAssertFalse(recorder.isHolding)
        let take = recorder.finish(at: 5)
        XCTAssertEqual(take.notes[0].end, 1)
        XCTAssertEqual(take.pedals, [.init(pedal: .sustain, start: 1.2 - 1, end: 1)])
    }
    func testTakeSoFarKeepsListening() {
        var recorder = TakeRecorder(source: .midi)
        recorder.hear(on(60, 10))
        XCTAssertEqual(recorder.soFar(at: 10.4).notes[0].end, 0.4, accuracy: 1e-9)
        recorder.hear(off(60, 11))
        XCTAssertEqual(recorder.finish(at: 13).notes[0].end, 1)
    }
    func testDemonstrationBecomesAPlayableScore() throws {
        let score = try Demonstration(title: "You, as played", notes: [PlayedNote(pitch: 60, start: 2, end: 2.5, loudness: 70)]).score().validated()
        XCTAssertEqual(score.duration, 1, accuracy: 1e-9); XCTAssertEqual(score.notes[0].start, 0)
        XCTAssertEqual(score.notes[0].duration, 0.5)
    }
}
