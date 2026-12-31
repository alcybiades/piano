import XCTest
@testable import PianoCore

final class LiveInputTests: XCTestCase {
    private func on(_ pitch: Int, _ time: Double, _ velocity: Int = 80, source: Int32 = 1) -> LiveEvent { LiveEvent(time: time, kind: .noteOn(pitch: pitch, velocity: velocity), source: source) }
    private func off(_ pitch: Int, _ time: Double, source: Int32 = 1) -> LiveEvent { LiveEvent(time: time, kind: .noteOff(pitch: pitch), source: source) }
    private func pedal(_ value: Int, _ time: Double) -> LiveEvent { LiveEvent(time: time, kind: .pedal(.sustain, value: value), source: 1) }

    func testDecodesNotesPedalsAndSkipsTheRest() {
        // Clock, two-word SysEx whose payload looks like a note, note on, note on with velocity 0, soft pedal, modulation, note off.
        let words: [UInt32] = [0x10F8_0000, 0x3006_1234, 0x2090_3C64, 0x2090_3C64, 0x2090_3C00, 0x20B1_4340, 0x20B0_0110, 0x2080_4040]
        let kinds = LiveEvent.decode(words, time: 5, source: 9).map(\.kind)
        XCTAssertEqual(kinds, [.noteOn(pitch: 60, velocity: 100), .noteOff(pitch: 60), .pedal(.soft, value: 64), .noteOff(pitch: 64)])
        XCTAssertEqual(LiveEvent.decode([UInt32(0x20B1_4340)], time: 5, source: 9).first?.channel, 1)
        XCTAssertEqual(LiveEvent.decode([UInt32(0x4090_3C00)], time: 0, source: 0), []) // Truncated two-word message.
    }
    func testNoteTimesAndLoudness() {
        let recorder = LiveRecorder()
        recorder.receive([on(60, 10, 70), on(64, 10.02, 90)])
        XCTAssertEqual(recorder.heldPitches, [60, 64])
        XCTAssertNil(recorder.notes()[0].release)
        recorder.receive([off(60, 10.5)])
        let notes = recorder.notes()
        XCTAssertEqual(notes.map(\.velocity), [70, 90])
        XCTAssertEqual(notes[0].release, 10.5); XCTAssertEqual(notes[0].end, 10.5); XCTAssertNil(notes[1].end)
        XCTAssertEqual(recorder.heldPitches, [64]); XCTAssertEqual(recorder.lastActivity, 10.5)
        XCTAssertEqual(recorder.notes(since: 10.01).map(\.pitch), [64])
    }
    func testSustainPedalExtendsSoundButNotRelease() {
        let recorder = LiveRecorder()
        recorder.receive([on(60, 0), pedal(100, 0.1), off(60, 0.5), on(60, 1), off(60, 1.5), pedal(63, 2)])
        let notes = recorder.notes()
        XCTAssertEqual(notes.map(\.release), [0.5, 1.5])
        XCTAssertEqual(notes.map(\.end), [1, 2]) // The first is ended by striking the key again, the second by the pedal.
        XCTAssertEqual(recorder.pedals().map(\.isDown), [true, false])
    }
    func testUnpluggingEndsHeldNotesOfThatKeyboardOnly() {
        let recorder = LiveRecorder()
        recorder.receive([pedal(127, 0), on(48, 0), off(48, 0.5), on(60, 1), on(72, 1, source: 2)])
        recorder.receive([LiveEvent(time: 3, kind: .disconnected, source: 1)])
        XCTAssertEqual(recorder.heldPitches, [72])
        XCTAssertEqual(recorder.notes().filter(\.cut).map(\.pitch), [48, 60])
        XCTAssertEqual(recorder.notes().first { $0.pitch == 60 }?.end, 3)
        XCTAssertEqual(recorder.lastActivity, 1)
        // Replugged: the pedal starts up, and a stray release is harmless.
        recorder.receive([off(60, 4), on(60, 5), off(60, 5.5)])
        XCTAssertEqual(recorder.notes().last?.end, 5.5); XCTAssertEqual(recorder.notes().last?.cut, false)
    }
    func testTwoKeyboardsArrivingOutOfOrderStaySorted() {
        let recorder = LiveRecorder()
        recorder.receive([on(60, 1.004)]); recorder.receive([on(48, 1.001, source: 2)])
        recorder.receive([off(60, 2), off(48, 3, source: 2)])
        XCTAssertEqual(recorder.notes().map(\.pitch), [48, 60]); XCTAssertEqual(recorder.notes().map(\.end), [3, 2])
    }
    func testRepeatedStrikeWithoutRelease() {
        let recorder = LiveRecorder()
        recorder.receive([on(60, 0), on(60, 1), off(60, 2)])
        XCTAssertEqual(recorder.notes().map(\.end), [1, 2]); XCTAssertEqual(recorder.heldPitches, [])
    }
    func testAllNotesOffReleasesTheChannel() {
        let recorder = LiveRecorder()
        recorder.receive([on(60, 0), on(64, 0), LiveEvent(time: 1, kind: .allNotesOff, source: 1)])
        XCTAssertEqual(recorder.heldPitches, []); XCTAssertEqual(recorder.notes().map(\.end), [1, 1])
    }
    func testReservedKeysAreNotPlaying() {
        let recorder = LiveRecorder(); recorder.reservedPitches = [21]
        recorder.receive([on(21, 0), on(60, 1), off(21, 2)])
        XCTAssertEqual(recorder.notes().map(\.pitch), [60]); XCTAssertEqual(recorder.heldPitches, [60])
    }
    func testTouchReporting() {
        let recorder = LiveRecorder()
        for i in 0..<11 { recorder.receive([on(60, Double(i), 64), off(60, Double(i) + 0.5)]) }
        XCTAssertNil(recorder.reportsTouch)
        recorder.receive([on(60, 11, 64)]); XCTAssertEqual(recorder.reportsTouch, false)
        recorder.receive([on(62, 12, 65)]); XCTAssertEqual(recorder.reportsTouch, true)
    }
    func testHistoryIsBoundedButHeldNotesSurvive() {
        let recorder = LiveRecorder(history: 10, capacity: 100)
        recorder.receive([on(36, 0)])
        for i in 1...50 { recorder.receive([on(60, Double(i)), off(60, Double(i) + 0.5)]) }
        XCTAssertEqual(recorder.notes().first?.pitch, 36); XCTAssertEqual(recorder.notes().count, 12)
        for i in 0..<500 { recorder.receive([on(70, 60 + Double(i) / 1000)]) }
        XCTAssertEqual(recorder.notes().count, 100)
    }
}

#if canImport(CoreMIDI)
import CoreMIDI

/// Plays a software keyboard through the real MIDI system: plug in, play, unplug mid-note, plug back in.
final class MIDIKeyboardSourceTests: XCTestCase {
    private let uniqueID: Int32 = 0x5049_414E
    private func plugIn(_ client: MIDIClientRef) -> MIDIEndpointRef {
        var endpoint = MIDIEndpointRef()
        XCTAssertEqual(MIDISourceCreateWithProtocol(client, "Test Piano" as CFString, ._1_0, &endpoint), noErr)
        XCTAssertEqual(MIDIObjectSetIntegerProperty(endpoint, kMIDIPropertyUniqueID, uniqueID), noErr)
        return endpoint
    }
    private func send(_ words: [UInt32], at stamp: MIDITimeStamp, from endpoint: MIDIEndpointRef) {
        var list = MIDIEventList()
        let packet = MIDIEventListInit(&list, ._1_0)
        _ = MIDIEventListAdd(&list, MemoryLayout<MIDIEventList>.size, packet, stamp, words.count, words)
        XCTAssertEqual(MIDIReceivedEventList(endpoint, &list), noErr)
    }
    private func wait(_ what: String, until done: @escaping () -> Bool) {
        wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in done() }, object: nil)], timeout: 10)
        XCTAssertTrue(done(), what)
    }
    func testPlugPlayUnplugReplug() throws {
        final class Box: @unchecked Sendable { var devices: [MIDIKeyboardSource.Device] = [] }
        let box = Box(), recorder = LiveRecorder()
        let source = MIDIKeyboardSource(onEvents: { recorder.receive($0) }, onDevices: { box.devices = $0 })
        try source.start(); defer { source.stop() }
        var client = MIDIClientRef()
        XCTAssertEqual(MIDIClientCreateWithBlock("Test" as CFString, &client, nil), noErr)
        defer { MIDIClientDispose(client) }
        let present = { box.devices.contains { $0.id == self.uniqueID } }

        var piano = plugIn(client)
        wait("keyboard noticed", until: present)
        XCTAssertEqual(box.devices.first { $0.id == uniqueID }?.isKeyboard, true)
        // Stamped 50 ms ago but delivered now: the recorded time must be the stamp.
        let now = mach_absolute_time(), uptime = ProcessInfo.processInfo.systemUptime
        var base = mach_timebase_info_data_t(); mach_timebase_info(&base)
        let ticks = UInt64(0.05 * 1e9 * Double(base.denom) / Double(base.numer))
        send([0x2090_3C64, 0x2090_4050], at: now - ticks, from: piano)
        wait("notes heard") { recorder.notes().count == 2 }
        XCTAssertEqual(recorder.notes()[0].start, uptime - 0.05, accuracy: 0.002)
        XCTAssertEqual(recorder.notes().map(\.velocity), [100, 80])

        MIDIEndpointDispose(piano)
        wait("keyboard gone") { !present() }
        XCTAssertEqual(recorder.heldPitches, []); XCTAssertEqual(recorder.notes().map(\.cut), [true, true])

        piano = plugIn(client)
        wait("keyboard back", until: present)
        send([0x2090_4350], at: 0, from: piano)
        wait("heard again") { recorder.heldPitches == [67] }
    }
}
#endif
