import 'dart:math';

import '../../../core/storage/secure_db.dart';
import '../../../generated/envelope.pb.dart';

class JitteredOutbox {
  final SecureDb db;
  final _random = Random.secure();
  JitteredOutbox(this.db);
  int _previous = 650;
  Future<void> _tail = Future.value();
  int nextDelay() {
    final target = 150 + _random.nextInt(1051);
    return _previous = (_previous + 3 * target) ~/ 4;
  }

  Future<void> drain(
    Future<void> Function(SealedEnvelope) store,
    bool Function() online,
  ) {
    final work = _tail.then((_) async {
      while (online()) {
        final pending = await db.pending();
        if (pending.isEmpty) return;
        final confirmed = <List<int>>[];
        Future<void> commit() async {
          if (confirmed.isEmpty || !online()) return;
          final batch = List<List<int>>.of(confirmed);
          confirmed.clear();
          await db.acknowledgeMany(batch);
        }

        try {
          for (final item in pending) {
            await Future<void>.delayed(Duration(milliseconds: nextDelay()));
            if (!online()) return;
            if (item.expiresUnixMs.toInt() >
                DateTime.now().millisecondsSinceEpoch) {
              await store(item);
            }
            if (!online()) return;
            confirmed.add(item.deliveryId);
            if (confirmed.length >= 4) await commit();
          }
        } finally {
          // A profile change leaves any uncommitted IDs for idempotent replay.
          await commit();
        }
      }
    });
    _tail = work.then<void>((_) {}, onError: (Object _) {});
    return work;
  }
}
