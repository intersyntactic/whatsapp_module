# is_whatsapp_module

The WhatsApp module for intersyntactic: what people say to Claude's WhatsApp
number, taken in as events in the logbook, and the docking station's reading
of them.

## Warning: the linked-device route can get a WhatsApp account banned

This package is not affiliated with, authorized or endorsed by WhatsApp or
Meta.

Its linked-device route reads and writes the entries of an unofficial
WhatsApp client, a linked device that talks WhatsApp's multi-device protocol
the way WhatsApp Web does. WhatsApp's Terms of Service say you must not
"directly, indirectly, through automated or other means, access, use, copy,
adapt" the service in the ways they list, and that if you break them
WhatsApp "may take action with respect to your account, including disabling
or suspending your account". Running an unofficial client, and having a
program send messages through it, can lead to exactly that. Use only a number you can afford to lose, never send bulk or
unsolicited messages, and read the terms for your own region first.

The Cloud API route is Meta's official Business API, and Meta's business
terms and messaging policies govern it instead.

## Status

WhatsApp reaches intersyntactic two ways, and this module serves both.

- **The Cloud API**, Meta's Business API. Messages come in through the relay
  here. A send is a web request (`lib/src/whatsapp_requests.dart`) that
  the airlock grants and the web request driver signs with a
  `bearer-token` sign-in. A message carries no reply endpoint yet:
  WhatsApp's body nests its text, which no reply endpoint can express, so
  nothing replies on this route until the Cloud reply writer has its own
  body shape. Its Groups API needs an Official Business Account,
  so without one this route serves one-to-one chats.
- **A linked device**,
  [whatsapp_linked_device](https://github.com/intersyntactic/whatsapp_linked_device):
  a Dart client of WhatsApp's multi-device protocol, where Claude's number
  is an ordinary member of real groups. It holds its own long-lived session
  and is its own driver, so its messages neither come through the relay
  here nor go out through the web request driver.

What both share: recording each event to the logbook
(`lib/src/record_event.dart`) and dropping repeats by message id. Each
route has its own translator for the docking station:
`WhatsAppEventTranslator` for the Cloud route and `LinkedEventTranslator`
for the linked device.

The translators run inside the docking station, not as programs of their
own. `runDockingStation` takes its translators as a parameter, and the
station's `main` lives in an infra package that depends on the station and
on each module and lists their translators. A fix here is released, that
package moves to it, and the station binary is rebuilt; the station's own
repo does not change.

## Sending through the Cloud API

`whatsappTextRequest` describes one text message as a `ProposedRequest`; it
sends nothing. A trajectory's rule grants it under
`whatsappSendPrefix(<phone number id>)`, which is `/v27.0/<id>/`, and the
sign-in's `pathPrefixes` pin the token to the same prefix. The token can send
from every number on the business account, and the pin is what holds it to
this one. The prefix does not cover `/v27.0/<id>` itself, where the number's
webhook is set.

Text over Meta's 4,096-character limit is split with `WhatsAppText.split`,
at whitespace where it can be, and otherwise between the characters a reader
sees (grapheme clusters), so an emoji, a flag or a letter with its marks is
never split across messages. The one exception is a single cluster longer
than a whole message, which is cut between code points.

## The Cloud API relay

```
Meta ──POST (X-Hub-Signature-256)──▶ relay ──event, byte for byte──▶ logbook
          GET  (hub.* handshake)       │ checks the signature on the raw
                                       │ bytes, holds the body to one phone
                                       │ number, drops repeats by key,
                                       │ answers 200 only once recorded
```

- **The signature proves the app, not the number.** One Meta app serves every
  number on the business account, so after the HMAC check each `messages`
  change is held to `WHATSAPP_PHONE_NUMBER_ID`.
- **Meta's signature carries no time.** A captured body stays validly signed
  for good. The docking station's event keys keep a replay from counting
  twice. The repeat filter here is meant to go
  ([#20](https://github.com/intersyntactic/whatsapp_module/issues/20)).
- **Repeats are keyed by what a body carries:** a message by its id, a status
  by its message, state and participant (a group sends `delivered` and `read`
  once per participant).
- **Accepted is not delivered.** Statuses are recorded as events like
  messages.
- **The secrets can't be read back.** `MetaAppSecret` and
  `WebhookVerifyToken` each do their one check and have no getter, and the
  relay logs no query string, so neither spelling of the verify token
  (`hub.verify_token`, `hub_verify_token`) reaches a log.

### Running it

```
CREDENTIALS_DIRECTORY=<holds meta-app-secret and whatsapp-verify-token> \
WHATSAPP_PHONE_NUMBER_ID=<from GET /<WABA id>/phone_numbers> \
LOGBOOK_SOCKET=<the logbook writer's Unix socket> \
  dart run bin/whatsapp_relay.dart
```

It listens on `127.0.0.1:8088` for a TLS proxy in front. The callback is
`https://<host>/whatsapp/webhook`, set as the phone number's
`override_callback_uri`.

### Against is_relay's list

This relay writes to the logbook itself rather than through
[is_relay](https://pub.dev/packages/is_relay), so it answers is_relay's
[What a source must supply](https://github.com/intersyntactic/relay/blob/main/DESIGN.md#what-a-source-must-supply)
and keeps its rules by hand. Where it falls short, the issue is linked.
Moving onto is_relay's `RelayServer` would close most of them at once:
[#26](https://github.com/intersyntactic/whatsapp_module/issues/26).

Meta's facts below are from its
[WhatsApp webhooks page](https://developers.facebook.com/docs/whatsapp/webhooks).

1. **The check.** An HMAC-SHA256 of the raw body under the Meta app's secret
   (`X-Hub-Signature-256`), checked before anything parses the body; then
   every change is held to `WHATSAPP_PHONE_NUMBER_ID`. What is recorded is
   a **projection**: the body cut into one body per message, status or other
   change (`WhatsAppDelivery.oneItemBodies`), each still shaped like a
   webhook body. Each keeps its message's `id`, so the `EventKey` survives
   the cut, and the cut is deterministic for the same bytes in. It carries
   **no version**:
   [#25](https://github.com/intersyntactic/whatsapp_module/issues/25).
2. **The budget.** Meta publishes no deadline for an answer. There is no
   single budget: the body read gets 10 s, then each item's write gets 5 s
   in turn, so a batch of N items can take 10 s + 5 s × N:
   [#22](https://github.com/intersyntactic/whatsapp_module/issues/22).
3. **The body cap and the write-rate bound.** The cap is 1 MiB, refused
   at the door when declared, while reading when not. Meta's payloads "can
   be up to 3 MB", so the cap refuses honest traffic:
   [#19](https://github.com/intersyntactic/whatsapp_module/issues/19).
   A body over the cap with no `Content-Length` crashes the handler, which
   answers nothing:
   [#18](https://github.com/intersyntactic/whatsapp_module/issues/18), fixed
   by [#28](https://github.com/intersyntactic/whatsapp_module/pull/28).
   There is no write-rate bound:
   [#24](https://github.com/intersyntactic/whatsapp_module/issues/24).
4. **A non-2xx.** Meta retries any answer other than 200 "with decreasing
   frequency until the request succeeds, for up to 7 days", refusals
   included, and sends retries to every app subscribed to the account,
   which "can result in duplicate webhook notifications". Meta states no
   cost for repeated failures, such as disabling the webhook. Its retries
   are the recovery path, so this module runs no sweep.
5. **What the signature covers.** The body, under the app's secret. It
   covers no time, so a captured body stays validly signed for good, and
   it names only the app, which serves every number on the business
   account. That is why each change is held to one number. A replayed body
   is written again and decided once by its `EventKey` (point 7), and
   nothing bounds how many entries replays can write (point 3). Because the
   relay records a projection, an entry is not the bytes Meta signed and
   carries no proof that Meta sent it.
6. **Nothing outside the signature decides what is recorded.** The check
   reads one header, `X-Hub-Signature-256`, and only to decide authenticity.
   The path, the method and `Content-Length` decide only whether to refuse at
   the door. The phone number and the items recorded come from the signed
   body.
7. **Redelivery is harmless.** `WhatsAppEventTranslator` keys each message
   by Meta's own message id (`EventKey.parse(m.id.value)`), so a retry, a
   batched retry whose bytes differ, or a replay is decided once. Statuses
   and other changes are `NothingToAdmit` and carry no key.
8. **Configuration fails closed.** The relay refuses to start (exit 78)
   when `CREDENTIALS_DIRECTORY` is unset, `meta-app-secret` or
   `whatsapp-verify-token` is missing or blank, `WHATSAPP_PHONE_NUMBER_ID`
   is not 5 to 30 digits, `LOGBOOK_SOCKET` is unset, or `PORT` or `HOST`
   is set to something that isn't a port or an IP. A logbook that isn't
   answering yet is the other kind: the relay starts, and every delivery
   gets a 500 until the logbook answers.

is_relay's own rules:

- **No seen set.** It keeps one, and answers a repeat 200 without a write:
  [#20](https://github.com/intersyntactic/whatsapp_module/issues/20).
- **No 2xx without a write.** Broken twice: by the repeat answer above, and
  by a delivery for another number, answered 200 and not recorded:
  [#21](https://github.com/intersyntactic/whatsapp_module/issues/21).
  Every other 200 follows a write of every item.
- **A cap on requests in flight.** None:
  [#23](https://github.com/intersyntactic/whatsapp_module/issues/23).
- **The write's timeout is the budget remaining.** It is a fixed 5 s per
  item:
  [#22](https://github.com/intersyntactic/whatsapp_module/issues/22).

## Tests

```
dart pub get
dart analyze --fatal-infos
dart test
```

Each guard is mutation-tested: deleting it alone turns a test red.
