/// The relay's way to the logbook: the logbook writer's Unix socket.
///
/// Nothing is decided about an event, so nothing stands between the relay
/// and the writer. The writer knows the relay by the user at the other end
/// of its socket, and its sender table must let that user send
/// `whatsapp-event`.
///
/// The wire is the logbook writer's: one connection per entry, the request
/// `<kind>\n<previous>\n<body>` with the write side then closed, and one
/// line back, `ok <entry id>`, `refused <why>` or `failed <why>`.
///
/// The same as teams_module's: the two relays share the wire, not a package.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:is_relayed_event_vocabulary/is_relayed_event_vocabulary.dart'
    show RelayedEventSource, encodeRelayedEvent;

import 'unix_socket_path.dart';

/// What the writer said became of one event.
sealed class RecordAnswer {
  const RecordAnswer();

  /// The writer's answer [line], read strictly: anything but one of its
  /// three answers is [RecordUnanswered], so Meta is sent a 5xx and sends
  /// it again. A second send can at worst record an event twice, which the
  /// reading drops by key; reading an answer it can't read as recorded
  /// could lose one.
  static RecordAnswer read(String line) => switch (line.split(' ')) {
    ['ok', final hash] when _hex.hasMatch(hash) => const Recorded(),
    ['refused', final why, ...final rest] => RecordRefused(
      [why, ...rest].join(' '),
    ),
    ['failed', final why, ...final rest] => RecordFailed(
      [why, ...rest].join(' '),
    ),
    _ => RecordUnanswered('not an answer the writer gives: $line'),
  };

  static final _hex = RegExp(r'^[0-9a-f]+$');
}

/// Recorded: Meta may be told it arrived.
final class Recorded extends RecordAnswer {
  const Recorded();
}

/// Refused before anything was added. A refusal of the kind itself means
/// the sender table doesn't let the relay's user send `event`, which no
/// retry will fix: the log says so.
final class RecordRefused extends RecordAnswer {
  const RecordRefused(this.why);
  final String why;
}

/// The add failed partway, and the entry may be in anyway. Meta is sent a
/// 5xx and sends it again, which may record it twice; not sending it again
/// could lose it.
final class RecordFailed extends RecordAnswer {
  const RecordFailed(this.why);
  final String why;
}

/// No answer that could be read: the socket unreachable, closed before
/// answering, silent past the deadline, or an answer the writer doesn't
/// give.
final class RecordUnanswered extends RecordAnswer {
  const RecordUnanswered(this.why);
  final String why;
}

/// Records [bytes] from [source] at the writer's [socketPath], as an entry
/// of kind `<source>-event` that starts its own chain, written by the
/// docking station's own [encodeRelayedEvent] so its `RelayedEvent.read`
/// reads it back. Meta wants an answer within seconds, so [timeout] stays
/// short.
Future<RecordAnswer> recordEvent(
  UnixSocketPath socketPath, {
  required RelayedEventSource source,
  required Uint8List bytes,
  DateTime? at,
  Duration timeout = const Duration(seconds: 5),
  Future<Socket> Function(UnixSocketPath socketPath) connect =
      connectToUnixSocket,
}) async {
  final (kind, entry) = encodeRelayedEvent(
    source,
    at: at ?? DateTime.now().toUtc(),
    bytes: bytes,
  );
  final unanswered = RecordUnanswered(
    'no answer within ${timeout.inMilliseconds}ms',
  );
  final elapsed = Stopwatch()..start();
  final connecting = connect(socketPath);
  final Socket socket;
  try {
    socket = await connecting.timeout(timeout);
  } on TimeoutException {
    // A connection that lands after the deadline is closed unwritten.
    connecting.then((late) => late.destroy(), onError: (_) {}).ignore();
    return unanswered;
  } on SocketException catch (e) {
    return RecordUnanswered('socket: ${e.message}');
  }
  final left = timeout - elapsed.elapsed;
  // With no time left, a write would flush before any deadline could stop
  // it, and be recorded behind the unanswered this returns.
  if (left <= Duration.zero) {
    socket.destroy();
    return unanswered;
  }
  try {
    socket
      ..add(utf8.encode('${kind.name}\n-\n'))
      ..add(entry);
    return await () async {
      // The writer reads the request to its end: closing the write side is
      // what tells it the request is whole.
      await socket.close();
      final answer = (await utf8.decoder.bind(socket).join()).trim();
      return answer.isEmpty
          ? const RecordUnanswered('closed before answering')
          : RecordAnswer.read(answer);
    }().timeout(left);
  } on TimeoutException {
    return unanswered;
  } on SocketException catch (e) {
    return RecordUnanswered('socket: ${e.message}');
  } finally {
    socket.destroy();
  }
}

/// Connects to the Unix socket at [socketPath].
Future<Socket> connectToUnixSocket(UnixSocketPath socketPath) => Socket.connect(
  InternetAddress(socketPath.path, type: InternetAddressType.unix),
  0,
);
