/// Stored as one record in platform secure storage. Time is always Unix UTC.
/// Large jumps require a second observation or independent time confirmation.
class PanicController {
  final int? attempts, days;
  int failures, lastReal, observed;
  int? suspect;
  PanicController({
    this.attempts,
    this.days,
    required this.lastReal,
    required this.observed,
    this.failures = 0,
    this.suspect,
  }) {
    if ((attempts != null && (attempts! < 5 || attempts! > 10)) ||
        (days != null && days! < 1) ||
        failures < 0)
      throw ArgumentError('Invalid policy');
  }
  factory PanicController.fromMap(Map m) => PanicController(
    attempts: m['attempts'],
    days: m['days'],
    lastReal: m['real'],
    observed: m['seen'],
    failures: m['failures'],
    suspect: m['suspect'],
  );
  Map<String, int?> toJson() => {
    'attempts': attempts,
    'days': days,
    'real': lastReal,
    'seen': observed,
    'failures': failures,
    'suspect': suspect,
  };
  void unlocked(int now) {
    lastReal = observed = now;
    failures = 0;
    suspect = null;
  }

  bool failed() {
    failures++;
    return attempts != null && failures >= attempts!;
  }

  bool expired(int now, {int? trustedUtc}) {
    if (days == null || now < observed || (suspect != null && now < suspect!)) {
      suspect = null;
      return false;
    }
    const hour = 3600000;
    if (trustedUtc != null && (trustedUtc - now).abs() > 300000) {
      suspect = null;
      return false;
    }
    if (now - observed > 12 * hour &&
        trustedUtc == null &&
        now - lastReal >= days! * 24 * hour) {
      if (suspect == null || now < suspect!) {
        suspect = now;
        return false;
      }
      if (now - suspect! < 6 * hour) return false;
    }
    suspect = null;
    observed = now;
    return now - lastReal >= days! * 24 * hour;
  }
}
