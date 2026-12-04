import 'package:is_conversation_vocabulary/is_conversation_vocabulary.dart'
    show AddressInExternalSystem;
import 'package:is_shapes/is_shapes.dart' show ActorId;
import 'package:is_whatsapp_module/is_whatsapp_module.dart';
import 'package:test/test.dart';

WhatsAppJid _jid(String s) => WhatsAppJid.parse(s)!;
AddressInExternalSystem _address(String s) => AddressInExternalSystem.parse(s)!;
ActorId _actor(String s) => ActorId.parse(s)!;

void main() {
  group('a chat as an address', () {
    final directMessage = LinkedChat.parse('123456789012345@lid')!;
    final group = LinkedChat.parse('120363000000000001@g.us')!;
    final oldGroup = LinkedChat.parse('61400000001-1600000000@g.us')!;

    test('is whatsapp-linked: and the JID', () {
      expect(
        directMessage.address(),
        _address('whatsapp-linked:123456789012345@lid'),
      );
      expect(
        group.address(),
        _address('whatsapp-linked:120363000000000001@g.us'),
      );
    });

    for (final chat in [directMessage, group, oldGroup]) {
      test('reads back as the same chat: $chat', () {
        expect(LinkedChat.parseAddress(chat.address()), chat);
      });
    }

    test('is null for another source', () {
      expect(
        LinkedChat.parseAddress(_address('teams:123456789012345@lid')),
        isNull,
      );
      expect(
        LinkedChat.parseAddress(_address('whatsapp:123456789012345@lid')),
        isNull,
      );
    });

    test('is null for a JID a chat refuses', () {
      for (final rest in [
        '61400000001@s.whatsapp.net',
        '123456789012345:4@lid',
        'nonsense',
      ]) {
        expect(
          LinkedChat.parseAddress(_address('whatsapp-linked:$rest')),
          isNull,
          reason: rest,
        );
      }
    });
  });

  group('a sender as an actor', () {
    final lid = _jid('123456789012345@lid');
    final phoneNumber = _jid('61400000001@s.whatsapp.net');
    final both = LinkedSender.of(lid: lid, phoneNumber: phoneNumber)!;
    final lidOnly = LinkedSender.of(lid: lid)!;
    final phoneNumberOnly = LinkedSender.of(phoneNumber: phoneNumber)!;

    test('is by the LID when there is one, else the phone number', () {
      expect(both.actorId(), _actor('whatsapp-linked:123456789012345@lid'));
      expect(lidOnly.actorId(), _actor('whatsapp-linked:123456789012345@lid'));
      expect(
        phoneNumberOnly.actorId(),
        _actor('whatsapp-linked:61400000001@s.whatsapp.net'),
      );
    });

    for (final sender in [both, lidOnly, phoneNumberOnly]) {
      test('reads back as its actor JID: $sender', () {
        expect(LinkedSender.actorJidOf(sender.actorId()), sender.actorJid);
      });
    }

    test('is null for another source, a group or a device', () {
      for (final id in [
        'slack:T0001/U024BE7LH',
        'whatsapp:123456789012345@lid',
        'whatsapp-linked:120363000000000001@g.us',
        'whatsapp-linked:123456789012345:4@lid',
      ]) {
        expect(LinkedSender.actorJidOf(_actor(id)), isNull, reason: id);
      }
    });
  });
}
