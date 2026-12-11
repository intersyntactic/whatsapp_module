/// Deletes each guard alone, runs the tests, and restores the file. A
/// mutant the tests don't kill is a guard no test holds; one whose code it
/// can't find (`??`) has gone stale and needs its anchor rewritten.
///
///   dart run tool/mutate.dart [package root, default: the current folder]
library;

import 'dart:io';

typedef Mutant = ({String name, String file, String from, String to});

const mutants = <Mutant>[
  (
    name: 'signature check deleted',
    file: 'lib/src/whatsapp_gate.dart',
    from: "  if (!secret.signed(body, signatureHeader)) {\n    return const DeliveryRefused(403, 'signature does not match');\n  }\n",
    to: '',
  ),
  (
    name: 'digest compare always true',
    file: 'lib/src/meta_secrets.dart',
    from: '    return diff == 0;\n  }\n\n  /// The 32',
    to: '    return true;\n  }\n\n  /// The 32',
  ),
  (
    name: 'sha256= prefix check deleted',
    file: 'lib/src/meta_secrets.dart',
    from: 'if (header == null || !header.startsWith(prefix)) return null;',
    to: 'if (header == null) return null;',
  ),
  (
    name: 'verify token check deleted',
    file: 'lib/src/whatsapp_gate.dart',
    from: 'subscribing && tokenMatches &&',
    to: 'subscribing &&',
  ),
  (
    name: 'token length check deleted',
    file: 'lib/src/meta_secrets.dart',
    from: 'var diff = g.length ^ _bytes.length;',
    to: 'var diff = 0;',
  ),
  (
    name: 'subscribe mode check deleted',
    file: 'lib/src/whatsapp_gate.dart',
    from: 'if (subscribing && tokenMatches',
    to: 'if (tokenMatches',
  ),
  (
    name: 'challenge shape check deleted',
    file: 'lib/src/whatsapp_gate.dart',
    from: '&& _challenge.hasMatch(challenge)',
    to: '',
  ),
  (
    name: 'repeat filter deleted',
    file: 'lib/src/whatsapp_gate.dart',
    from: '  if (keys.isNotEmpty && keys.every(hasSeen)) return const DeliveryRepeated();\n',
    to: '',
  ),
  (
    name: 'relay marks nothing seen',
    file: 'lib/src/whatsapp_relay.dart',
    from: '          _markSeen(k, now);',
    to: '          k.hashCode;',
  ),
  (
    name: 'relay keeps keys after a failed record',
    file: 'lib/src/whatsapp_relay.dart',
    from: '          keys.forEach(_seen.remove);\n',
    to: '',
  ),
  (
    name: 'phone number check deleted',
    file: 'lib/src/whatsapp_gate.dart',
    from: '  if (others.isNotEmpty) return DeliveryNotForThisNumber(others);\n',
    to: '',
  ),
  (
    name: 'status key drops participant',
    file: 'lib/src/whatsapp_gate.dart',
    from: r":${s.participant?.value ?? '-'}",
    to: '',
  ),
  (
    name: '200 sent though unrecorded',
    file: 'lib/src/whatsapp_relay.dart',
    from: "          return _end(req, HttpStatus.internalServerError);\n        }\n        log(\n          'whatsapp relay: 200",
    to: "          return _end(req, HttpStatus.ok);\n        }\n        log(\n          'whatsapp relay: 200",
  ),
  (
    name: 'text length check deleted',
    file: 'lib/src/whatsapp_requests.dart',
    from: ' || s.runes.length > maxCharacters',
    to: '',
  ),
  (
    name: 'text blank check deleted',
    file: 'lib/src/whatsapp_requests.dart',
    from: '_isBlank(s) || s.runes',
    to: 's.runes',
  ),
  (
    name: 'text counted in UTF-16 units',
    file: 'lib/src/whatsapp_requests.dart',
    from: 's.runes.length > maxCharacters',
    to: 's.length > maxCharacters',
  ),
  (
    name: 'split ignores whitespace',
    file: 'lib/src/whatsapp_requests.dart',
    from: '        if (pastHalfway && _isGapCluster(clusters[end])) gapPastHalfway = end;\n',
    to: '',
  ),
  (
    name: 'send prefix loses the number',
    file: 'lib/src/whatsapp_requests.dart',
    from: "PathPrefix.parse('/\$graphVersion/\${from.value}/')!",
    to: "PathPrefix.parse('/\$graphVersion/')!",
  ),
  (
    name: 'phone number takes a plus',
    file: 'lib/src/whatsapp_requests.dart',
    from: r"RegExp(r'^[1-9][0-9]{5,14}$')",
    to: r"RegExp(r'^\+?[1-9][0-9 ]{1,20}$')",
  ),
  (
    name: 'malformed quoted id quotes nothing',
    file: 'lib/src/whatsapp_delivery.dart',
    from:
        "WhatsAppMessageId.parse(s) ??\n"
        "                (throw const FormatException('context.id: not a message id'))",
    to: 'WhatsAppMessageId.parse(s)',
  ),
];

Future<void> main(List<String> args) async {
  final root = args.isEmpty ? Directory.current.path : args.single;
  var survivors = 0;
  for (final m in mutants) {
    final file = File('$root/${m.file}');
    final src = file.readAsStringSync();
    final count = m.from.allMatches(src).length;
    if (count != 1) {
      stdout.writeln('??        ${m.name}: found ${count}x');
      survivors++;
      continue;
    }
    file.writeAsStringSync(src.replaceFirst(m.from, m.to));
    final ProcessResult r;
    try {
      r = await Process.run('dart', ['test'], workingDirectory: root);
    } finally {
      file.writeAsStringSync(src);
    }
    final killed = r.exitCode != 0;
    if (!killed) survivors++;
    stdout.writeln('${killed ? 'KILLED  ' : 'SURVIVED'}  ${m.name}');
  }
  exitCode = survivors == 0 ? 0 : 1;
}
