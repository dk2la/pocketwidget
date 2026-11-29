# Chats module

Quick access to the messengers the user already uses, without leaving the
widget: open the panel, glance at a chat, answer. Every messenger is its own
web client, embedded as-is (decided 2026-11-29, see `docs/chats-web-plan.md`).
Notifications already reach the phone, so the widget does not need to deliver
them while it is closed.

The first version (2026-11-28) had native Telegram (TDLib), Slack (Web API)
and Mattermost (REST) clients; they were removed before shipping and live
only in git history (`feat/chats`).

## Messengers

| Messenger  | Page                           | Sign-in                                          |
|------------|--------------------------------|--------------------------------------------------|
| WhatsApp   | `https://web.whatsapp.com/`    | QR code inside the page                          |
| Telegram   | `https://web.telegram.org/a/`  | QR code or phone number inside the page          |
| Slack      | `https://app.slack.com/client` | Email code, Google or the workspace's SSO        |
| Mattermost | the server the user enters     | Server address in Pocket, then the server's page |

Telegram uses Web A rather than K: its app badge counts unread messages (K's
counts chats) and its build is less than half K's size; both lay out the same
at 700pt.

Nothing is registered with any messenger: no Slack app, no Telegram
`api_id`, no server of ours. Pocket never reads a page's DOM.

## Layout

- An empty module shows a picker of messengers. Picking one creates its
  account and opens its page at once; Mattermost first asks for the server
  address (the only native screen left).
- The header has two dropdowns: messenger, then account of that messenger
  with "Add…" and "Remove …".
- A web client needs a wide panel: the module asks for at least 700pt while a
  page is on screen.
- Under the page: the account's "Notifications in background" switch. While
  Slack's page is on a sign-in step, a line says that email-code sign-in works
  if Google refuses the embedded page.

## What Pocket reads from a page

- **Unread count** (`WebClientTitle`), drives the strip badge:
  - WhatsApp and Mattermost: the title's leading `(N)` — "(3) WhatsApp",
    "(2) * Town Square - Acme Mattermost" (mentions; the `*` alone is a plain
    unread and counts 0).
  - Slack: "… - 3 new items - Slack" (mentions and DMs only).
  - Telegram: its title only blinks "3 notifications" while blurred, so the
    count comes from `navigator.setAppBadge`, which the user script replaces.
- **Notifications**: a user script replaces `window.Notification` and
  `ServiceWorkerRegistration.showNotification` and posts title and body to
  Pocket (`WebClientBridge`). They become the live event pill; clicking it
  opens that account's page. The page does not say which chat it means.

## Navigation

`WebClientProfile` lists the hosts a messenger's page may load at the top
level; `WebClientNavigation` sends every other link (and every new window) to
the default browser and cancels anything that is not http(s), mailto or tel.

- WhatsApp: `web.whatsapp.com`. Telegram: `web.telegram.org`.
- Slack: `slack.com` and its subdomains, plus common SSO providers (Google,
  Microsoft, Apple, Okta, OneLogin, Auth0, Duo, Ping, JumpCloud, GitLab).
- Mattermost: the server's host (http allowed only when the user entered an
  http server) plus the same SSO providers.

Every page gets a Safari token in its user agent (`WebClientUserAgent`);
without it the clients serve "unsupported browser" pages. Slack answers 403
below Safari 26, so its page is told at least 26 (`minimumSafari`); Slack
raises that bar twice a year (May and November). Google blocks its OAuth in
embedded web views (`disallowed_useragent`), hence the email-code hint.

## Memory

A signed-in page costs a lot: WhatsApp measured about 250 MB on the QR screen
and 1.0–1.2 GB signed in. So (`WebClientLifecycle`):

- Only the page on screen is alive. Switching to another account or
  messenger unloads the hidden page at once.
- Closing the panel unloads it after 2 minutes, so a quick reopen does not
  reload it. Incoming messages do not extend that.
- "Notifications in background", off by default, keeps a page loaded.
- Pages load when they come on screen; at launch only the background ones do.

On disk, each account's store holds the messenger's own data (cookies,
IndexedDB, localStorage: the sign-in, keys, recent messages) and WebKit's
cache of what the page fetched. Unloading a page drops that cache
(`WebClientDataStore.clearCache`); the session and the messenger's data stay.
Settings → Accounts shows each account's size on disk and a "Clear cache"
button. Measured 2026-11-29 before this: WhatsApp 52 MB (43 MB cache),
Telegram 36 MB (29 MB page data), Slack 29 MB (all cache).

## Privacy

Each account has its own persistent WebKit data store (`WebClientAccounts`),
so several accounts of one messenger stay signed in side by side. Removing an
account erases its store from the Mac; the messenger may still list Pocket
among its sessions (WhatsApp's "Linked devices") until the user ends it there.
Camera and microphone are denied; downloads go to the Downloads folder under
a sanitised name.

## Code

- `Sources/Modules/Chats/Core`: `Messenger`, `ChatAccount`, the
  `ChatConnection` contract and `ChatsService` (accounts, selection, screen,
  page lifecycle, notifications, unread total).
- `Sources/Modules/Chats/Web`: `WebClientConnection` and `WebClientPage` (the
  WKWebView with its crash-loop guard), the page's view, Mattermost's server
  screen. Pure logic in `Web/Logic/`, which the unit tests compile.
- `UI/`: the messenger picker and the header dropdowns. `Demo/`: demo mode
  shows the picker; it never loads a real page.

## To check live

Researched on 2026-11-29 from the clients' source and live probes, not yet
confirmed in the running app (see the plan's "Checks"): Slack's Google
sign-in in the panel, each page's title format and Notification API, memory
of each signed-in page, Mattermost SSO. A self-hosted identity provider
(company GitLab, Keycloak, ADFS) is not on the allow-list, so its redirect
opens in the browser instead of the panel.
