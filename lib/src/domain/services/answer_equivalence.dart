/// P3：本地等价形式判断（不消耗 AI 调用）。
///
/// 只负责可本地判定的形态：选择题字母、数值（含分数/带分数/百分数/小数/整数）、
/// 多空逐空比对、括号备选、忽略空格/全半角标点。无法本地判定的语义文本返回
/// [AnswerVerdict.uncertain]，由调用方决定是否交给 AI 验证。
enum AnswerVerdict { correct, wrong, uncertain }

class AnswerEquivalence {
  const AnswerEquivalence._();

  /// 全角转半角、Unicode 数学符号归一，保留空格供带分数解析。
  static String halfWidth(String input) {
    final buffer = StringBuffer();
    for (final rune in input.trim().runes) {
      var ch = String.fromCharCode(rune);
      final code = ch.codeUnitAt(0);
      if (code >= 0xFF01 && code <= 0xFF5E) {
        ch = String.fromCharCode(code - 0xFEE0);
      } else if (code == 0x3000) {
        ch = ' ';
      }
      const replacements = <String, String>{
        '（': '(',
        '）': ')',
        '【': '[',
        '】': ']',
        '，': ',',
        '。': '.',
        '；': ';',
        '：': ':',
        '－': '-',
        '−': '-',
        '＋': '+',
        '×': '*',
        '÷': '/',
        '／': '/',
        '％': '%',
      };
      buffer.write(replacements[ch] ?? ch);
    }
    return buffer.toString();
  }

  /// 文本归一：忽略空白与小写差异。
  static String normalize(String input) {
    final half = halfWidth(input);
    final buffer = StringBuffer();
    for (final rune in half.runes) {
      final ch = String.fromCharCode(rune);
      if (ch.trim().isEmpty) continue;
      buffer.write(ch);
    }
    return buffer.toString().toLowerCase();
  }

  /// 按全半角分号/逗号/顿号拆分多空，括号内的分隔符不拆（属于括号备选集）。
  static List<String> splitTokens(String input) {
    final half = halfWidth(input).trim();
    if (half.isEmpty) return const <String>[];
    final tokens = <String>[];
    final current = StringBuffer();
    var depth = 0;
    for (final rune in half.runes) {
      final ch = String.fromCharCode(rune);
      if (ch == '(' || ch == '[') depth++;
      if (ch == ')' || ch == ']') depth = depth > 0 ? depth - 1 : 0;
      final isSeparator = (ch == ';' || ch == ',' || ch == '、');
      if (isSeparator && depth == 0) {
        final token = current.toString().trim();
        if (token.isNotEmpty) tokens.add(token);
        current.clear();
      } else {
        current.write(ch);
      }
    }
    final tail = current.toString().trim();
    if (tail.isNotEmpty) tokens.add(tail);
    return tokens;
  }

  /// 本地判定。返回 correct/wrong/uncertain（语义类无法本地确认时）。
  static AnswerVerdict judge({
    required String expected,
    required String user,
    List<String> accept = const <String>[],
    bool unordered = false,
  }) {
    final trimmedUser = halfWidth(user).trim();
    if (trimmedUser.isEmpty) return AnswerVerdict.wrong;
    final expectedValues = <String>[
      expected,
      ...accept,
    ].where((value) => value.trim().isNotEmpty).toList();
    if (expectedValues.isEmpty) return AnswerVerdict.uncertain;

    for (final value in expectedValues) {
      if (_matches(
          expectedValue: value, userValue: trimmedUser, unordered: unordered)) {
        return AnswerVerdict.correct;
      }
    }

    // 仅选择题/数值/多空属于可本地确定的错误；语义文本即使不匹配也不能
    // 回退字符串判错，必须交给语义验证或家长改判。
    if (_isLocallyDecidable(expectedValues)) {
      return AnswerVerdict.wrong;
    }
    return AnswerVerdict.uncertain;
  }

  /// 仅本地匹配，供试卷判题等离线场景使用。
  static bool matches({
    required String expected,
    required String user,
    List<String> accept = const <String>[],
    bool unordered = false,
  }) {
    for (final value in <String>[expected, ...accept]) {
      if (value.trim().isEmpty) continue;
      if (_matches(
          expectedValue: value, userValue: user, unordered: unordered)) {
        return true;
      }
    }
    return false;
  }

  /// 判断题是否属于本地可判定类型（选择/数值/多空数值）。
  static bool locallyDecidable({
    required String expected,
    required String user,
    List<String> options = const <String>[],
    String? typeName,
  }) {
    if (options.isNotEmpty) return true;
    if (RegExp(r'^[A-Da-d]$').hasMatch(normalize(expected))) return true;
    final tokens = splitTokens(expected);
    if (tokens.length > 1 &&
        tokens.any((token) => _rationalOf(token) != null)) {
      return true;
    }
    return _rationalOf(expected) != null;
  }

  /// P8：两个文本是否为同一精确数值（分数/小数/整数/百分数归一后比较）。
  static bool numericEquals(String left, String right) {
    final a = _rationalOf(left);
    final b = _rationalOf(right);
    return a != null && b != null && a == b;
  }

  /// P8：本地验算纯算术表达式（整数/小数/分数 + - × ÷ 与括号）。
  ///
  /// 返回最简分数或整数文本；含未知变量、文字描述或无法安全计算的表达式返回
  /// null，由调用方决定跳过验算而不是误判。
  static String? evaluateArithmetic(String input) {
    // 保留 ÷ 与分数斜杠的差异：35÷15/7 表示 35 除以分数 15/7，
    // 而不是左结合的 (35÷15)/7。halfWidth 会把 ÷ 归一成 /，这里先占位。
    var text = input.replaceAll('÷', '\uE000');
    text = halfWidth(text).trim();
    text = text.replaceAll('\uE000', '÷');
    if (text.isEmpty) return null;
    text = text
        .replaceAll(RegExp(r'\\times'), '*')
        .replaceAll(RegExp(r'\\div'), '÷')
        .replaceAllMapped(
          RegExp(r'\\frac\{([^{}]+)\}\{([^{}]+)\}'),
          (match) => '(${match.group(1)})/(${match.group(2)})',
        )
        .replaceAll(r'$', '')
        .replaceAll(r'\(', '')
        .replaceAll(r'\)', '');
    final equals = text.indexOf('=');
    if (equals >= 0) text = text.substring(0, equals);
    final questionMark = text.indexOf(RegExp(r'[?？]'));
    if (questionMark >= 0) text = text.substring(0, questionMark);
    final colon = text.lastIndexOf(':');
    if (colon >= 0) text = text.substring(colon + 1);
    text = text.replaceAll(
      RegExp(r'^\s*(?:计算|化简|求值|算一算)\s*'),
      '',
    );
    text = text.replaceAll(RegExp(r'\s+'), '');
    if (text.isEmpty) return null;
    if (RegExp(r'[A-Za-z\u4e00-\u9fff√]').hasMatch(text)) return null;
    final fraction = _ArithmeticParser(text).parse();
    if (fraction == null) return null;
    return fraction.denominator == BigInt.one
        ? '${fraction.numerator}'
        : '${fraction.numerator}/${fraction.denominator}';
  }

  static bool _matches({
    required String expectedValue,
    required String userValue,
    required bool unordered,
  }) {
    final expectedTokens = splitTokens(expectedValue);
    final userTokens = splitTokens(userValue);
    if (expectedTokens.isEmpty || userTokens.isEmpty) return false;

    if (expectedTokens.length > 1 || userTokens.length > 1) {
      if (expectedTokens.length != userTokens.length) return false;
      if (unordered) {
        final used = List<bool>.filled(userTokens.length, false);
        for (final expectedToken in expectedTokens) {
          var matched = false;
          for (var i = 0; i < userTokens.length; i++) {
            if (used[i]) continue;
            if (_tokenMatches(expectedToken, userTokens[i])) {
              used[i] = true;
              matched = true;
              break;
            }
          }
          if (!matched) return false;
        }
        return true;
      }
      for (var i = 0; i < expectedTokens.length; i++) {
        if (!_tokenMatches(expectedTokens[i], userTokens[i])) return false;
      }
      return true;
    }
    return _tokenMatches(expectedTokens.first, userTokens.first);
  }

  static bool _tokenMatches(String expected, String user) {
    final expectedVariants = _expandParentheses(expected);
    final userVariants = _expandParentheses(user);
    for (final e in expectedVariants) {
      for (final u in userVariants) {
        if (normalize(e) == normalize(u)) return true;
        final eNumber = _rationalOf(e);
        final uNumber = _rationalOf(u);
        if (eNumber != null && uNumber != null && eNumber == uNumber) {
          return true;
        }
      }
    }
    return false;
  }

  /// 括号备选：(3,4)/(3或4) 拆成可接受集合；单位括号如 (个) 不拆。
  static List<String> _expandParentheses(String input) {
    final text = halfWidth(input).trim();
    final results = <String>[text];
    final pattern = RegExp(r'[\(\[（【]([^\(\)\[\]（）【】]+)[\)\]）】]');
    final match = pattern.firstMatch(text);
    if (match == null) {
      if (text.contains('或')) {
        final alternatives = text
            .split('或')
            .map((item) => item.trim())
            .where((item) => item.isNotEmpty)
            .toList();
        if (alternatives.length > 1) return alternatives;
      }
      return results;
    }
    final inner = match.group(1)!.trim();
    final alternatives = inner
        .split(RegExp(r'[,;、或]'))
        .map((item) => item.trim())
        .where((item) => item.isNotEmpty)
        .toList();
    if (alternatives.length < 2) return results;
    final prefix = text.substring(0, match.start);
    final suffix = text.substring(match.end);
    results.clear();
    for (final alt in alternatives) {
      results.addAll(_expandParentheses('$prefix$alt$suffix'));
    }
    // 保留原文本作为兜底（用户可能把括号也写出来）。
    results.add(text);
    return results;
  }

  static bool _isLocallyDecidable(
    List<String> expectedValues,
  ) {
    bool localScalar(String token) {
      if (RegExp(r'^[A-Da-d]$').hasMatch(normalize(token))) return true;
      if (_rationalOf(token) != null) return true;
      final variants = _expandParentheses(token);
      return variants.length > 1 &&
          variants.every(
            (variant) =>
                RegExp(r'^[A-Da-d]$').hasMatch(normalize(variant)) ||
                _rationalOf(variant) != null,
          );
    }

    final allExpectedNumericOrChoice = expectedValues.every((value) {
      if (localScalar(value)) return true;
      final tokens = splitTokens(value);
      return tokens.isNotEmpty && tokens.every(localScalar);
    });
    return allExpectedNumericOrChoice;
  }

  /// 有理数精确解析：整数/小数/分数/带分数/百分数/「a分之b」。
  /// [BigInt] pair [numerator, denominator]。
  static _Fraction? _rationalOf(String input) {
    var text = halfWidth(input).trim();
    if (text.isEmpty) return null;
    // 去掉常见单位后缀。
    text = text.replaceAll(
      RegExp(r'\s*(?:个|元|米|厘米|千克|克|小时|分钟|秒|人|本|页|道|题|箱|辆|支|天|升|毫升)$'),
      '',
    );
    text = text.replaceAll(RegExp(r'\s+'), ' ').trim();
    var percent = false;
    if (text.endsWith('%')) {
      percent = true;
      text = text.substring(0, text.length - 1).trim();
    }

    _Fraction? fraction;
    // 带分数：a b/c 或 a又b/c。
    final mixed =
        RegExp(r'^(-?\d+)(?:\s*又\s*|\s+)(\d+)\s*/\s*(\d+)$').firstMatch(text);
    if (mixed != null) {
      final whole = BigInt.parse(mixed.group(1)!);
      final numerator = BigInt.parse(mixed.group(2)!);
      final denominator = BigInt.parse(mixed.group(3)!);
      if (denominator == BigInt.zero) return null;
      final absWhole = whole.abs();
      final sign = whole.sign < 0 ? BigInt.from(-1) : BigInt.one;
      fraction = _Fraction(
        sign * (absWhole * denominator + numerator),
        denominator,
      );
    }
    // 中文分数：a分之b。
    if (fraction == null) {
      final chinese =
          RegExp(r'^(-?\d+(?:\.\d+)?)分之(-?\d+(?:\.\d+)?)$').firstMatch(text);
      if (chinese != null) {
        final denominator = _decimalToFraction(chinese.group(1)!);
        final numerator = _decimalToFraction(chinese.group(2)!);
        if (denominator == null || numerator == null) return null;
        fraction = _Fraction(
          numerator.numerator * denominator.denominator,
          numerator.denominator * denominator.numerator,
        );
      }
    }
    // 普通分数：a/b。
    if (fraction == null) {
      final slash =
          RegExp(r'^(-?\d+(?:\.\d+)?|-?\d+)\s*/\s*(-?\d+(?:\.\d+)?|-?\d+)$')
              .firstMatch(text);
      if (slash != null) {
        final numerator = _decimalToFraction(slash.group(1)!);
        final denominator = _decimalToFraction(slash.group(2)!);
        if (numerator == null || denominator == null) return null;
        fraction = _Fraction(
          numerator.numerator * denominator.denominator,
          numerator.denominator * denominator.numerator,
        );
      }
    }
    // 整数/小数。
    if (fraction == null) {
      fraction = _decimalToFraction(text);
    }
    if (fraction == null || fraction.denominator == BigInt.zero) return null;
    if (percent) {
      fraction = _Fraction(
          fraction.numerator, fraction.denominator * BigInt.from(100));
    }
    final sign = fraction.numerator.sign < 0 ? BigInt.from(-1) : BigInt.one;
    return _Fraction(
        fraction.numerator.abs() * sign, fraction.denominator.abs());
  }

  static _Fraction? _decimalToFraction(String input) {
    final text = input.trim();
    final match = RegExp(r'^([+-]?)(\d+)(?:\.(\d+))?$').firstMatch(text);
    if (match == null) return null;
    final sign = match.group(1) == '-' ? BigInt.from(-1) : BigInt.one;
    final whole = BigInt.parse(match.group(2)!);
    final fractional = match.group(3) ?? '';
    if (fractional.isEmpty) return _Fraction(sign * whole, BigInt.one);
    final denominator = BigInt.from(10).pow(fractional.length);
    final numerator = whole * denominator + BigInt.parse(fractional);
    return _Fraction(sign * numerator, denominator);
  }
}

class _Fraction {
  _Fraction(this.numerator, this.denominator);

  final BigInt numerator;
  final BigInt denominator;

  @override
  bool operator ==(Object other) {
    if (other is! _Fraction) return false;
    return numerator * other.denominator == other.numerator * denominator;
  }

  @override
  int get hashCode => Object.hash(numerator, denominator);
}

class _ArithmeticParser {
  _ArithmeticParser(this.input);

  final String input;
  int _position = 0;

  _Fraction? parse() {
    final value = _parseSum();
    if (value == null || _position != input.length) return null;
    return value;
  }

  String? _peek() => _position < input.length ? input[_position] : null;

  _Fraction? _parseSum() {
    var left = _parseProduct();
    if (left == null) return null;
    while (_peek() == '+' || _peek() == '-') {
      final op = input[_position++];
      final right = _parseProduct();
      if (right == null) return null;
      left = _add(left!, right, op == '-');
    }
    return left;
  }

  _Fraction? _parseProduct() {
    var left = _parseFraction();
    if (left == null) return null;
    while (_peek() == '*' || _peek() == '÷') {
      final op = input[_position++];
      final right = _parseFraction();
      if (right == null) return null;
      if (op == '÷' && right.numerator == BigInt.zero) return null;
      left = op == '*'
          ? _Fraction(
              left!.numerator * right.numerator,
              left.denominator * right.denominator,
            )
          : _Fraction(
              left!.numerator * right.denominator,
              left.denominator * right.numerator,
            );
    }
    return left;
  }

  /// 分数斜杠比 ×/÷ 结合得更紧：35÷15/7 → 35 ÷ (15/7)。
  _Fraction? _parseFraction() {
    var left = _parseUnary();
    if (left == null) return null;
    while (_peek() == '/') {
      _position++;
      final right = _parseUnary();
      if (right == null || right.numerator == BigInt.zero) return null;
      left = _Fraction(
        left!.numerator * right.denominator,
        left.denominator * right.numerator,
      );
    }
    return left;
  }

  _Fraction? _parseUnary() {
    final ch = _peek();
    if (ch == '+') {
      _position++;
      return _parseUnary();
    }
    if (ch == '-') {
      _position++;
      final value = _parseUnary();
      if (value == null) return null;
      return _Fraction(-value.numerator, value.denominator);
    }
    return _parseAtom();
  }

  _Fraction? _parseAtom() {
    if (_peek() == '(') {
      _position++;
      final value = _parseSum();
      if (value == null || _peek() != ')') return null;
      _position++;
      return value;
    }
    final start = _position;
    while (_position < input.length &&
        RegExp(r'[0-9.]').hasMatch(input[_position])) {
      _position++;
    }
    if (_position == start) return null;
    final token = input.substring(start, _position);
    if ('.'.allMatches(token).length > 1) return null;
    return _decimalToFraction(token);
  }

  _Fraction _add(_Fraction a, _Fraction b, bool subtract) {
    final bn = subtract ? -b.numerator : b.numerator;
    return _Fraction(
      a.numerator * b.denominator + bn * a.denominator,
      a.denominator * b.denominator,
    );
  }

  static _Fraction? _decimalToFraction(String token) {
    if (token.isEmpty || token == '.') return null;
    final parts = token.split('.');
    final whole = BigInt.tryParse(parts.first.isEmpty ? '0' : parts.first);
    if (whole == null) return null;
    if (parts.length == 1) return _Fraction(whole, BigInt.one);
    final fractional = parts[1];
    if (fractional.isEmpty) return _Fraction(whole, BigInt.one);
    final denominator = BigInt.from(10).pow(fractional.length);
    final numerator = whole * denominator +
        BigInt.parse(fractional.isEmpty ? '0' : fractional);
    return _Fraction(numerator, denominator);
  }
}
