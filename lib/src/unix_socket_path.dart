/// Where a Unix socket lives, checked once where a path is read in.
library;

import 'dart:convert';
import 'dart:io';

/// The absolute path of a Unix socket: no NUL, and short enough for this
/// platform's `sun_path`.
final class UnixSocketPath {
  const UnixSocketPath._(this.path);

  final String path;

  /// `sun_path` holds 104 bytes on macOS and 108 on Linux, the terminating
  /// NUL included.
  static final _longest = Platform.isMacOS ? 103 : 107;

  /// [path] as a socket path; null unless it is one.
  static UnixSocketPath? parse(String path) =>
      path.startsWith('/') &&
          !path.contains('\u0000') &&
          utf8.encode(path).length <= _longest
      ? UnixSocketPath._(path)
      : null;

  @override
  String toString() => path;
}
