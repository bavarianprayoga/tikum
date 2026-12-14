import 'dart:async' show unawaited;
import 'dart:convert' show jsonDecode, jsonEncode;
import 'dart:io';
import 'dart:isolate' show Isolate;

/// The signed-in user's last API answers, kept on the device so the app
/// opens on them while it loads the current ones (architecture.md § Data
/// freshness). One JSON file per key in `<root>/<userId>/`.
///
/// Opening a user's store deletes any other user's folder (a sign-out cut
/// short) and the copies not written for [maxAge]. Signing out deletes
/// every copy ([clear]).
class LocalStore {
  LocalStore(this._root, this.userId)
    : _dir = Directory('${_root.path}/$userId') {
    _tidied = _tidy();
  }

  final Directory _root;
  final Directory _dir;
  late final Future<void> _tidied;

  /// The signed-in user: `auth.users.id`, which is also their `profiles.id`
  /// (Me's id).
  final String userId;

  /// Copies not written for this long are deleted when a store opens.
  static const maxAge = Duration(days: 30);

  /// Copies of at least this size are decoded off the UI isolate, as Dio's
  /// BackgroundTransformer does with API answers.
  static const _isolateFrom = 50 * 1024;

  bool _closed = false;

  /// The last write of each key: writes of one key run one after another,
  /// so the last answer is the one kept.
  final _writes = <String, Future<void>>{};

  File _file(String key) =>
      File('${_dir.path}/${Uri.encodeComponent(key)}.json');

  /// The copy of [key], or null when there is none or it can't be read.
  /// It waits for the tidy-up and for the key's last write.
  Future<Object?> read(String key) async {
    await _tidied;
    await _writes[key];
    final file = _file(key);
    try {
      if (await file.length() < _isolateFrom) {
        return jsonDecode(await file.readAsString());
      }
      final path = file.path;
      return await Isolate.run(() => jsonDecode(File(path).readAsStringSync()));
    } on IOException {
      return null;
    } on FormatException {
      return null;
    }
  }

  /// Keeps [json] as the copy of [key]. It's written to a new file that then
  /// replaces the old one, so a copy is never half written.
  Future<void> write(String key, Object? json) {
    if (_closed) return Future.value();
    final text = jsonEncode(json);
    final previous = _writes[key] ?? Future<void>.value();
    final next = _writes[key] = previous.then((_) => _replace(key, text));
    unawaited(
      next.whenComplete(() {
        if (identical(_writes[key], next)) _writes.remove(key);
      }),
    );
    return next;
  }

  Future<void> _replace(String key, String text) async {
    if (_closed) return;
    final file = _file(key);
    final temp = File('${file.path}.tmp');
    try {
      await _dir.create(recursive: true);
      await temp.writeAsString(text, flush: true);
      if (_closed) {
        await temp.delete();
      } else {
        await temp.rename(file.path);
      }
    } on IOException {
      // Not kept this time: the next answer is.
    }
  }

  /// Stops writing, for the user signed out: done once the writes under
  /// way are, so [clear] runs after them.
  Future<void> close() {
    _closed = true;
    return Future.wait(_writes.values);
  }

  /// Deletes every user's copies.
  static Future<void> clear(Directory root) async {
    try {
      await root.delete(recursive: true);
    } on IOException {
      // Nothing kept.
    }
  }

  Future<void> _tidy() async {
    final cutoff = DateTime.now().subtract(maxAge);
    for (final entry in await _entries(_root)) {
      if (entry is! Directory || entry.path == _dir.path) continue;
      try {
        await entry.delete(recursive: true);
      } on IOException {
        // Tried again when a store next opens.
      }
    }
    for (final entry in await _entries(_dir)) {
      try {
        if (entry is File && (await entry.lastModified()).isBefore(cutoff)) {
          await entry.delete();
        }
      } on IOException {
        // Tried again when a store next opens.
      }
    }
  }

  /// What [dir] holds: nothing before the first copy is kept.
  static Future<List<FileSystemEntity>> _entries(Directory dir) async {
    try {
      return await dir.list().toList();
    } on IOException {
      return const [];
    }
  }
}
