# Yandex CalDAV with an OAuth key

Question (#233 "Further Notes", #240): does Yandex CalDAV
(`https://caldav.yandex.ru`) accept an OAuth key from a Yandex ID sign-in,
and which permission grants it? Checked 2026-11-30.

## Verdict

**Confirmed.** `caldav.yandex.ru` accepts a Yandex ID OAuth key in the
header `Authorization: OAuth <token>`. The permission is `calendar:all`
("read and change the contents of calendars and to-do lists"). The client
sends the key with the `OAuth` scheme, like Yandex Disk and
`login.yandex.ru/info`.

## Primary source

Yandex 360 for Business, admin help, "Service applications"
(<https://yandex.ru/support/yandex-360/business/admin/ru/security-service-applications>,
English: <https://yandex.com/support/yandex-360/business/admin/en/security-service-applications>):

> С использованием OAuth-токенов можно взаимодействовать с Яндекс Календарем
> пользователей по протоколу CalDAV.

Its examples:

```
curl -v "https://caldav.yandex.ru/calendars/<user_email>/events-default/<event_uid>.ics" \
  -H "Authorization: OAuth <oauth_token>" \
  -H "Content-type: text/ics" \
  -X PUT ...
```

The token there is a user token got by token exchange for a service
application; it is a regular Yandex ID OAuth token for that user, so the
server side (CalDAV accepting `Authorization: OAuth`) is the same for a token
from the ordinary authorization-code flow. The page also documents the
non-standard `X-TELEMOST-REQUIRED` / `X-TELEMOST-CONFERENCE` properties.

The page does not name the calendar permission. The Yandex ID permission
list is shown only in the app registration form (oauth.yandex.ru/client/new);
the public scope reference page could not be fetched (404).

## Secondary evidence (permission name)

- ai-forever/giga_agent (Sber's open-source agent),
  `backend/giga_agent/modules/integrations/yandex_calendar/provider.py`
  (<https://github.com/ai-forever/giga_agent>): ordinary OAuth2 flow at
  `oauth.yandex.ru`, `CALENDAR_SCOPE = "calendar:all"`, and
  "ходим им в caldav.yandex.ru заголовком `Authorization: OAuth <token>`".
- 1C-Bitrix marketplace module "Онлайн-запись Яндекс Календарь"
  (<https://marketplace.1c-bitrix.ru/solutions/pcode.yandexcalendar/>)
  quotes the registration form: "Чтение и изменение содержимого календарей и
  списков дел (calendar:all)".
- Habr, "Подключаем российские AI-сервисы к OpenClaw…"
  (<https://habr.com/ru/articles/996966/>): `calendar:all` —
  "Чтение/запись событий календаря"; "Используется прямое CalDAV API
  Yandex.Calendar с OAuth авторизацией"; collections are
  `/calendars/{login}@yandex.ru/events-{id}/`, PROPFIND finds them.
- Counter-note: MilekhinAV/Y360_import_ics
  (<https://github.com/MilekhinAV/Y360_import_ics>) says adding
  `calendar:all` to a *service application's* permission JSON does not give
  it calendar management. That is about org-wide service applications, not a
  user's own sign-in.

## What the owner must do

Add the permission "Календарь → Чтение и изменение содержимого календарей и
списков дел" (`calendar:all`) and keep `login:email` on the Yandex app
registration, then check by hand with a real account (#233 testing notes).
