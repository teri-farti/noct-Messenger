import 'dart:typed_data';

abstract interface class RecordChannel {
  Stream<Uint8List> get incoming;
  Future<void> write(Uint8List frame);
  Future<void> close();
}

class NetworkUnavailable implements Exception {
  const NetworkUnavailable();
}
