import 'package:flutter_test/flutter_test.dart';
import 'package:noct/core/audio/call_audio_config.dart';
import 'package:noct/features/calls/data/call_engine.dart';

void main() {
  test('Opus negotiation is idempotent and keeps unrelated payloads', () {
    const raw =
        'v=0\r\nm=audio 9 UDP/TLS/RTP/SAVPF 112 9\r\n'
        'a=rtpmap:112 opus/48000/2\r\na=fmtp:112 minptime=10;useinbandfec=0\r\n'
        'a=fmtp:9 mode=20\r\na=candidate:1 1 UDP 42 10.1.1.1 90 typ host\r\n'
        'm=video 9 RTP/AVP 112\r\na=fmtp:112 mode=1\r\n';
    final tuned = tuneOpusSdp(raw);
    expect(tuneOpusSdp(tuned), tuned);
    expect(
      tuned,
      contains('minptime=10;useinbandfec=1;usedtx=1;maxaveragebitrate=24000'),
    );
    expect(tuned, contains('a=fmtp:9 mode=20'));
    expect(tuned, endsWith('a=fmtp:112 mode=1\r\n'));
    expect(relaySdp(tuned), isNot(contains('10.1.1.1')));
    expect(
      tuneOpusSdp('m=audio 9 RTP/AVP 101\na=rtpmap:101 opus/48000/2\n'),
      contains('a=fmtp:101 useinbandfec=1;usedtx=1'),
    );
  });
  test('RTCP loss backs off quickly and recovers gradually', () {
    final cfg = CallAudioConfig();
    expect(cfg.observe(.06), 16000);
    expect(cfg.observe(.15), 12000);
    expect(cfg.observe(double.nan), 12000);
    expect(cfg.observe(0), 12000);
    expect(cfg.observe(0), 12000);
    expect(cfg.observe(.01), 16000);
    cfg.observe(0);
    cfg.observe(0);
    expect(cfg.observe(0), 24000);
  });
}
