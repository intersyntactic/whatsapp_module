# Changelog

Each version is tagged `is_whatsapp_module-vX.Y.Z` (annotated) on main.
From 0.0.7 each is also published on pub.dev; earlier versions are tags
only, pinned by git.

## 0.6.0

- Moves to is_docking_station_api ^0.28.0. Each `MessageSaid` now says
  whether a person said it. Both translators say `notKnown`: neither Meta's
  webhook nor a linked sender carries a flag for a bot.

## 0.5.0

- Moves to is_docking_station_api ^0.27.0, where translators run inside the
  docking station and the separate-process answer types are gone. Neither
  translator used them.
- Breaking: `InboundMessage.fromPhone` is gone. Nothing read it, and
  `from_user_id` names the sender.
- A reply whose quoted `context.id` is not a message id is now unreadable,
  not a message quoting nothing, as a malformed `group_id` already was.
- Breaking: `recordEvent` and `connectToUnixSocket` take a `UnixSocketPath`
  (absolute, no NUL, fits `sun_path`) instead of a `String`. The relay
  refuses to start on a `LOGBOOK_SOCKET` that isn't one.

## 0.4.0

- Moves to is_airlock_api ^0.39.0, which replaces 0.38.0 in the checked_json
  0.6 window. A reply writer that throws while drawing, such as
  `LinkedReplyContent`, is now recorded as a `ReplyDoesNotFitEndpoint` deny
  instead of a throw out of `decided`.

## 0.3.0

- Moves to is_docking_station_api ^0.26.0, is_airlock_api ^0.38.0,
  is_conversation_vocabulary ^0.9.0 and is_content_id ^0.2.1 (dev), the
  checked_json 0.6 window's pins.
- Breaking: both translators' `step` returns a `StepTaken`.
  `EventTranslated` carries what it returned before.
- A body that can't be read is now `EventUnreadable`, not `NothingToAdmit`,
  so the station decides it unreadable and logs it instead of dropping it
  silently. That covers a linked entry that doesn't parse, a Cloud body
  that isn't a webhook, and a text message whose id, group id or author
  doesn't parse. Statuses, other message types and the account's own
  messages are still `NothingToAdmit`.
- New: `MessagesChange.leftOutAMessage` and
  `WhatsAppDelivery.leftOutAMessage`, which say whether a `messages` change
  held a message the parser couldn't read and left out.

## 0.2.0

- Moves to is_airlock_api ^0.37.0. `WritesReplyContentForDriver`, the one
  name taken from it, is unchanged; nothing here used `WaitingToStart` or
  asserted a refusal's text.
- Locks is_logbook_format 0.5.2 (dev), for the checked_json 0.6 window.

## 0.1.0

- Moves to checked_json ^0.6.0, is_shapes ^0.8.0, is_airlock_api ^0.36.0,
  is_docking_station_api ^0.24.0, is_conversation_vocabulary ^0.8.0,
  is_relayed_event_vocabulary ^0.6.0, is_web_request_vocabulary ^0.7.0 and
  is_web_address_vocabulary ^0.3.0. No public name here changes.
- A linked entry's fields are read with checked_json's `parsed` and
  `parsedOrNull`, so a refusal names the field's path and never its value.

## 0.0.9

- Moves to is_airlock_api ^0.34.0, is_conversation_vocabulary ^0.6.0,
  is_docking_station_api ^0.23.0, is_relayed_event_vocabulary ^0.4.0,
  is_sign_in_vocabulary ^0.1.4 and is_logbook_format ^0.5.0 (dev).
  `WritesReplyContentForDriver`, the one name taken from is_airlock_api, is
  unchanged.
- The Cloud route still hands out no reply endpoint: WhatsApp nests its
  text at `text.body`, which conversation vocabulary 0.6's pinned body
  can't express. The route waits for its writer's own body shape.

## 0.0.8

- Moves to is_docking_station_api ^0.21.0, is_airlock_api ^0.31.0,
  is_conversation_vocabulary ^0.5.1, is_web_request_vocabulary ^0.5.0,
  is_web_address_vocabulary ^0.2.0 and is_logbook_format ^0.3.0 (dev).
  Takes is_relayed_event_vocabulary ^0.2.0 directly, where
  `RelayedEventSource` and `encodeRelayedEvent` now live.
- Removes `whatsappReplyEndpoint`, and a Cloud message is said with no
  reply endpoint. WhatsApp's message body nests its text, which no reply
  endpoint in is_conversation_vocabulary 0.5 can express, so the Cloud
  route has no replies until its writer has its own body shape.
- `Recorded` carries no entry hash; nothing read it.
- `recordEvent` takes the function it connects with (default
  `connectToUnixSocket`), and writes only on a connection made within its
  deadline; one that lands after it is closed unwritten.
- `whatsappTextRequest` is a `ProposedRequest.change` whose body carries
  its content type, `application/json` (was a
  `content-type: application/json; charset=utf-8` header).
- The Cloud relay answers a body over its cap that has no declared
  length, instead of crashing the handler and leaving the sender with no
  answer.
- The README checks the Cloud relay against is_relay's "What a source
  must supply" list, with one issue per gap.

## 0.0.7

- Owns the linked entry types (`LinkedEntry`, `LinkedChat`, `LinkedSender`
  and the rest) that read and write `whatsapp-linked-event` entries,
  copied unchanged from is_whatsapp_linked_device_api 0.4.2, which this
  package replaces. The main library exports them as that package did. No
  wire change.
- First version published on pub.dev.
- The README warns that the linked-device route uses an unofficial client
  and can get a WhatsApp account banned.

## 0.0.6

- On the checked_json 0.5 / is_shapes 0.7 line: is_docking_station_api
  ^0.18.0, is_airlock_api ^0.29.0, is_conversation_vocabulary ^0.3.3 and
  is_web_address_vocabulary ^0.1.4.
- A malformed group id refuses its message instead of reading as a
  private chat; an out-of-range timestamp reads as no time instead of
  throwing.

## 0.0.5

- Moves to is_docking_station_api ^0.15.0. No code change.

## 0.0.4

- Moves to is_airlock_api ^0.28.0. No code change.

## 0.0.3

- The linked translator names `RepliesThroughDriverToAddress` (the chat's
  address) as each message's reply endpoint.
- `WhatsAppText.split` cuts only between grapheme clusters.

## 0.0.2

- First tagged version.
