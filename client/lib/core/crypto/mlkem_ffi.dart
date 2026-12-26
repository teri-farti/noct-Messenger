import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

void secureZero(Uint8List bytes) => bytes.fillRange(0, bytes.length, 0);

DynamicLibrary noctLibrary() {
  if (Platform.isIOS) return DynamicLibrary.process();
  final path = Platform.environment['NOCT_LIBRARY'];
  return DynamicLibrary.open(
    path ??
        (Platform.isWindows
            ? 'libnoct.dll'
            : Platform.isMacOS
            ? 'libnoct.dylib'
            : 'libnoct.so'),
  );
}

class NativeFailure implements Exception {
  final String code;
  const NativeFailure(this.code);
}

Object? _invoke(Map<String, Object?> request) {
  final lib = noctLibrary();
  final call = lib
      .lookupFunction<
        Pointer<Utf8> Function(Pointer<Uint8>, Int32),
        Pointer<Utf8> Function(Pointer<Uint8>, int)
      >('NoctInvoke');
  final release = lib
      .lookupFunction<
        Void Function(Pointer<Utf8>),
        void Function(Pointer<Utf8>)
      >('NoctFree');
  final raw = utf8.encode(jsonEncode(request));
  final ptr = calloc<Uint8>(raw.length);
  final memory = ptr.asTypedList(raw.length)..setAll(0, raw);
  try {
    final out = call(ptr, raw.length);
    if (out == nullptr) throw const NativeFailure('abi');
    try {
      final result = jsonDecode(out.toDartString()) as Map;
      if (result['error'] != null) throw NativeFailure(result['error']);
      return result['value'];
    } finally {
      release(out);
    }
  } finally {
    secureZero(memory);
    secureZero(raw);
    calloc.free(ptr);
  }
}

int _mount = 0;
int get currentMount => _mount;
Future<Object?> _run(Map<String, Object?> request) =>
    Isolate.run(() => _invoke(request));

/// Bind queued work to the profile that requested it, even if a different
/// isolate reaches Go after a lock or profile change.
Future<Object?> native(
  String op, [
  Map<String, Object?> fields = const {},
]) async {
  if (op == 'lock' || op == 'unlock' || op == 'erase') _mount = 0;
  final request = {'op': op, ...fields, 'mount': _mount};
  final result = await _run(request);
  if (op == 'unlock') {
    final opened = result as Map;
    _mount = opened['mount'] as int;
    return opened['decoy'];
  }
  return result;
}

Future<Uint8List> nativeBytes(
  String op, [
  Map<String, Object?> fields = const {},
]) async => base64Decode(await native(op, fields) as String);
