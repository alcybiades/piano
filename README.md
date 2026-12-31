# Piano

A native macOS piano tutor powered by Codex. Ask about music, hear examples, and explore songs through a falling-note piano renderer.

![Piano tutor with conversational lessons and a falling-note piano renderer](docs/images/piano-app.jpg)

- A lesson that listens to your MIDI keyboard, says one thing, and plays your own take back with only that thing changed.
- Tunes it accompanies with the left hand, following your speed.
- Agent-controlled playback, chord demonstrations, and MIDI analysis.
- Web research and MIDI downloads with source references.
- Resizable, blurred chat overlay and optional voice input.
- Local Markdown memories, saved conversations, and MIDI examples.

## Setup

**Easiest: open this repo in your own Codex agent and ask it to get everything running on your Mac.**

> Set up this app using my local Codex CLI and ChatGPT subscription. Check dependencies, make any necessary configuration changes, then build, launch, and verify the connection.

Requires macOS 14+, Swift 6, and Codex CLI. Tested with CLI 0.154.0.

```sh
codex login                  # Sign in with ChatGPT
bash scripts/build-app.sh
open dist/Piano.app
```

If Codex isn't found, set its executable path in Settings (⌘,). The app uses your local Codex login and a dedicated tutor conversation; no API key required. The model runs in the cloud, and subscription limits apply.

## Use

The app opens on the lesson. Play a phrase and stop: it waits about two of your beats, then makes one remark and plays your take with that corrected. Playing always interrupts it. Pick a printed tune and it plays the left hand under you, or let your chords go round and it offers to join in.

To ask something with both hands busy, hold the left pedal, the middle pedal or the lowest A and speak; on the Mac, hold the space bar or the button. Questions about what you played are answered at once on your Mac. Open questions go to the tutor through Codex. Without a keyboard, the computer keys A to ; play from middle C. An open question sends Codex the notes you just played. Takes and remarks are saved as JSON in the workspace's `Lessons` folder.

Choose Conversations for the chat, library and falling notes:

Ask “How do seventh chords resolve?” or “Find Chopin's second nocturne and explain its opening.” The tutor can research, play examples, and revisit saved passages.

Import MIDI with ⌘O, replay examples from the library, and drag the chat divider to resize it. Playback supports looping, speed changes, transposition, and hand isolation.

Memories and music live in `~/Library/Application Support/Piano/Workspace/` (older installations retain their existing location). Open the folder from the sidebar to edit memories directly.

## Development

SwiftUI + AVAudioEngine, no third-party packages. Open `Package.swift` in Xcode; `PianoCore` handles MIDI and persistence, and `Piano` contains the app and Codex adapter.

```sh
bash scripts/test.sh
```

Optional app flags: `--lesson-test`, `--playback-test`, `--integration-test`, `--research-test`. Close the normal app first; checks use temporary workspaces and write `/tmp/piano-*-result.json`. `--lesson-test [folder]` takes made-up students through lessons and saves a picture of each moment (by default in `/tmp/piano-lesson`). The last two use real subscription turns.

## Limitations

- Experimental Codex app-server integration; CLI updates may require changes.
- MIDI format 0/1 with PPQ timing, up to 20 MB. All instruments play as piano.
- Musical analysis can be wrong; MIDI isn't a substitute for a score.
- The lesson judges only the melody of its two printed tunes, and doesn't yet open with what you played last time.
- No Claude support yet. Builds are locally signed, not notarized.
