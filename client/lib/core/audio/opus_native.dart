import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import 'package:opus_dart/opus_dart.dart';
import 'package:opus_flutter/opus_flutter.dart' as plugin;

// opus_dart conditionally exports the browser type in the analyzer.
late DynamicLibrary _library;
void _loadLibrary(dynamic library) {
  _library = library;
  initOpus(library);
}

String get _windowsOpus =>
    '${File(Platform.resolvedExecutable).parent.path}/libopus_x64.dll';

Future<void> initCodec() async {
  if (Platform.isLinux || Platform.isMacOS) {
    _loadLibrary(
      DynamicLibrary.open(
        Platform.isMacOS
            ? '@executable_path/../Frameworks/libopus.dylib'
            : 'libopus.so.0',
      ),
    );
  } else if (Platform.isWindows) {
    _loadLibrary(
      DynamicLibrary.open(
        File(_windowsOpus).existsSync() ? _windowsOpus : 'libopus_x64.dll',
      ),
    );
  } else {
    _loadLibrary(await plugin.load());
  }
}

Future<void> loadCodec() async {
  if (Platform.isWindows && !File(_windowsOpus).existsSync())
    await plugin.load();
}

// opus_dart doesn't expose opus_encoder_ctl. Use caller-owned storage so
// codec state and scratch buffers can also be wiped before freeing.
class VoiceEncoder {
  final _size = _library
      .lookupFunction<Int32 Function(Int32), int Function(int)>(
        'opus_encoder_get_size',
      )(1);
  late final _state = calloc<Uint8>(_size);
  final _input = calloc<Int16>(320);
  final _output = calloc<Uint8>(50);
  final _encode = _library
      .lookupFunction<
        Int32 Function(
          Pointer<Uint8>,
          Pointer<Int16>,
          Int32,
          Pointer<Uint8>,
          Int32,
        ),
        int Function(Pointer<Uint8>, Pointer<Int16>, int, Pointer<Uint8>, int)
      >('opus_encode');

  VoiceEncoder() {
    try {
      final init = _library
          .lookupFunction<
            Int32 Function(Pointer<Uint8>, Int32, Int32, Int32),
            int Function(Pointer<Uint8>, int, int, int)
          >('opus_encoder_init');
      final ctl = _library
          .lookupFunction<
            Int32 Function(Pointer<Uint8>, Int32, VarArgs<(Int32,)>),
            int Function(Pointer<Uint8>, int, int)
          >('opus_encoder_ctl');
      const voip = 2048, setBitrate = 4002, setVbr = 4006;
      if (init(_state, 16000, 1, voip) != 0 ||
          ctl(_state, setBitrate, 20000) != 0 ||
          ctl(_state, setVbr, 0) != 0) {
        throw StateError('Opus configuration');
      }
    } catch (_) {
      destroy();
      rethrow;
    }
  }

  Int16List get input => _input.asTypedList(320);
  Uint8List encode() {
    final n = _encode(_state, _input, 320, _output, 50);
    if (n <= 0) throw StateError('Opus encode');
    return _output.asTypedList(n);
  }

  void destroy() {
    _state.asTypedList(_size).fillRange(0, _size, 0);
    input.fillRange(0, 320, 0);
    _output.asTypedList(50).fillRange(0, 50, 0);
    calloc.free(_input);
    calloc.free(_output);
    calloc.free(_state);
  }
}
