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
| Type `/soundoff`, `/soundon`, `/lookoff`, `/forget`, `/help` | Commands in his panel; they change a setting and send nothing |
| Right-click him | Switches for voice, screen, web search, memory and login item |

macOS asks for Screen Recording the first time he looks at a window, and for Microphone and Speech Recognition the first time the hotkey is held. After allowing Screen Recording, quit and reopen him once.

## How it works

**The island.** A borderless panel sits over the notch, above the menu bar. It never becomes the active app, so the window in front stays in front and is the one he looks at. At rest the face is redrawn only during a blink or a glance, which keeps idle CPU under half a percent on an M5 MacBook Air.

**The answer.** Each question starts the `claude` command once, with a fixed system prompt, web search as its only tool, and none of the user's Claude Code settings, hooks or memory. The screenshot goes in as an image in the same message and the answer is read as it streams.

**The screen.** He never watches the screen, and most questions are answered without it. A question first goes to the model with no picture; only if the model replies that it has to see the screen (the question points at something there, or asks him to look) is one screenshot of the front window taken and the question asked again with it. The eye chip in his panel can force a look for the next question or forbid it, and resets when the panel closes. A light beside the notch is amber when a look is forced, green from just before a picture is taken until that question is finished, and absent otherwise; it is switched on by the one function that reads the screen. The picture is held in memory and never written to disk. "Look at my window" in the right-click menu, or `/lookoff`, removes the ability.

**The voice.** Speech comes from ElevenLabs' streaming endpoint and is decoded and played as it downloads, through a pitch shift and a short comb delay that make it sound like a small robot. The loudness of that audio moves his mouth.

**The notebook.** When the island closes, a second `claude` call rewrites a short note about the person from the last exchanges: how they talk, what they are into, how they like answers. The note (`~/.config/walle/memory.md`, at most 1200 characters) is sent with each later question, which is how he adapts. The rewrite is told never to keep passwords, keys or other people's details. It can be switched off or wiped from the right-click menu.

**Secrets.** An ElevenLabs key entered in setup is stored in the login Keychain, not in a file. The config, the notebook and the log (`~/Library/Logs/WALLE.log`) are readable by the owner only, and the log holds no questions, answers or keys. The app is signed with the hardened runtime.

## Limits

- Questions, and screenshots when he looks, are sent to Anthropic through Claude Code. Spoken answers are sent to ElevenLabs when that voice is on.
- Text on screen or in a web result could try to steer him. He has no tools that change anything, but a search he runs could carry words from the screen, and the notebook is written by a model from what was said.
- Built and run on one MacBook Air (macOS 26). Macs without a notch get a small island at the top of the screen; that path is untested.
- Without a signing identity the app is signed ad hoc, and macOS asks for the permissions again after each rebuild.
