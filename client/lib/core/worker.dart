import 'dart:async';
import 'dart:isolate';

import 'package:flutter/foundation.dart';

Future<T> runWorker<T>(FutureOr<T> Function() task) =>
    kIsWeb ? Future<T>(task) : Isolate.run(task);
