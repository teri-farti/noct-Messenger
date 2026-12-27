import 'dart:typed_data';

import 'package:opus_dart/opus_dart.dart';
import 'package:opus_flutter/opus_flutter.dart' as plugin;

Future<void>? _ready;
Future<void> initCodec() =>
    _ready ??= plugin.load().then((lib) => initOpus(lib));
Future<void> loadCodec() => initCodec();

// The WASM wrapper doesn't export variadic CTLs. Bound each 20 ms packet
// to the same 20 kb/s ceiling.
class VoiceEncoder {
  final _encoder = BufferedOpusEncoder(
    sampleRate: 16000,
    channels: 1,
    application: Application.voip,
    maxInputBufferSizeBytes: 640,
    maxOutputBufferSizeBytes: 50,
  )..inputBufferIndex = 640;
  Int16List get input => Int16List.sublistView(_encoder.inputBuffer);
  Uint8List encode() => _encoder.encode();
  void destroy() {
    input.fillRange(0, 320, 0);
    _encoder.destroy();
  }
}
