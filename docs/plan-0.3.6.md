# 0.3.6: voice messages in Chats, flat sound

Status: decided 2026-11-29, nothing built yet. Work goes in
`debug/telegram-mic` (from `develop`), then a PR `develop` → `master` with
`MARKETING_VERSION` 0.3.6. The owner merges it.

## The two bugs (in 0.3.5)

1. **Voice messages don't record.** Telegram (and every web messenger) says
   to allow microphone access, even though macOS access is granted. The
   cause is in Pocket, not in Safari or System Settings:
   `WebClientPage.webView(_:decideMediaCapturePermissionsFor:…)` always
   returns `.deny` ("Calls and voice notes are out of scope").
2. **Music sounds flat while Pocket runs** (headphones and the MacBook
   speakers alike), and is normal again only after quitting Pocket. Seen
   after pressing record in Telegram inside Pocket; reconnecting the
   headphones and switching modules did not help.
   Working theory, not confirmed: the record attempt opens an audio input
   in WebKit even though the request is then denied. That switches Bluetooth
   headphones to their call profile and turns on voice processing, which
   lowers other audio, and the input is never closed.
   Pocket's own dictation (`SpeechCaptureService`) opens the engine only
   while dictating and releases it on stop, so it is not the suspect.

## Decisions

| # | Decision |
|---|----------|
| 1 | Voice messages in web messengers work. |
| 2 | The microphone is granted only to the page of the messenger on screen, and only for its own hosts (`WebClientProfile.hosts`, the Mattermost server URL). Anything else, and the camera, stays denied. |
| 3 | The microphone is live only while recording. When the recording ends, the capture is stopped and the next recording asks again (WebKit's per-request decision). |
| 4 | macOS asks for microphone access on first use, as today. If it is denied there, the page gets `.deny`. |
| 5 | Fix both bugs in one release, 0.3.6, the normal `develop` flow. |

## Plan

1. **Reproduce bug 2.** The owner plays music in headphones, opens Telegram
   in Pocket and presses the mic button, then reports whether it goes flat.
   While it is flat, check: the orange mic dot in the menu bar, the
   default input/output device and its sample rate in Audio MIDI Setup,
   and `log stream --predicate 'subsystem == "com.apple.coreaudio"'` /
   WebKit GPU process logs.
2. **Grant the microphone.** In `decideMediaCapturePermissionsFor`, return
   `.grant` for `.microphone` when `origin` matches the page's profile
   hosts and macOS access is authorised (request it if not determined);
   `.deny` otherwise.
3. **Release it after recording.** Watch `webView.microphoneCaptureState`
   (KVO). When the page stops its track, it goes to `.none` by itself;
   as a safety net, set it to `.none` when the page unloads, the panel
   closes, or the account/messenger switches.
4. **Fix the flat sound.** Using what step 1 shows: if a live or stuck
   input remains, close it with `setMicrophoneCaptureState(.none)` on the
   page and on page unload; check that music returns to full quality
   right after a recording ends, without quitting Pocket.
5. **Check live.** In Telegram, WhatsApp, Slack and Mattermost: record and
   send a voice message; music is full quality before, flat only while
   recording (expected with Bluetooth), full again after; no mic dot
   after sending.
6. **Release.** PR into `develop`, then `develop` → `master` with the
   version set to 0.3.6.

## Open

- The result of step 1 decides whether step 4 is just step 3 or needs more.
