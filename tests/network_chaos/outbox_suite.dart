import 'package:fixnum/fixnum.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:noct/core/storage/secure_db.dart';
import 'package:noct/features/chats/data/jittered_outbox.dart';
import 'package:noct/generated/envelope.pb.dart';

class _Queue extends SecureDb {
  final rows = List.generate(
    20,
    (i) => SealedEnvelope(
      deliveryId: List.filled(16, i),
      expiresUnixMs: Int64(
        DateTime.now().add(const Duration(minutes: 2)).millisecondsSinceEpoch,
      ),
    ),
  );
  @override
  Future<List<SealedEnvelope>> pending() async => [...rows];
  int commits = 0;
  @override
  Future<void> acknowledgeMany(List<List<int>> ids) async {
    commits++;
    for (final id in ids) {
      await acknowledge(id);
    }
  }

  @override
  Future<void> acknowledge(List<int> id) async {
    if (rows.first.deliveryId.first != id.first)
      throw StateError('Out of order');
    rows.removeAt(0);
  }
}

void main() {
  testWidgets('offline outbox drains 20 items in order with separate timers', (
    tester,
  ) async {
    final db = _Queue();
    final q = JitteredOutbox(db);
    var online = false;
    final times = <DateTime>[];
    final order = <int>[];
    Future<void> send(SealedEnvelope e) async {
      order.add(e.deliveryId.first);
      times.add(tester.binding.clock.now());
    }

    await q.drain(send, () => online);
    expect(times, isEmpty);
    online = true;
    final start = tester.binding.clock.now();
    final drains = Future.wait([
      q.drain(send, () => online),
      q.drain(send, () => online),
    ]);
    await tester.pump();
    await tester.pump(const Duration(seconds: 26));
    await drains;
    expect(times, hasLength(20));
    expect(order, List.generate(20, (i) => i));
    var previous = start;
    for (final stamp in times) {
      expect(
        stamp.difference(previous).inMilliseconds,
        inInclusiveRange(150, 1200),
      );
      previous = stamp;
    }
    expect(db.rows, isEmpty);
    expect(db.commits, 5);
  });
}
