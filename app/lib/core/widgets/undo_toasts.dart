import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../api/tikum_api.dart' show TikumApiException;
import 'feedback.dart';

/// Own Undo at screen level. A disappearing list row must not commit its
/// own removal, and a toast can outlive the route on the app's messenger.
mixin UndoToasts<T extends StatefulWidget> on State<T> {
  final _pending = <VoidCallback>{};

  /// Android may close the app once it's hidden, so what still waits for
  /// Undo is sent then.
  AppLifecycleListener? _lifecycle;

  /// Returns false on Undo or failure so the caller can reveal the item.
  /// Capture actions and IDs before calling, as [send] can run in dispose.
  Future<bool> deferWithUndo(String message, Future<void> Function() send) {
    final result = Completer<bool>();
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    var visible = false;
    var closed = false;
    var flushed = false;
    _lifecycle ??= AppLifecycleListener(onHide: _flushAll);

    Future<bool> commit() async {
      try {
        await send();
        return true;
      } on TikumApiException catch (e) {
        if (mounted) {
          showTikumToast(context, e.message);
        } else if (navigator.mounted) {
          showTikumToast(navigator.context, e.message);
        }
        return false;
      }
    }

    // The messenger may still be building the previous route, or this
    // toast may be queued behind one that's animating out.
    void dismissIfFlushed() {
      if (!flushed || closed || !messenger.mounted) return;
      messenger.hideCurrentSnackBar();
    }

    void flush() {
      flushed = true;
      if (visible) scheduleMicrotask(dismissIfFlushed);
      result.complete(commit());
    }

    _pending.add(flush);
    showTikumToast(
      context,
      message,
      actionLabel: 'Undo',
      onVisible: () {
        visible = true;
        if (flushed) scheduleMicrotask(dismissIfFlushed);
      },
      // Claim Undo on tap, before the exit animation or a route pop.
      onAction: () {
        if (_pending.remove(flush)) result.complete(false);
      },
    ).then((reason) {
      closed = true;
      if (!_pending.remove(flush)) return;
      if (reason == SnackBarClosedReason.action) {
        result.complete(false);
      } else {
        result.complete(commit());
      }
    });
    return result.future;
  }

  void _flushAll() {
    for (final flush in _pending) {
      flush();
    }
    _pending.clear();
  }

  @override
  void dispose() {
    _lifecycle?.dispose();
    _flushAll();
    super.dispose();
  }
}
