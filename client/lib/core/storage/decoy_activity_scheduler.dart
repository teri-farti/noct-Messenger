import 'dart:async';

import '../crypto/mlkem_ffi.dart';

class DecoyActivityScheduler {
  Timer? _timer;
  void start({
    Duration interval = const Duration(days: 7),
    required void Function(Object) onError,
  }) {
    stop();
    _timer = Timer.periodic(interval, (_) async {
      try {
        await native('note');
      } catch (e) {
        stop();
        onError(e);
      }
    });
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
  }
}
