import 'native_failure.dart';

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
  if (path != null && path.isNotEmpty) return DynamicLibrary.open(path);
  final bin = File(Platform.resolvedExecutable).parent.path;
  if (Platform.isWindows) return DynamicLibrary.open('$bin/noct_utls.dll');
  if (Platform.isLinux) return DynamicLibrary.open('$bin/lib/libnoct_utls.so');
  if (Platform.isMacOS)
    return DynamicLibrary.open('$bin/../Frameworks/libnoct_utls.dylib');
  return DynamicLibrary.open('libnoct_utls.so');
}

typedef _InvokeNative = Pointer<Utf8> Function(Pointer<Uint8>, Int32);
typedef _ReleaseNative = Void Function(Pointer<Utf8>);

// Keep the library loaded in the owning isolate. Only the two process-local
// symbol addresses cross into short-lived workers, never a library handle.
final _library = noctLibrary();
final _symbols = (
  _library.lookup<NativeFunction<_InvokeNative>>('NoctInvoke').address,
  _library.lookup<NativeFunction<_ReleaseNative>>('NoctFree').address,
);

Object? _invoke(Map<String, Object?> request, (int, int) symbols) {
  final call = Pointer<NativeFunction<_InvokeNative>>.fromAddress(symbols.$1)
      .asFunction<Pointer<Utf8> Function(Pointer<Uint8>, int)>();
  final release = Pointer<NativeFunction<_ReleaseNative>>.fromAddress(
    symbols.$2,
  ).asFunction<void Function(Pointer<Utf8>)>();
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
Future<Object?> _run(Map<String, Object?> request) {
  final symbols = _symbols;
  return Isolate.run(() => _invoke(request, symbols));
}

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
