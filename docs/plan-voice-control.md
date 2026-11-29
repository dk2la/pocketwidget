# Plan: Voice control

Decisions from the 2026-11-29 planning session, after release 0.3.6. No
release number is assigned yet. Tick an item when it is done and merged.

## Why

Control the Mac by voice: hold a hotkey, say what to do, release, and Pocket
does it in the real interface. Short commands ("open Telegram") and long ones
with many actions ("open Telegram, open the chat with Masha, write her: I'll
be there at five") both work.

## How it works

1. The user holds the hotkey and speaks. On release Pocket finishes the
   transcript.
2. Pocket reads what is on screen in the frontmost app through Accessibility:
   buttons, fields, menu items.
3. Jev gets the phrase, the on-screen options and the steps done so far, and
   picks the next step or "done".
4. Pocket performs the step directly and goes back to 2.

Jev is a decision model: it picks from options Pocket gives it and returns
probabilities. It never writes text. Any text to type or search for is a
fragment of the user's phrase, which Pocket cuts into candidates and Jev picks
from.

## Decisions

### Trigger

- [ ] Hold ⌃⌥P to listen, release to run. Push-to-talk, not live: nothing
  happens while the user is still speaking.
- [ ] The hotkey can be changed in Settings.
- [ ] No wake word. A leading "Pocket" in the phrase is ignored.
- [ ] Speech recognition uses the same language as Pocket dictation, with a
  choice in Settings.

### Model

- [ ] Jev only (`typesafe/jev-1.14` via OpenRouter `/api/alpha/decisions`).
  No second model.
- [ ] Voice control has its own OpenRouter key field, separate from the
  Assistant. Each user brings their own key.
- [ ] Text to type or search for is a fragment of the phrase chosen by Jev.
  There is no separate dictation mode.

### Execution

- [ ] Launching, switching to and quitting apps uses NSWorkspace.
- [ ] Everything inside a window goes through Accessibility: pressing
  buttons and menu items, setting field values. No AppleScript, no URL
  shortcuts, no per-app special cases.
- [ ] Where direct Accessibility input does not work (Chrome, Telegram,
  Electron apps), Pocket falls back to synthesized clicks and keystrokes, and
  the cursor visibly moves so the user sees what is happening.
- [ ] No memory between commands. Each command is self-contained: the user
  names who and what explicitly ("write to Masha", not "write to her").

### Safety

- [ ] Before sending a message or email, deleting, or closing without saving,
  the capsule asks "⏎ / Esc". Everything else runs right away.
- [ ] At most ~40 steps per command.
- [ ] If Jev's confidence is below a threshold or the step limit is reached,
  Pocket stops, undoes nothing, and shows what it did and where it got stuck
  ("Opened Telegram · didn't find chat Masha").
- [ ] Esc stops everything at any time.

### Capsule

- [ ] A small oval capsule appears near the cursor while listening.
- [ ] It shows the transcript as it is recognized. It grows wider up to a
  maximum width, then taller up to a maximum height. When full, old text
  scrolls up and the last lines stay visible.
- [ ] After release it shows the current step on one line ("Opening
  Telegram"), and the confirmation prompt when one is needed.
- [ ] It fades 1–2 s after the command finishes.
- [ ] Voice control has no module on the widget strip. It lives only behind
  the hotkey.

### Settings

- [ ] A "Voice control" section in Settings: on/off switch, OpenRouter key,
  hotkey, language.
- [ ] On first enable Pocket asks for Accessibility, microphone and speech
  recognition access.

## Not in this work

- Memory between commands, pronouns like "him" or "this chat".
- A wake word.
- A second model for writing text.
- Live execution while the user is still speaking.
- Selling voice control as a subscription.
- Music volume changing while dictating (to look at separately).
