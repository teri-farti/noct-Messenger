import 'package:opus_dart/opus_dart.dart';
import 'package:opus_flutter/opus_flutter.dart' as plugin;

Future<void>? _ready;
Future<void> initCodec() =>
    _ready ??= plugin.load().then((lib) => initOpus(lib));
Future<void> loadCodec() => initCodec();
