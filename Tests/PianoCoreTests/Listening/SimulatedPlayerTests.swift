import XCTest
@testable import PianoCore

/// How often the teacher is right, on many simulated players. The limits come from the prototype's results.
final class SimulatedPlayerTests: XCTestCase {
    /// Plays until the teacher stops asking to hear it again.
    private func remark(_ player: inout SimulatedPlayer, _ play: (inout SimulatedPlayer) -> Take) -> Reply {
        var teacher = Teacher(), reply = teacher.hear(play(&player))
        for _ in 0..<2 where reply.hunch != nil { reply = teacher.hear(play(&player)) }
        return reply
    }
    private func falseRate(uneven: Double, takes: Int = 1500) -> Double {
        var player = SimulatedPlayer(seed: 11), wrong = 0
        let phrases = [SimulatedPlayer.sixNotes, SimulatedPlayer.amen, SimulatedPlayer.pop + SimulatedPlayer.pop]
        for i in 0..<takes {
            let beat = player.random(0.45...0.9)
            if remark(&player, { $0.play(phrases[i % 3], beat: beat, uneven: uneven) }).said != nil { wrong += 1 }
        }
        print("uneven \(Int(uneven * 1000)) ms: false corrections in \(Double(wrong * 1000 / takes) / 10)% of phrases")
        return Double(wrong) / Double(takes)
    }

    func testRarelyAccusesInnocentPlayers() {
        XCTAssertLessThan(falseRate(uneven: 0.010), 0.005)
        XCTAssertLessThan(falseRate(uneven: 0.020), 0.03)
        XCTAssertLessThan(falseRate(uneven: 0.030), 0.11)
    }

    func testFindsALateNote() {
        for (late, limit) in [(0.2, 0.9), (0.3, 0.98), (0.4, 0.6)] {
            var player = SimulatedPlayer(seed: 5), found = 0
            for _ in 0..<500 {
                let beat = player.random(0.5...0.8), event = player.random(1...4)
                let reply = remark(&player) { $0.play(SimulatedPlayer.sixNotes, beat: beat, uneven: 0.012, off: [event: late * beat]) }
                if reply.said?.event == event, [.late, .pause].contains(reply.said?.kind) { found += 1 }
            }
            print("late by \(Int(late * 100))% of a beat: found \(found / 5)%")
            XCTAssertGreaterThan(Double(found) / 500, limit)
        }
    }

    func testFindsAHabitInChordsGoingRound() {
        var player = SimulatedPlayer(seed: 3), found = 0
        let chords = SimulatedPlayer.pop + SimulatedPlayer.pop + SimulatedPlayer.pop
        for _ in 0..<300 {
            let beat = player.random(0.55...0.8), position = player.random(1...3)
            let off = Dictionary(uniqueKeysWithValues: (0..<3).map { ($0 * 4 + position, 0.18 * beat) })
            if remark(&player, { $0.play(chords, beat: beat, uneven: 0.015, off: off) }).said?.habit == position { found += 1 }
        }
        print("habit: found \(found / 3)%")
        XCTAssertGreaterThan(Double(found) / 300, 0.93)
    }

    func testFollowsATuneThroughMistakes() {
        var player = SimulatedPlayer(seed: 8), notes = 0, live = 0, afterwards = 0, misses: [Double] = []
        for i in 0..<120 {
            let tune = Tune.builtIn[i % 2], back = player.random(10...24)
            var troubles = SimulatedPlayer.Troubles(uneven: 0.015, beat: tune.secondsPerBeat * player.random(0.8...1.3))
            troubles.pause = [player.random(3...28): player.random(0.6...1.5)]
            troubles.wrong = [player.random(3...28): player.random(58...76)]
            troubles.back = [back: back - player.random(1...7)]; troubles.slip = player.random(3...28)
            let (take, meant) = player.play(tune, troubles)
            var follower = Follower(items: tune.items, secondsPerBeat: tune.secondsPerBeat), expected: (item: Int, time: Double)?
            let heard = take.notes.map { note -> Follower.Heard in
                let heard = follower.hear([note.pitch], at: note.start)
                if let expected, heard.isHit, heard.item == expected.item, heard.moved == 1 { misses.append(abs(note.start - expected.time)) }
                expected = heard.isHit && heard.item + 1 < tune.melody.count ? (heard.item + 1, note.start + (tune.melody[heard.item + 1].beat - tune.melody[heard.item].beat) * follower.secondsPerBeat) : nil
                return heard
            }
            for (i, match) in follower.story().enumerated() where meant[i] != nil {
                notes += 1
                if heard[i].item == meant[i] { live += 1 }
                if match.tuneNote == meant[i] { afterwards += 1 }
            }
        }
        misses.sort()
        print("right place: \(live * 100 / notes)% live, \(afterwards * 100 / notes)% afterwards; next note within \(Int(misses[misses.count / 2] * 1000)) ms")
        XCTAssertGreaterThan(Double(live) / Double(notes), 0.86)
        XCTAssertGreaterThan(Double(afterwards) / Double(notes), 0.95)
        XCTAssertLessThan(misses[misses.count / 2], 0.027)
    }

    func testRarelyInventsAFaultInATune() {
        for (uneven, limit) in [(0.015, 0.01), (0.025, 0.04), (0.035, 0.12)] {
            var player = SimulatedPlayer(seed: 21), wrong = 0
            for i in 0..<133 {
                let tune = Tune.builtIn[i % 2]
                var teacher = Teacher()
                let take = player.play(tune, .init(uneven: uneven, beat: tune.secondsPerBeat * player.random(0.85...1.3))).take
                if teacher.hear(take, tune: tune).said != nil { wrong += 1 }
            }
            print("clean tune, uneven \(Int(uneven * 1000)) ms: \(wrong) of 133 false")
            XCTAssertLessThanOrEqual(Double(wrong) / 133, limit)
        }
    }
}
