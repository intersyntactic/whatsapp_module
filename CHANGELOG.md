# Changelog

Each version is tagged `is_whatsapp_module-vX.Y.Z` (annotated) on main.
From 0.0.7 each is also published on pub.dev; earlier versions are tags
only, pinned by git.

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
