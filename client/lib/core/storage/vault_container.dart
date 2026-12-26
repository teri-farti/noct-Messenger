import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../crypto/mlkem_ffi.dart';
import 'panic_controller.dart';

class VaultContainer {
  final String directory;
  final FlutterSecureStorage storage;
  final DateTime Function() clock;
  VaultContainer(
    this.directory, {
    this.storage = const FlutterSecureStorage(),
    this.clock = DateTime.now,
  });
  String get _name => 'noct.v1.${base64Url.encode(utf8.encode(directory))}';
  static bool _busy = false;
  Future<T> _exclusive<T>(Future<T> Function() fn) async {
    if (_busy) throw StateError('Vault operation in progress');
    _busy = true;
    try {
      return await fn();
    } finally {
      _busy = false;
    }
  }

  Future<void> _save(String id, PanicController p) => storage.write(
    key: _name,
    value: jsonEncode({'id': id, 'policy': p.toJson()}),
  );
  Future<void> create(
    List<Uint8List> pins, {
    int mib = 64,
    int? attempts,
    int? days,
    bool activity = false,
    Map<String, dynamic>? profile,
  }) async {
    try {
      await _exclusive(() async {
        final now = clock().millisecondsSinceEpoch;
        final p = PanicController(
          attempts: attempts,
          days: days,
          lastReal: now,
          observed: now,
        );
        final id = await native('create', {
          'dir': directory,
          'pins': pins.map(base64Encode).toList(),
          'size': mib,
          'activity': activity,
          if (profile != null)
            'data': base64Encode(utf8.encode(jsonEncode(profile))),
        }) as String;
        await _save(id, p);
      });
    } finally {
      for (final pin in pins) {
        secureZero(pin);
      }
    }
  }

  Future<void> startup({DateTime? trustedUtc}) =>
      _exclusive(() => _check(null, trustedUtc));
  Future<bool> unlock(Uint8List pin) async {
    try {
      return await _exclusive(() => _check(pin, null));
    } finally {
      secureZero(pin);
    }
  }

  Future<bool> _check(Uint8List? pin, DateTime? trusted) async {
    final raw = await storage.read(key: _name);
    if (raw == null) throw StateError('Missing vault enrollment');
    final state = jsonDecode(raw) as Map;
    final id = await _recover(state);
    var p = PanicController.fromMap(state['policy']);
    final fields = {'dir': directory, 'id': id};
    final now = clock().millisecondsSinceEpoch;
    Future<void> erase() async {
      await native('erase', fields);
      p = PanicController(lastReal: now, observed: now);
      await _save(id, p);
    }

    if (p.expired(now, trustedUtc: trusted?.millisecondsSinceEpoch)) {
      await erase();
    }
    await _save(id, p);
    if (pin == null) return false;
    try {
      final decoy =
          await native('unlock', {...fields, 'pin': base64Encode(pin)}) as bool;
      if (!decoy) {
        p.unlocked(now);
      } else {
        p.failures = 0;
      }
      try {
        await _save(id, p);
      } catch (_) {
        await lock();
        rethrow;
      }
      return decoy;
    } on NativeFailure catch (e) {
      if (e.code == 'pin') {
        if (p.failed()) {
          await erase();
        } else {
          await _save(id, p);
        }
      }
      rethrow;
    }
  }

  Future<String> _recover(Map state) async {
    final candidate = state['next'];
    if (candidate != null &&
        await native('matches', {'dir': directory, 'id': candidate}) == true)
      return candidate;
    return state['id'] as String;
  }

  Future<Map> _state() async =>
      jsonDecode((await storage.read(key: _name))!) as Map;
  Future<PanicController> policy() async =>
      PanicController.fromMap((await _state())['policy']);
  Future<void> setPolicy(int? attempts, int? days) => _exclusive(() async {
    final state = await _state();
    if (await native('primary') != true) throw StateError('Primary required');
    final p = PanicController.fromMap(state['policy']);
    await _save(
      await _recover(state),
      PanicController(
        attempts: attempts,
        days: days,
        lastReal: p.lastReal,
        observed: p.observed,
        failures: p.failures,
        suspect: p.suspect,
      ),
    );
  });
  Future<void> replacePin(int index, Uint8List old, Uint8List next) async {
    try {
      await _exclusive(() async {
        final state = await _state();
        final id = await _recover(state);
        final candidate = await native('stagePin', {
          'size': index,
          'pins': [base64Encode(old), base64Encode(next)],
        });
        // Either binding remains recoverable if the app stops across the file write.
        await storage.write(
          key: _name,
          value: jsonEncode({...state, 'id': id, 'next': candidate}),
        );
        await native('commitPin', {'id': candidate});
        await _save(
          candidate as String,
          PanicController.fromMap(state['policy']),
        );
      });
    } finally {
      secureZero(old);
      secureZero(next);
    }
  }

  Future<Map<String, dynamic>> shell() async =>
      jsonDecode(await storage.read(key: '$_name.shell') ?? '{}')
          as Map<String, dynamic>;
  Future<void> saveShell(Map<String, dynamic> value) =>
      storage.write(key: '$_name.shell', value: jsonEncode(value));

  Future<void> lock() async {
    await native('lock');
  }
}
