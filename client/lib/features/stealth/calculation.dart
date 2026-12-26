/// Recursive descent keeps parentheses, unary signs and postfix percentages
/// distinct. In an addition or subtraction a percentage is relative to the LHS.
class Calculation {
  final String source;
  int at = 0;
  Calculation(this.source);
  static String evaluate(String value) {
    final c = Calculation(
      value
          .replaceAll(',', '.')
          .replaceAll('×', '*')
          .replaceAll('÷', '/')
          .replaceAll('−', '-')
          .replaceAll(' ', ''),
    );
    if (c.source.length > 192) throw const FormatException();
    final number = c._sum();
    if (c.at != c.source.length || !number.isFinite)
      throw const FormatException();
    if (number == 0) return '0';
    return double.parse(number.toStringAsPrecision(14))
        .toString()
        .replaceFirst(RegExp(r'\.0$'), '')
        .replaceAll('.', ',');
  }

  bool _eat(String s) {
    if (source.startsWith(s, at)) {
      at++;
      return true;
    }
    return false;
  }

  double _sum() {
    var x = _term().$1;
    while (at < source.length) {
      final plus = _eat('+');
      if (!plus && !_eat('-')) break;
      final (value, relative) = _term();
      final delta = relative ? value * x : value;
      x += plus ? delta : -delta;
    }
    return x;
  }

  (double, bool) _term() {
    var (x, relative) = _factor();
    while (at < source.length) {
      if (_eat('*') || source.startsWith('(', at)) {
        x *= _factor().$1;
      } else if (_eat('/')) {
        x /= _factor().$1;
      } else {
        break;
      }
      relative = false;
    }
    return (x, relative);
  }

  static final number = RegExp(r'(?:\d+(?:\.\d*)?|\.\d+)(?:e[+-]?\d+)?');
  (double, bool) _factor() {
    if (_eat('-')) {
      final (x, p) = _factor();
      return (-x, p);
    }
    if (_eat('+')) return _factor();
    double value;
    if (_eat('(')) {
      value = _sum();
      if (!_eat(')')) throw const FormatException();
    } else {
      final match = number.matchAsPrefix(source, at);
      if (match == null) throw const FormatException();
      at = match.end;
      value = double.parse(match[0]!);
    }
    final percent = _eat('%');
    return (percent ? value / 100 : value, percent);
  }
}
