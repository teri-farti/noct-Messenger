import 'dart:ffi';
import 'dart:io';

import 'package:opus_dart/opus_dart.dart';
import 'package:opus_flutter/opus_flutter.dart' as plugin;

// opus_dart conditionally exports the browser type in the analyzer.
void _loadLibrary(dynamic library) => initOpus(library);
Future<void> initCodec() async {
  if (Platform.isLinux || Platform.isMacOS) {
    _loadLibrary(
      DynamicLibrary.open(Platform.isMacOS ? 'libopus.dylib' : 'libopus.so.0'),
    );
  } else if (Platform.isWindows) {
    _loadLibrary(
      DynamicLibrary.open(
        Platform.version.contains('x64')
            ? 'libopus_x64.dll'
            : 'libopus_x86.dll',
      ),
    );
  } else {
    initOpus(await plugin.load());
  }
}

Future<void> loadCodec() async {
  if (Platform.isWindows) await plugin.load();
}
