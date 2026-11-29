# Chats: every messenger as its web client

Status: decided 2026-11-29; steps 2–5 of "Order of work" done the same day
in `feat/chats-web` without the live checks of step 1 (they need the owner's
accounts). Facts gathered from the clients' code instead are in
`docs/chats-module.md`: Telegram uses Web A, Slack starts at
`app.slack.com/client` and needs a Safari 26 user agent. Work goes in `feat/chats-web` (from
`feat/chats`), back into `feat/chats` after a live check, and into `develop`
only after the owner has tried it.

## Why

The module is for quick access: open the panel, glance at a chat, answer.
Notifications already reach the phone, so the widget does not need to deliver
them while it is closed.

The native backends cost more than they give for that:

- Slack needs our own Slack app with public distribution, the worker holding
  its client secret, and without Marketplace approval it gets one history
  request per minute.
- Telegram needs an `api_id` / `api_hash`, TDLib (~30 MB in the download) and
  a hand-written client that covers a fraction of Telegram (30 messages per
  chat, no full history, no stickers, no calls, no settings).
- Mattermost needs no registration, but it would be the only native messenger
  left, keeping the whole native UI layer alive for one backend.

A web client is the full messenger, needs no registration and no server, and
WhatsApp already proves the shape (QR sign-in, unread count, unloading).

## Decisions

| # | Decision |
|---|----------|
| 1 | The module's job is quick access, not notifications while closed. |
| 2 | Telegram becomes `web.telegram.org` (QR sign-in, like WhatsApp). |
| 3 | Slack becomes `app.slack.com`. |
| 4 | Mattermost becomes its own web app at the server URL the user enters. |
| 5 | Native backends are deleted, not hidden behind a flag. Git history keeps them. |
| 6 | Every web account keeps the "Notifications in background" switch, off by default. |
| 7 | Memory rules stay as fixed in 2abb102: only the page on screen is alive; another account or messenger unloads the hidden page at once; a closed panel unloads it after 2 minutes; incoming messages do not extend that; the background switch keeps it loaded. |
| 8 | If Google sign-in is refused inside the panel, Slack sign-in by email code is enough; the sign-in screen says so. |

## Target shape

The module becomes tabs of web messengers: the messenger dropdown, the
account dropdown (with "Add…" and "Remove"), and the page under them.

What the WhatsApp code does today becomes messenger-neutral, parameterised
by a small per-messenger description:

| WhatsApp today | Becomes | Per messenger |
|---|---|---|
| `WhatsAppPage` (WKWebView, crash-loop guard) | `WebClientPage` | start URL |
| `WhatsAppNavigation` (one host, rest → browser) | `WebClientNavigation` | allowed hosts, including sign-in hosts |
| `WhatsAppTitle` (unread from `(3) WhatsApp`) | `WebClientTitle` | title pattern |
| `WhatsAppBridge` (Notification API → widget pill) | `WebClientBridge` | none expected |
| `WhatsAppAccounts` (data store per account) | `WebClientAccounts` | base title |
| `WhatsAppDownload` | `WebClientDownload` | none |
| `WhatsAppConnection`, `WhatsAppWebContent`, `WhatsAppReviewTimer` | `WebClient…` | none |
| `WhatsAppUserAgent` | `WebClientUserAgent` | maybe a Safari UA for Slack (see checks) |

Per messenger:

- **WhatsApp**: `https://web.whatsapp.com`, as today.
- **Telegram**: `https://web.telegram.org/k/` (pick K or A after the checks).
- **Slack**: `https://app.slack.com/`. Sign-in walks through `slack.com`,
  workspace subdomains `*.slack.com` and, for SSO, the identity provider
  (Google, Okta, …). The allow-list must let those load in the panel.
- **Mattermost**: the server URL from a one-field sign-in screen (the only
  native screen left). The allow-list is that host plus its SSO provider.

`Messenger.isWebClient` becomes true for all four; `staysConnected`,
`ChatConnection`'s chat/message methods and everything built on them go.

## What gets deleted

Sizes are lines of Swift today.

- `Sources/Modules/Chats/Telegram/` (~3.5k), `Slack/` (~5.3k),
  `Mattermost/` (~6.8k) except a server-URL sign-in screen.
- `Sources/Modules/Chats/UI/` native screens (~4.9k): chat list,
  conversation, composer, message bubble, emoji picker, forward, new chat.
  The header menus and the messenger picker stay.
- `Sources/Modules/Chats/Audio/` (~1.5k) and `Packages/COpus` (only Telegram
  voice notes needed OGG/Opus).
- `ChatsService`: chats, history, composer, reactions, forwarding, ranking,
  incoming counts. It shrinks to accounts, selection, screen and the web
  lifecycle. `ChatRanking.swift` and most of `ChatRules.swift` go.
- `project.yml`: the `TDLibFramework` and `COpus` packages, the
  `PocketTelegram*`, `PocketSlackClientID`, `PocketChatsWorkerURL` keys.
- `Support/Chats.xcconfig` and the `Chats.local.xcconfig` step in
  `.github/workflows/release.yml`; the `TELEGRAM_*` / `SLACK_*` repository
  secrets (if any were added).
- Worker: `worker/src/slack.js`, the `/slack/*` routes in `index.js`, their
  tests in `worker/test.mjs` and the Slack section of `worker/README.md`.
  The worker is not redeployed for this; the routes just stop existing on
  the next deploy.
- Tests of everything above: `Telegram*`, `Slack*`, `Mattermost*`,
  `OggOpus*`, `Voice*`, `EmojiCatalog*`, `ChatRanking*`, the native parts of
  `ChatsServiceTests` / `ChatFakes`, and the `Chat*UITests` of native
  screens.
- Demo data for native chats (`Demo/`): replaced by a demo that shows the
  messenger picker.

Nothing has shipped: `feat/chats` was never merged, so no stored native
account needs migrating.

## Checks before writing code

Facts to confirm in the running app, each decides a detail above:

1. Telegram Web K and A load in a WKWebView, the QR sign-in works, and which
   one is lighter in memory.
2. Slack: email-code sign-in works in the panel; whether Google sign-in is
   refused, and whether a Safari user agent fixes it.
3. Each page's title format for the unread count (WhatsApp: `(3) WhatsApp`).
4. Each page's Notification API reaches `WebClientBridge` (for the
   background switch and the pill).
5. Memory of each signed-in page, measured the same way as WhatsApp
   (`footprint` on the WebContent process): about 250 MB on WhatsApp's QR
   screen, 1.0–1.2 GB signed in.
6. Mattermost web on a test server, including its SSO redirect.

## Order of work

1. Run the checks; adjust this document.
2. Generalise the WhatsApp code into `WebClient…` with WhatsApp as the only
   user; tests green, WhatsApp unchanged in the app.
3. Add Telegram, then Slack, then Mattermost as web clients.
4. Delete the native backends, UI, audio, packages, keys, worker routes and
   their tests.
5. Update `docs/chats-module.md` to the web-only module.
6. Live check of all four with the owner; merge into `feat/chats`.
