# Chats module

Decisions agreed on 2026-11-27 for turning the Chats tab (today a "coming soon"
placeholder, `ModuleTab.chats`) into a release feature: read and answer the
messengers the user already uses, without leaving the widget.

## Messengers

| Messenger  | Integration                         | Sign-in                                         |
|------------|-------------------------------------|-------------------------------------------------|
| Telegram   | Native, TDLib (user account)         | QR code; fallback phone + code + 2FA password   |
| Slack      | Native, Web API + real-time events  | OAuth via the worker (see below)                |
| Mattermost | Native, REST + websocket            | Server URL + login/password, or personal token  |
| WhatsApp   | Embedded web.whatsapp.com (WKWebView) | QR code inside the web page                   |

Instagram is dropped. WhatsApp has no official API for personal accounts, so it
is the web client as-is; we don't scrape its DOM.

## Layout

- An empty module shows a picker of messengers. Picking one leads to its
  sign-in.
- Once signed in, the module shows only that messenger's chats.
- The header has two dropdowns, like the provider picker in the Assistant:
  1. Messenger.
  2. Account or workspace of that messenger, with "Add…". What it lists
     depends on the messenger (Slack workspaces, Telegram accounts, Mattermost
     servers).
- WhatsApp widens the panel to about 700pt, since the web client needs room.

## Chats and history

- Chat list sorted by latest activity; the people who write most float up.
- Slack shows all channels and DMs the user is in.
- Each chat loads the 30 latest messages.
- Search for a contact or channel to start a new conversation.
- Opening a chat marks it read in the messenger.

## Actions

- Text messages.
- Emoji from our own compact picker (recent first, categories, search). The
  list is bundled from Unicode emoji data; macOS renders the glyphs.
- Reactions through each messenger's API. Telegram limits them per chat, so we
  fetch the allowed set; Slack and Mattermost accept any emoji, including
  custom workspace emoji.
- Reply to a message.
- Forward: natively within the same messenger; to another messenger as text
  marked "Forwarded from …".
- Files: send via a paperclip button, drag and drop onto the panel, or ⌘V for
  images. The messenger handles the file; we only upload it. In history,
  images show as previews, other files as a name with an Open button.

## Voice messages

- Click to start and stop recording; play it back before sending.
- Telegram gets a real voice note (OGG/Opus with a waveform), which needs
  libopus.
- Slack and Mattermost get an audio file.
- Incoming voice messages play inside the widget (Telegram's OGG/Opus needs the
  same decoder).
- Builds on the microphone handling in `SpeechCaptureService`, but writes audio
  to a file instead of transcribing it.

## Notifications

- A new message shows in the live event pill: sender and the start of the text.
  Clicking it opens that chat, switching messenger and account if needed.
- The Chats icon shows an unread badge.
- Chats muted in the messenger stay silent here.
- No quick reply from the pill in v1.

## Background and memory

- Native messengers (Telegram, Slack, Mattermost) stay connected all the time;
  they are light (tens of MB).
- WhatsApp is a full web page (hundreds of MB). Only the open one stays alive;
  it unloads after 10 minutes without activity. Each WhatsApp account has a
  "Notifications in background" switch, off by default, which keeps it loaded.

## Credentials and privacy

- All user tokens and sessions are stored locally, in the Keychain through
  `SecretVault`. TDLib's database and WhatsApp's web data stay on the Mac.
- Slack OAuth needs our Slack app's client secret. It lives only in the worker,
  never in the app. The worker exchanges the OAuth code for the user's token
  and returns it to Pocket straight away; it never stores or logs the token.
- Telegram needs our own `api_id`/`api_hash` from my.telegram.org.
- Accounts are signed out and removed in Settings → Accounts, next to Email.

## Out of scope for v1

Editing and deleting own messages, searching messages, typing indicators,
calls, creating groups, Telegram stickers, Instagram.

## Open

- Release order of the messengers: to be decided later.
