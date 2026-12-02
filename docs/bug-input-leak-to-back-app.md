# Bug: input meant for Pocket reaches the app behind it

## Symptom

While the user works in an open module window (typing, clicking, pressing
shortcuts), some of that input sometimes lands in the app whose window is
behind the widget — Chrome, an editor, Finder, anything. It looks random.

Why it matters: the user does not see it happen. A keystroke or shortcut can
delete a file or project, start a download, send a message or change settings
in another app, and the user has no idea what caused it.

## Expected behaviour

The same as any normal macOS app (Spotify, Warp):

- While a module window is open, every key, shortcut and click inside it goes
  to Pocket and only to Pocket.
- Clicking another app hands input to that app (and closes the module window
  when "close on outside click" is on, as today).
- Closing the module window gives keyboard focus back to the app the user was
  in, so they can keep typing there.

One deliberate difference from a normal app: Pocket takes keyboard focus
without becoming the active app (Spotlight/Raycast style). The menu bar and
Dock keep showing the app the user was in.

The collapsed strip (no module window open) does not take keyboard focus —
pressing Play must not pull focus away from the user's app. Its clicks must
still never pass through.

## Root causes

There are two independent leaks.

### 1. Keys and shortcuts: the panel does not take focus when it opens

macOS sends keys to the key window only. Pocket's widget is a
`.nonactivatingPanel` that may become key only while
`FloatingPanel.allowsKeyFocus` is true (`Sources/Core/FloatingPanel.swift:50-52`).

- `allowsKeyFocus` is false while no module window is open (deliberate, see
  above).
- A click on a module icon is handled with `allowsKeyFocus` still false, so
  AppKit does not make the panel key for that click.
- `openPanel` then sets `allowsKeyFocus = true`
  (`Sources/Core/WidgetWindowController.swift:438`) but never calls
  `makeKey()`. It only *allows* focus; nothing takes it.
- So the panel becomes key only on the user's next click inside it. Until
  then the app behind is still key and receives every key and shortcut.
- The panel can also lose key status later without the user leaving it (a
  menu, picker, popover or file dialog of Pocket's closes and key status goes
  elsewhere). Nothing takes it back, so keys leak again.

This is why it looks random: it depends on whether the user happened to click
inside the module window before typing, and on what happened since.

### 2. Clicks: transparent areas pass clicks through

The panel is non-opaque with a clear background
(`Sources/Core/FloatingPanel.swift:14-15`) so the rounded widget can float.
The window server delivers a click on a fully transparent pixel of such a
window to the window underneath. Gaps between controls, empty padding and any
area SwiftUI does not paint are transparent, so clicks there go to the app
behind — even while Pocket has keyboard focus. Focus does not affect where
clicks go; only what is under the cursor does.

### Why global hotkeys are not affected

Wake/open/close shortcuts work without focus because they are registered with
Carbon `RegisterEventHotKey` (`Sources/Services/HotkeyService.swift:218`):
macOS delivers those exact combinations to Pocket whoever is key. This works
only for a fixed list of combinations and cannot be used for ordinary typing.

## Fix

Branch `debug/input-leak-to-back-app`, PR into `develop`. No repro step: the
causes are clear from the code.

1. **Take focus on open.** When a module window opens, make the panel key
   immediately (`makeKey()` after `allowsKeyFocus = true`), without waiting
   for a click.
2. **Take focus back.** When the panel resigns key to one of Pocket's own
   windows (menu, picker, popover, file dialog) and that window closes while
   the module window is still open, make the panel key again. Event-driven
   (window notifications), no polling of the mouse. If the user clicked
   another app, do not take focus back.
3. **Give focus back on close.** When the module window closes, resign key so
   focus returns to the app the user was in.
4. **Solid hit area.** The whole visible shape of the module window and the
   strip catches clicks, including gaps and padding. Only the area outside the
   rounded shape (corners, shadow) lets clicks through.
5. **Outside clicks unchanged.** A click in another app works normally in that
   app and closes the module window when "close on outside click" is on.

## Decisions (from the review with the owner)

| # | Question | Decision |
|---|----------|----------|
| Q1 | Keys or clicks leak? | Both |
| Q2 | When? | Randomly, any time |
| Q3 | What must never happen? | Nothing done inside the module window affects another app: no typing, clicks, shortcuts or hotkeys |
| Q4 | Swallow keys with no field focused? | Yes, while a module window is open; no background polling of the mouse |
| Q5 | Reproduce first? | No — find the cause in code and fix |
| Q6 | Take focus on open? | Yes |
| Q7 | Take focus back after own menus/popovers? | Yes |
| Q8 | Give focus back on close? | Yes |
| Q9 | Solid hit area for the whole visible shape? | Yes |
| Q10 | Outside clicks keep today's behaviour? | Yes |
