import 'dart:convert';
import 'dart:js_interop';
import 'dart:typed_data';

@JS('noctRequest')
external JSPromise<JSString?> _invoke(JSString data);

int _epoch = 0, _mount = 0;
int get currentMount => _mount;
void secureZero(Uint8List bytes) => bytes.fillRange(0, bytes.length, 0);

Future<Object?> native(
  String op, [
  Map<String, Object?> fields = const {},
]) async {
  if (op == 'lock') {
    _mount = 0;
    await _invoke('lock'.toJS).toDart;
    return true;
  }
  if (op == 'startSession') {
    _mount = ++_epoch;
    return true;
  }
  final generation = _mount;
  if (generation == 0) throw StateError('Session ended');
  final request = jsonEncode({'op': op, ...fields});
  final value = await _invoke(request.toJS).toDart;
  if (value == null || generation != _mount)
    throw StateError('Browser session unavailable');
  return jsonDecode(value.toDart);
}

Future<Uint8List> nativeBytes(
  String op, [
  Map<String, Object?> fields = const {},
]) async => base64Decode(await native(op, fields) as String);
