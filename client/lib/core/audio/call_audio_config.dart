import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';

/// Change only Opus payloads in audio sections, including dynamic PTs.
/// Keep ICE, codec order and unrelated parameters intact.
String tuneOpusSdp(String sdp) {
  final lines = sdp.split(RegExp(r'\r?\n'));
  final opus = RegExp(
    r'^a=rtpmap:(\d+) opus/48000(?:/2)?\s*$',
    caseSensitive: false,
  );
  final settings = {
    'useinbandfec': '1',
    'usedtx': '1',
    'maxaveragebitrate': '24000',
  };
  for (int i = 0; i < lines.length; i++) {
    if (!lines[i].startsWith('m=audio ')) continue;
    int end = i + 1;
    while (end < lines.length && !lines[end].startsWith('m=')) {
      end++;
    }
    for (int j = i + 1; j < end; j++) {
      final pt = opus.firstMatch(lines[j])?.group(1);
      if (pt == null) continue;
      final prefix = 'a=fmtp:$pt ';
      int k = i + 1;
      while (k < end && !lines[k].startsWith(prefix)) {
        k++;
      }
      final params = <String>[
        if (k < end)
          for (final param in lines[k].substring(prefix.length).split(';'))
            if (param.trim().isNotEmpty &&
                !settings.containsKey(
                  param.split('=').first.trim().toLowerCase(),
                ))
              param.trim(),
        for (final entry in settings.entries) '${entry.key}=${entry.value}',
      ];
      final line = '$prefix${params.join(';')}';
      if (k == end) {
        lines.insert(j + 1, line);
        end++;
      } else {
        lines[k] = line;
      }
    }
    i = end - 1;
  }
  return lines.join('\r\n');
}

class CallAudioConfig {
  static const constraints = {
    'echoCancellation': true,
    'noiseSuppression': true,
    'autoGainControl': true,
    'channelCount': 1,
  };
  static bool get _android =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
  static bool get _ios =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;
  static Future<void> start() async {
    if (_android) {
      await const MethodChannel('noct/audio').invokeMethod<void>('bluetooth');
      await Helper.setAndroidAudioConfiguration(
        AndroidAudioConfiguration.communication,
      );
    } else if (_ios) {
      await Helper.setAppleAudioIOMode(AppleAudioIOMode.localAndRemote);
      await Helper.ensureAudioSession();
    }
  }

  static Future<void> close() async {
    if (_android) {
      await Helper.clearAndroidCommunicationDevice();
      await Helper.setAndroidAudioConfiguration(
        AndroidAudioConfiguration.media,
      );
    } else if (_ios) {
      await Helper.setAppleAudioIOMode(AppleAudioIOMode.none);
    }
  }

  int bitrate = 24000, _good = 0;
  bool _updating = false;
  int? _applied;

  // Fast decrease, slow recovery. Use RTCP from the receiving endpoint,
  // never interpret the cumulative inbound packetsLost as a loss ratio.
  int observe(double loss) {
    if (!loss.isFinite || loss < 0 || loss > 1) return bitrate;
    if (loss >= .05) {
      _good = 0;
      bitrate = loss >= .12 || bitrate == 12000 ? 12000 : 16000;
    } else if (loss < .02 && ++_good >= 3) {
      bitrate = bitrate == 12000 ? 16000 : 24000;
      _good = 0;
    } else if (loss >= .02) {
      _good = 0;
    }
    return bitrate;
  }

  Future<void> adapt(RTCPeerConnection pc, List<StatsReport> stats) async {
    if (_updating) return;
    _updating = true;
    try {
      for (final r in stats) {
        if (r.type != 'remote-inbound-rtp' || r.values['kind'] == 'video')
          continue;
        final loss = r.values['fractionLost'];
        if (loss is num) {
          observe(loss.toDouble());
          break;
        }
      }
      if (_applied == bitrate) return;
      for (final sender in await pc.getSenders()) {
        if (sender.track?.kind != 'audio') continue;
        final parameters = sender.parameters;
        final encodings = parameters.encodings;
        if (encodings == null || encodings.isEmpty) continue;
        for (final e in encodings) {
          e.maxBitrate = bitrate;
        }
        if (await sender.setParameters(parameters)) _applied = bitrate;
      }
    } catch (_) {
      // Some WebRTC backends expose read-only encodings. Retain SDP limits.
    } finally {
      _updating = false;
    }
  }
}
