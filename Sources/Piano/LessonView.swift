import SwiftUI
import PianoCore

/// The lesson. One remark, set large; the player's own music under it; and the keys. While they play, only the music is left.
struct LessonView: View {
    @ObservedObject var lesson: LessonModel
    @ObservedObject var keyboard: LiveKeyboard
    @ObservedObject var app: AppModel
    var openStudio: () -> Void
    @State private var question = ""
    @State private var keyMonitor: Any?
    @FocusState private var typing: Bool
    /// Off for a moment at first, or the window gives this field the keyboard and the computer keys type instead of play.
    @State private var canType = false
    @AppStorage("lessonNotes") private var showsNotes = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var session: LessonSession { lesson.session }
    private var wordsShow: Bool { !session.isListening || session.isAnswering }

    var body: some View {
        GeometryReader { window in
            let side = max(36, min(88, window.size.width * 0.06))
            VStack(spacing: 0) {
                header.padding(.leading, 84).padding(.trailing, side - 10).frame(height: 52)
                VStack(alignment: .leading, spacing: 0) {
                    words
                    if session.hasStarted { music.padding(.top, 14) } else { LessonStart(lesson: lesson).padding(.top, 26); Spacer(minLength: 0) }
                }
                .padding(.horizontal, side).padding(.top, 14).frame(maxHeight: .infinity, alignment: .top)
                asking.padding(.horizontal, side).padding(.vertical, 14)
                Rectangle().fill(Paper.felt).frame(height: 7)
                TimelineView(.animation(minimumInterval: 1 / 60, paused: !lesson.isMoving)) { _ in
                    LessonKeys(player: keyboard.held.union(lesson.localKeys), teacher: teacherKeys(at: LessonModel.now), next: nextKey,
                               press: { lesson.press($0, loudness: $1); typing = false }, release: { lesson.release($0) })
                }
                .frame(height: min(window.size.width / 52 * 6.1, max(110, window.size.height * 0.185)))
            }
            .overlay(alignment: .topTrailing) { if showsNotes { LessonNotes(session: session, close: { showsNotes = false }).padding(.top, 52) } }
        }
        .ignoresSafeArea(.container, edges: .top)
        .background(Paper.page).foregroundStyle(Paper.ink)
        .frame(minWidth: 1050, minHeight: 760)
        .onAppear { lesson.isShowing = true; listenToComputerKeys() }
        .task { try? await Task.sleep(nanoseconds: 500_000_000); canType = true }
        .onDisappear { lesson.isShowing = false; canType = false; if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }; keyMonitor = nil }
    }

    // MARK: Parts

    private var header: some View {
        HStack(spacing: 4) {
            Text(session.tune.map { "\($0.name), \($0.composer)" } ?? "Just playing").font(.system(size: 14, weight: .semibold))
            Spacer()
            if session.hasStarted { Button("Start over") { typing = false; lesson.startOver() } }
            Menu {
                if let problem = keyboard.problem { Text(problem) }
                else if keyboard.devices.isEmpty { Text("Plug in a MIDI keyboard at any time") }
                ForEach(keyboard.devices) { Text($0.name) }
                Divider()
                Toggle("Play my keyboard through this Mac", isOn: $keyboard.playsThroughMac)
                if session.tune != nil { Toggle("Show the next key", isOn: Binding(get: { session.showsNextKey }, set: { if $0 != session.showsNextKey { lesson.choose(.nextKey) } })) }
            } label: { Text(keyboard.keyboard?.name ?? "No piano connected").foregroundStyle(Paper.soft) }
                .menuStyle(.borderlessButton).fixedSize().padding(.horizontal, 10)
            Button(lesson.voiceOn ? "Voice on" : "Voice off") { lesson.voiceOn.toggle() }
            Button("Conversations", action: openStudio).help("Past conversations, your library and the falling-note piano")
        }.buttonStyle(QuietButton())
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(session.say)
                .font(.system(size: session.tune == nil ? 46 : 34, weight: .regular, design: .serif)).tracking(session.tune == nil ? -0.7 : -0.3)
                .lineSpacing(1).lineLimit(3).minimumScaleFactor(0.6).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 860, alignment: .leading).textSelection(.enabled)
                .opacity(wordsShow ? (session.isThinking && session.say == "Let me think." ? 0.45 : 1) : 0)
                .accessibilityAddTraits(.updatesFrequently)
            Text(session.facts.isEmpty ? " " : session.facts).font(.system(size: 15)).foregroundStyle(Paper.soft).padding(.top, 6)
                .opacity(wordsShow ? 1 : 0).frame(height: session.tune == nil && session.facts.isEmpty ? 0 : nil).clipped()
            HStack(spacing: 8) {
                ForEach(session.choices) { choice in
                    if choice.isMain { Button(choice.title) { act(choice.id) }.buttonStyle(ChoiceButton(main: true)) }
                    else { Button(choice.title) { act(choice.id) }.buttonStyle(ChoiceButton(main: false)) }
                }
                if lesson.hasAnotherTry, !session.isListening { Button("Their next try") { lesson.nextTry() }.buttonStyle(ChoiceButton(main: false)) }
                if session.tune != nil, session.take == nil, lesson.student == nil, !session.isListening, !session.isAnswering {
                    Button("Hear a made-up student") { lesson.watchTune() }.buttonStyle(ChoiceButton(main: false))
                }
            }
            .frame(height: 40).padding(.top, 14)
            .opacity(session.isListening && !(session.isAnswering && !session.choices.isEmpty) ? 0 : 1).disabled(session.isListening)
        }
        .frame(minHeight: session.tune == nil ? 176 : 120, alignment: .topLeading)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.3), value: wordsShow)
    }

    private var music: some View {
        GeometryReader { proxy in
            let width = proxy.size.width, wanted = LessonPage.height(for: session, width: width)
            TimelineView(.animation(minimumInterval: 1 / 60, paused: !lesson.isMoving)) { _ in
                let height = max(proxy.size.height, wanted), drawn = LessonPage.draw(session, size: CGSize(width: width, height: height), now: LessonModel.now)
                ScrollViewReader { scroll in
                    ScrollView(.vertical, showsIndicators: false) {
                        Canvas { context, _ in context.draw(drawn.page) }.frame(width: width, height: height)
                            .overlay(alignment: .top) {
                                // A place to scroll to for each row of printed music.
                                VStack(spacing: 0) { ForEach(0..<max(1, Int(height / 58)), id: \.self) { Color.clear.frame(height: 58).id($0) } }.allowsHitTesting(false)
                            }
                    }
                    .scrollDisabled(height <= proxy.size.height + 1)
                    .onChange(of: drawn.focus) { _, focus in
                        guard let focus, height > proxy.size.height else { return }
                        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.45)) { scroll.scrollTo(Int((focus.lowerBound + focus.upperBound) / 2 / 58), anchor: .center) }
                    }
                }
            }
        }
        .accessibilityElement().accessibilityLabel(session.tune == nil ? "Your playing, drawn as ink on a staff" : "The printed tune, darkened where you have played it")
    }

    private var asking: some View {
        HStack(spacing: 8) {
            HStack {
                TextField("", text: $question, prompt: Text(session.isHearingQuestion ? "Listening" : "Ask about what you just played").foregroundStyle(Paper.soft))
                    .textFieldStyle(.plain).font(.system(size: 15)).focused($typing).focusEffectDisabled().disabled(!canType).onSubmit(ask).opacity(session.isHearingQuestion && !lesson.heardSoFar.isEmpty ? 0 : 1)
                    .overlay(alignment: .leading) { if session.isHearingQuestion { Text(lesson.heardSoFar).font(.system(size: 15)).lineLimit(1).truncationMode(.head) } }
            }
            .padding(.horizontal, 17).frame(height: 40).frame(maxWidth: 520)
            .overlay(RoundedRectangle(cornerRadius: 19, style: .circular).inset(by: 1).stroke(session.isHearingQuestion || typing ? Paper.pencil : Paper.line, lineWidth: session.isHearingQuestion || typing ? 2 : 1))
            HoldToTalk(isOn: session.isHearingQuestion, press: { typing = false; lesson.holdToAsk() }, release: { lesson.releaseAsk() })
            if !question.isEmpty { Button("Ask", action: ask).buttonStyle(ChoiceButton(main: true)) }
            Spacer(minLength: 20)
            Text(keyboard.keyboard == nil ? "Computer keys A to ; play from middle C. Hold space to talk." : "Hold the left pedal or the lowest A to talk while you play.")
                .font(.system(size: 13)).foregroundStyle(Paper.soft).lineLimit(1)
        }
    }

    // MARK: Doing

    private func act(_ action: LessonChoice.Action) { typing = false; lesson.choose(action) }
    private func ask() { let words = question; question = ""; typing = false; lesson.ask(words) }
    private var nextKey: Int? { lesson.student == nil ? session.nextTuneNote.flatMap { session.tune?.melody[$0].pitch } : nil }
    private func teacherKeys(at now: Double) -> Set<Int> {
        if let performance = session.performance { return Set(performance.notes.filter { performance.start + $0.start <= now && performance.start + $0.end > now }.map(\.pitch)) }
        return session.isListening ? Set(session.duet.filter { $0.start <= now && $0.end > now }.map(\.pitch)) : []
    }

    /// The computer keyboard as a small piano, and the space bar to talk, unless someone is typing.
    private func listenToComputerKeys() {
        guard keyMonitor == nil else { return }
        let map: [UInt16: Int] = [0: 60, 13: 61, 1: 62, 14: 63, 2: 64, 3: 65, 17: 66, 5: 67, 16: 68, 4: 69, 32: 70, 38: 71, 40: 72, 31: 73, 37: 74, 35: 75, 41: 76, 39: 77]
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { event in
            let writing = event.window?.firstResponder is NSTextView
            guard event.type == .keyUp || !writing, event.modifierFlags.isDisjoint(with: [.command, .control, .option]) else { return event }
            if event.keyCode == 49 {
                if event.type == .keyUp { lesson.releaseAsk(); return writing ? event : nil }
                if !event.isARepeat { lesson.holdToAsk() }
                return nil
            }
            guard let pitch = map[event.keyCode] else { return event }
            if event.type == .keyUp { lesson.release(pitch, time: event.timestamp); return writing ? event : nil }
            if !event.isARepeat { lesson.press(pitch, time: event.timestamp) }
            return nil
        }
    }
}

/// Before anything is played.
private struct LessonStart: View {
    let lesson: LessonModel
    private let tunes = Tune.builtIn
    private func opening(of tune: Tune, width: Double) -> InkPage {
        var engraving = tune.engraving; engraving.gap = 8.5
        return engraving.page(width: width, bars: 0...3, look: .init()).page
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 34) {
            VStack(alignment: .leading, spacing: 12) {
                Text("Play a tune, and I’ll follow you with the left hand").font(.system(size: 14, weight: .medium)).foregroundStyle(Paper.soft)
                HStack(alignment: .top, spacing: 36) {
                    ForEach(tunes) { tune in
                        Button { lesson.open(tune) } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                (Text(tune.name).fontWeight(.semibold) + Text("  \(tune.composer)").foregroundStyle(Paper.soft)).font(.system(size: 16))
                                GeometryReader { proxy in
                                    let page = opening(of: tune, width: proxy.size.width)
                                    Canvas { context, _ in context.draw(page) }
                                }.frame(height: 92)
                            }
                        }.buttonStyle(RuledButton())
                    }
                }
            }
            VStack(alignment: .leading, spacing: 12) {
                Text("Or hear how I listen, with a made-up student").font(.system(size: 14, weight: .medium)).foregroundStyle(Paper.soft)
                HStack(alignment: .top, spacing: 36) {
                    ForEach(MadeUpStudent.all) { student in
                        Button { lesson.watch(student) } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(student.name).font(.system(size: 15, weight: .medium)).fixedSize(horizontal: false, vertical: true)
                                Text(student.note).font(.system(size: 13)).foregroundStyle(Paper.soft).fixedSize(horizontal: false, vertical: true)
                            }.multilineTextAlignment(.leading)
                        }.buttonStyle(RuledButton())
                    }
                }
            }
        }
    }
}

/// Everything it noticed and kept to itself. For whoever is improving the teacher, not for the player.
private struct LessonNotes: View {
    let session: LessonSession
    var close: () -> Void
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HStack { Text("What it noticed").font(.system(size: 17, weight: .semibold)); Spacer(); Button("Close", action: close).buttonStyle(QuietButton()) }
                Text("A student would never see this. It shows what the teacher chose not to say.").font(.system(size: 13)).foregroundStyle(Paper.soft).padding(.bottom, 14)
                if let said = session.reply?.said ?? session.reply?.hunch { row(said, session.reply?.said == nil ? "Not sure enough to say. Asked to hear it again." : "Said this one.", spoken: true) }
                ForEach(Array((session.reply?.withheld ?? []).enumerated()), id: \.offset) { row($0.element.finding, "Kept quiet. \($0.element.why)", spoken: false) }
                if session.reply == nil { Text("Play something first.").font(.system(size: 14)) }
            }.padding(22)
        }
        .frame(width: 360).background(Paper.page).overlay(alignment: .leading) { Rectangle().fill(Paper.line).frame(width: 1) }
    }
    private func row(_ finding: Finding, _ verdict: String, spoken: Bool) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Rectangle().fill(Paper.line).frame(height: 1).padding(.bottom, 7)
            Text(finding.place.prefix(1).uppercased() + finding.place.dropFirst()).font(.system(size: 14, weight: .semibold))
            Text(finding.evidence.prefix(1).uppercased() + finding.evidence.dropFirst() + ".").font(.system(size: 14))
            Text(verdict).font(.system(size: 14)).foregroundStyle(spoken ? Paper.pencil : Paper.soft)
        }.padding(.bottom, 12)
    }
}

// MARK: Buttons

private struct ChoiceButton: ButtonStyle {
    var main: Bool
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 15, weight: .medium)).lineLimit(1).padding(.horizontal, 17).frame(height: 40)
            .foregroundStyle(main ? Paper.page : Paper.ink).background(main ? Paper.pencil : Paper.fill, in: Capsule())
            .opacity(configuration.isPressed ? 0.75 : 1).contentShape(Capsule())
    }
}
private struct QuietButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 13)).foregroundStyle(configuration.isPressed ? Paper.ink : Paper.soft).padding(.horizontal, 10).frame(height: 32).contentShape(Rectangle())
    }
}
private struct RuledButton: ButtonStyle {
    @State private var over = false
    func makeBody(configuration: Configuration) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Rectangle().fill(over ? Paper.pencil : Paper.ink).frame(height: over ? 2 : 1)
            configuration.label
        }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle()).opacity(configuration.isPressed ? 0.6 : 1).onHover { over = $0 }
    }
}
private struct HoldToTalk: View {
    var isOn: Bool
    var press: () -> Void
    var release: () -> Void
    @State private var down = false
    var body: some View {
        Label(isOn ? "Listening" : "Hold to talk", systemImage: isOn ? "waveform" : "mic").font(.system(size: 15, weight: .medium)).padding(.horizontal, 16).frame(height: 40)
            .foregroundStyle(isOn ? Paper.page : Paper.ink).background(isOn ? Paper.pencil : Paper.fill, in: Capsule()).contentShape(Capsule())
            .gesture(DragGesture(minimumDistance: 0).onChanged { _ in if !down { down = true; press() } }.onEnded { _ in down = false; release() })
            .accessibilityElement(children: .combine).accessibilityAddTraits(.isButton).accessibilityAction { isOn ? release() : press() }
    }
}

/// The lesson, or the studio with its conversations, library and falling notes.
struct RootView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var lesson: LessonModel
    @AppStorage("showsStudio") private var showsStudio = false
    var body: some View {
        Group {
            if showsStudio { ContentView(model: model, openLesson: { model.transport.pause(); showsStudio = false }) }
            else {
                LessonView(lesson: lesson, keyboard: lesson.keyboard, app: model, openStudio: { showsStudio = true })
                    .sheet(isPresented: $model.settingsShown) { SettingsView(model: model) }
                    .alert("Piano", isPresented: Binding(get: { lesson.speech.error != nil }, set: { if !$0 { lesson.speech.error = nil } })) { Button("OK") {} } message: { Text(lesson.speech.error ?? "") }
            }
        }
    }
}
