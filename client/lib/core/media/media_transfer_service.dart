import '../worker.dart';

import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart' show listEquals;

import '../../generated/media_call.pb.dart';
import '../network/relay_client.dart';
import 'media_sanitizer.dart';

const _size = 3884;
List<int> _nonce(MediaKeyDescriptor d, int index) => [
  ...d.noncePrefix,
  ...(ByteData(8)..setUint32(4, index)).buffer.asUint8List(),
];
List<int> _ad(MediaKeyDescriptor d, int index, int total) => [
  ...d.mediaId,
  ...(ByteData(8)
        ..setUint32(0, index)
        ..setUint32(4, total))
      .buffer
      .asUint8List(),
];

class Upload {
  final MediaKeyDescriptor descriptor;
  final List<MediaChunkUpload> _chunks;
  int offset = 0;
  Upload._(this.descriptor, this._chunks);
  int get total => _chunks.length;
  Future<void> resume(RelayClient client, {bool Function()? paused}) async {
    while (offset < total && !(paused?.call() ?? false)) {
      final next = await client.upload(_chunks[offset]);
      if (next <= offset || next > total)
        throw const FormatException('Invalid upload offset');
      offset = next;
    }
  }
}

class Download {
  final MediaKeyDescriptor _descriptor;
  final _bytes = BytesBuilder(copy: false);
  int offset = 0;
  int? _total;
  Uint8List? _assembled;
  bool _completed = false;
  Download(MediaKeyDescriptor d)
    : _descriptor = MediaKeyDescriptor.fromBuffer(d.writeToBuffer()) {
    if (d.key.length != 32 ||
        d.noncePrefix.length != 16 ||
        d.mediaId.length != 16)
      throw const FormatException('Media descriptor');
  }
  Future<Uint8List> resume(RelayClient client) async {
    if (_completed) throw StateError('Download already completed');
    while (_total == null || offset < _total!) {
      final chunk = await client.download(_descriptor.mediaId, offset);
      if (chunk.index != offset ||
          chunk.total == 0 ||
          chunk.total > 65536 ||
          chunk.total <= offset ||
          (_total != null && chunk.total != _total) ||
          (_descriptor.hasVoice() && chunk.total > (8 << 20) ~/ _size + 1) ||
          _bytes.length + chunk.ciphertext.length - 16 >
              (_descriptor.hasVoice() ? 8 << 20 : 128 << 20))
        throw const FormatException('Invalid media size');
      _total = chunk.total;
      _bytes.add(await MediaTransferService.openChunk(_descriptor, chunk));
      offset++;
    }
    // A disconnect while sending COMPLETE must not discard the only copy.
    final result = _assembled ??= _bytes.takeBytes();
    if (_descriptor.metadataStripped) MediaSanitizer.validate(result);
    await client.complete(_descriptor.mediaId);
    _completed = true;
    _assembled = null;
    return result;
  }
}

class MediaTransferService {
  const MediaTransferService();
  Future<Upload> preparePhoto(Uint8List input) async {
    final clean = await const MediaSanitizer().sanitize(input);
    return prepareClean(clean);
  }

  Future<Upload> prepareClean(SanitizedImage clean) =>
      _encrypt(clean.id, clean.bytes, null, sanitized: true);

  /// Binary data only. Photo callers must use preparePhoto to remove metadata.
  Future<Upload> prepareFile(Uint8List id, Uint8List data) =>
      _encrypt(id, data, null);
  Future<Upload> prepareVoice(Uint8List id, Uint8List data, VoiceMeta meta) =>
      _encrypt(id, data, meta);
  Future<Upload> _encrypt(
    Uint8List id,
    Uint8List data,
    VoiceMeta? voice, {
    bool sanitized = false,
  }) {
    if (id.length != 16 || data.isEmpty)
      throw ArgumentError('Empty attachment');
    if (data.length > (voice == null ? 128 << 20 : 8 << 20)) {
      throw const FormatException('Attachment too large');
    }
    return runWorker(() async {
      final cipher = Xchacha20.poly1305Aead();
      final random = Random.secure();
      Uint8List randomBytes(int n) =>
          Uint8List.fromList(List.generate(n, (_) => random.nextInt(256)));
      final d = MediaKeyDescriptor(
        mediaId: id,
        voice: voice,
        key: randomBytes(32),
        noncePrefix: randomBytes(16),
        metadataStripped: sanitized,
      );
      final total = (data.length + _size - 1) ~/ _size;
      if (total > 65536) throw const FormatException('Image too large');
      final key = SecretKey(d.key);
      final chunks = <MediaChunkUpload>[];
      for (int j = 0; j < total; j++) {
        final box = await cipher.encrypt(
          Uint8List.sublistView(
            data,
            j * _size,
            min((j + 1) * _size, data.length),
          ),
          secretKey: key,
          nonce: _nonce(d, j),
          aad: _ad(d, j, total),
        );
        chunks.add(
          MediaChunkUpload(
            mediaId: d.mediaId,
            index: j,
            total: total,
            ciphertext: Uint8List(box.cipherText.length + box.mac.bytes.length)
              ..setAll(0, box.cipherText)
              ..setAll(box.cipherText.length, box.mac.bytes),
          ),
        );
      }
      return Upload._(d, chunks);
    });
  }

  static Future<Uint8List> openChunk(
    MediaKeyDescriptor d,
    MediaChunkUpload c,
  ) => runWorker(() async {
    if (!listEquals(c.mediaId, d.mediaId) ||
        c.ciphertext.length < 16 ||
        c.ciphertext.length > 3900 ||
        c.index >= c.total ||
        c.total > 65536 ||
        d.noncePrefix.length != 16 ||
        d.key.length != 32)
      throw const FormatException('Malformed chunk');
    final raw = c.ciphertext;
    final box = SecretBox(
      raw.sublist(0, raw.length - 16),
      nonce: _nonce(d, c.index),
      mac: Mac(raw.sublist(raw.length - 16)),
    );
    return Uint8List.fromList(
      await Xchacha20.poly1305Aead().decrypt(
        box,
        secretKey: SecretKey(d.key),
        aad: _ad(d, c.index, c.total),
      ),
    );
  });
}
