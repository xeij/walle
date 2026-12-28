# WALLE

A small robot buddy that lives in the MacBook notch. Ask him something by typing or by holding a hotkey and talking; he answers in a sentence or two, out loud, can look at the window in use, and learns how his person talks over time.

![WALLE answering a question below the notch](docs/walle.png)

Site: [walle.trever.app](https://walle.trever.app)

Stack: Swift, SwiftUI and AppKit, ScreenCaptureKit, Speech, the Claude Code CLI, ElevenLabs (optional).

## Install

Needs macOS 14 or newer, the Xcode command line tools (`xcode-select --install`), and [Claude Code](https://code.claude.com) signed in (`claude` run once).

```sh
git clone https://github.com/xeij/walle
cd walle
./install.sh
```

`install.sh` builds the app, asks which model, voice and hotkey to use, and installs it to `/Applications`. An ElevenLabs API key is optional (elevenlabs.io, Developers, API keys); without one he speaks with the Mac's built-in voice. Run it again to change the answers.

## Use

| | |
|---|---|
| `walle` in a terminal, Spotlight, or just log in | Starts him; setup can make him open at login |
| Tap the hotkey (Ctrl+Opt+Space), or click him | Open, type a question, Enter |
| Hold the hotkey | Talk; let go to send |
| Esc, or click elsewhere | Close |
| `walle quit`, or Cmd+Q while his panel is open | Quits him (`walle restart` and `walle setup` also exist) |
| Right-click him | Switches for voice, screen, web search, memory and login item |

macOS asks for Screen Recording the first time he looks at a window, and for Microphone and Speech Recognition the first time the hotkey is held. After allowing Screen Recording, quit and reopen him once.

## How it works

**The island.** A borderless panel sits over the notch, above the menu bar. It never becomes the active app, so the window in front stays in front and is the one he looks at. At rest the face is redrawn only during a blink or a glance, which keeps idle CPU under half a percent on an M5 MacBook Air.

**The answer.** Each question starts the `claude` command once, with a fixed system prompt, web search as its only tool, and none of the user's Claude Code settings, hooks or memory. The screenshot goes in as an image in the same message and the answer is read as it streams.

**The screen.** He never watches the screen. One screenshot of the front window is taken for a question only when the eye chip in his panel is on, and the chip is shown before anything is sent. It is on after a click on him or when the pointer is on him as the hotkey is pressed, off after the hotkey alone, can be flipped by clicking it, and goes off again whenever the panel closes. The picture is held in memory, sent with that question, and never written to disk. A light beside the notch shows it: amber while the next question is set to take a picture, green from just before the picture is taken until that question is finished, and absent otherwise. The light is switched on by the one function that reads the screen, so it cannot be skipped. "Look at my window" in the right-click menu switches the whole ability off.

**The voice.** Speech comes from ElevenLabs' streaming endpoint and is decoded and played as it downloads, through a pitch shift and a short comb delay that make it sound like a small robot. The loudness of that audio moves his mouth.

**The notebook.** When the island closes, a second `claude` call rewrites a short note about the person from the last exchanges: how they talk, what they are into, how they like answers. The note (`~/.config/walle/memory.md`, at most 1200 characters) is sent with each later question, which is how he adapts. The rewrite is told never to keep passwords, keys or other people's details. It can be switched off or wiped from the right-click menu.

**Secrets.** An ElevenLabs key entered in setup is stored in the login Keychain, not in a file. The config, the notebook and the log (`~/Library/Logs/WALLE.log`) are readable by the owner only, and the log holds no questions, answers or keys. The app is signed with the hardened runtime.

## Limits

- Questions, and screenshots when he looks, are sent to Anthropic through Claude Code. Spoken answers are sent to ElevenLabs when that voice is on.
- Text on screen or in a web result could try to steer him. He has no tools that change anything, but a search he runs could carry words from the screen, and the notebook is written by a model from what was said.
- Built and run on one MacBook Air (macOS 26). Macs without a notch get a small island at the top of the screen; that path is untested.
- Without a signing identity the app is signed ad hoc, and macOS asks for the permissions again after each rebuild.
