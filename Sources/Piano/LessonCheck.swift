import AppKit
import SwiftUI
import PianoCore

/// `--lesson-test [folder]`: takes made-up students through real lessons in the real window, and saves a picture of each moment.
/// Uses no microphone, keyboard or subscription.
@MainActor
enum LessonCheck {
    static func run(_ model: AppModel, _ lesson: LessonModel) async {
        let arguments = CommandLine.arguments, folder = arguments.last.map { $0.hasPrefix("/") && !$0.hasSuffix("Piano") ? URL(fileURLWithPath: $0) : URL(fileURLWithPath: "/tmp/piano-lesson") }!
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        UserDefaults.standard.set(false, forKey: "showsStudio")
        let hadVoice = lesson.voiceOn; lesson.voiceOn = false
        defer { lesson.voiceOn = hadVoice }
        var log: [String] = [], failed: [String] = []
        let session = lesson.session
        func picture(_ name: String) {
            guard let view = NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil })?.contentView, let image = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { failed.append("no window for \(name)"); return }
            view.cacheDisplay(in: view.bounds, to: image)
            try? image.representation(using: .png, properties: [:])?.write(to: folder.appendingPathComponent(name + ".png"))
        }
        func pause(_ seconds: Double) async { try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000)) }
        func wait(_ what: String, _ limit: Double = 40, until ready: () -> Bool) async {
            let end = Date().addingTimeInterval(limit)
            while !ready(), Date() < end { await pause(0.03) }
            if !ready() { failed.append("waited too long for \(what)") }
        }
        func remark(_ what: String) async {
            await wait("\(what) to start") { session.isListening }; await wait("\(what) to end") { !session.isListening }
            log.append("\(what): \(session.say) | \(session.facts) | \(session.choices.map(\.title).joined(separator: ", "))")
        }
        for dark in [false, true] {
            NSApp.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            let suffix = dark ? "-dark" : ""
            lesson.startOver(); await pause(0.9); picture("1-start\(suffix)")
            if NSApp.windows.contains(where: { $0.isVisible && $0.firstResponder is NSTextView }) { failed.append("the question box took the keyboard") }
            lesson.watch(MadeUpStudent.all[0]); await wait("the late chord") { session.isListening }; await pause(1.7); picture("2-listening\(suffix)")
            await wait("the remark") { !session.isListening }; await pause(0.35); picture("3-remark\(suffix)"); log.append("late: \(session.say)")
            await wait("the corrected take") { session.performance != nil }; await pause(1.6); picture("4-corrected\(suffix)")
            if dark { break }
            await wait("the end of it") { session.performance == nil }
            lesson.nextTry(); await remark("second try"); picture("5-second"); lesson.nextTry(); await remark("third try"); await pause(0.3); picture("6-fixed")
            lesson.watch(MadeUpStudent.all[2]); await remark("long wait"); await pause(0.3); picture("7-ask")
            lesson.watch(MadeUpStudent.all[1]); await remark("rounds"); lesson.nextTry(); await remark("rounds again"); await pause(0.3); picture("8-rounds")
            if session.choices.contains(where: { $0.id == .joinIn }) {
                lesson.choose(.joinIn); await pause(0.2)
                let twice = MadeUpStudent.all[1].takes[1]
                for event in MadeUpStudent.events(for: twice, from: LessonModel.now + 0.3) {
                    let gap = event.time - LessonModel.now; if gap > 0 { await pause(gap) }
                    if case let .noteOn(_, pitch, loudness, _, time) = event { lesson.press(pitch, loudness: loudness, time: time) }
                    if case let .noteOff(key, time) = event { lesson.release(key - 5000, time: time) }
                }
                picture("9-together"); await wait("the duet to end") { !session.isListening }; await pause(0.3); picture("10-duet"); log.append("together: \(session.say)")
            } else { failed.append("never offered to join in") }
            lesson.open(.odeToJoy); await pause(0.4); picture("11-tune")
            lesson.watchTune(); await wait("the tune") { session.isListening }; await pause(8.4); picture("12-tune-playing")
            await wait("the tune to end") { !session.isListening }; await pause(0.3); picture("13-tune-remark"); log.append("tune: \(session.say) | \(session.facts)")
            lesson.ask("how does bar 2 go?"); await wait("the answer") { session.performance != nil }; await pause(1.2); picture("14-answer"); log.append("bar 2: \(session.say)")
            lesson.nextTry(); await remark("wrong note"); await pause(0.3); picture("15-wrong-note")
            lesson.open(.minuetInG); await pause(0.4); picture("16-minuet")
        }
        if let problem = model.transport.audioError { log.append("audio: \(problem)") }
        let report: [String: Any] = ["passed": failed.isEmpty, "failed": failed, "said": log]
        if let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) { try? data.write(to: folder.appendingPathComponent("result.json")) }
        lesson.stop(); model.shutdown(); NSApp.terminate(nil)
    }
}
