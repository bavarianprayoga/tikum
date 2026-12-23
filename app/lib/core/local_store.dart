import 'dart:async' show unawaited;
import 'dart:convert' show jsonDecode, jsonEncode;
import 'dart:io';
import 'dart:isolate' show Isolate;
import 'dart:typed_data' show Uint8List;

/// The signed-in user's last API answers, kept on the device so the app
/// opens on them while it loads the current ones (architecture.md § Data
/// freshness). One JSON file per key in `<root>/<userId>/`. What the user
/// wrote and hasn't sent is kept the same way in a store of its own, with
/// its photos and videos as files beside it ([keepFile]).
///
/// Opening a user's store deletes any other user's folder (a sign-out cut
/// short), what a write cut short left and, unless it [keeps], the copies not
/// written for [maxAge].
/// Signing out deletes every copy ([clear]).
class LocalStore {
  LocalStore(this._root, this.userId, {this.keeps = false})
    : _dir = Directory('${_root.path}/$userId') {
    _tidied = _tidy();
  }

  final Directory _root;
  final Directory _dir;
  late final Future<void> _tidied;

  /// The signed-in user: `auth.users.id`, which is also their `profiles.id`
  /// (Me's id).
  final String userId;

  /// It holds what only this phone has, so nothing in it gets too old.
  final bool keeps;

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
    return _inTurn(
      key,
      () => _replace(_file(key), (temp) async {
        await temp.writeAsString(text, flush: true);
      }),
    );
  }

  /// Deletes the copy of [key].
  Future<void> delete(String key) => _inTurn(key, () => _delete(_file(key)));

  /// The file kept as [key], whether or not it's there.
  File file(String key) => File('${_dir.path}/${Uri.encodeComponent(key)}');

  /// Keeps a file as [key]: [bytes], or a copy of the file at [path].
  Future<void> keepFile(String key, {Uint8List? bytes, String? path}) =>
      _inTurn(
        key,
        () => _replace(file(key), (temp) async {
          if (bytes != null) await temp.writeAsBytes(bytes, flush: true);
          if (path != null) await File(path).copy(temp.path);
        }),
      );

  /// The file kept as [key], or null when it's gone.
  Future<Uint8List?> readFile(String key) async {
    await _tidied;
    await _writes[key];
    try {
      return await file(key).readAsBytes();
    } on IOException {
      return null;
    }
  }

  /// Whether the file kept as [key] is still there.
  Future<bool> hasFile(String key) async {
    await _writes[key];
    return file(key).exists();
  }

  /// Deletes the file kept as [key].
  Future<void> deleteFile(String key) => _inTurn(key, () => _delete(file(key)));

  /// Runs [work] on [key] after what is already under way for it.
  Future<void> _inTurn(String key, Future<void> Function() work) {
    if (_closed) return Future.value();
    final previous = _writes[key] ?? Future<void>.value();
    final next = _writes[key] = previous.then((_) => work());
    unawaited(
      next.whenComplete(() {
        if (identical(_writes[key], next)) _writes.remove(key);
      }),
    );
    return next;
  }

  Future<void> _delete(File file) async {
    try {
      await file.delete();
    } on IOException {
      // Not there.
    }
  }

  /// [write]s a new file that then takes the place of [file].
  Future<void> _replace(
    File file,
    Future<void> Function(File temp) write,
  ) async {
    await _tidied; // it deletes the temporary files it finds
    if (_closed) return;
    final temp = File('${file.path}.tmp');
    try {
      await _dir.create(recursive: true);
      await write(temp);
      if (_closed) {
        await temp.delete();
      } else {
        await temp.rename(file.path);
      }
    } on IOException {
      // Not kept this time: the next answer is. What was written of it only
      // takes up storage, which may just have run out.
      await _delete(temp);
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
      if (entry is! Directory || entry.uri == _dir.uri) continue;
      try {
        await entry.delete(recursive: true);
      } on IOException {
        // Tried again when a store next opens.
      }
    }
    for (final entry in await _entries(_dir)) {
      if (entry is! File) continue;
      try {
        if (entry.path.endsWith('.tmp') ||
            !keeps && (await entry.lastModified()).isBefore(cutoff)) {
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
