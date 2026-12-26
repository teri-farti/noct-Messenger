import 'dart:async';

import '../crypto/mlkem_ffi.dart';

class DecoyActivityScheduler {
  Timer? _timer;
  int _run = 0;
  Future<void> start({required void Function(Object) onError}) async {
    stop();
    final run = _run;
    final mount = currentMount;
    Future<void> tick() async {
      if (run != _run || mount != currentMount) return;
      try {
        final seconds = await native('tick') as int;
        if (seconds > 0 && run == _run && mount == currentMount) {
          _timer = Timer(Duration(seconds: seconds), tick);
        }
      } catch (e) {
        if (run != _run || mount != currentMount) return;
        stop();
        onError(e);
      }
    }

    await tick();
  }

  void stop() {
    _run++;
    _timer?.cancel();
    _timer = null;
  }
}
