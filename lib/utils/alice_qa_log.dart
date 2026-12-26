import 'dart:convert';

import 'package:alice_lightweight/model/alice_http_call.dart';

/// Writes each finished HTTP call to the device log as `QA_HTTP` lines, so an
/// automated test tool on the computer (qa-agent) can read the calls with
/// `adb logcat` (Android) or `log stream` (iOS simulator).
///
/// Use it only in test builds:
/// ```dart
/// Alice(onCallFinished: const bool.fromEnvironment('QA_HTTP_LOG') ? AliceQaLog.emit : null)
/// ```
/// and build with `--dart-define=QA_HTTP_LOG=true`.
///
/// Line format (one call may span several lines, a log line is limited to ~4 KB):
/// `QA_HTTP <seq> <part>/<parts> <json chunk>` — join the chunks of one `<seq>`
/// in order to get one JSON object (see [AliceHttpCall.toJson]).
///
/// Secrets are masked before anything is written: values under keys such as
/// password, token, secret, otp, pin, authorization, cookie (in JSON bodies,
/// form bodies and URL query strings) become `***`. Headers are not written.
class AliceQaLog {
  AliceQaLog._();

  static const String tag = 'QA_HTTP';
  static const String mask = '***';

  /// Characters per log line (Vietnamese text is up to 3 bytes per character).
  static int chunkChars = 900;

  /// Longer bodies are cut and marked with `<name>_truncated: true`.
  static int maxBodyChars = 20000;

  /// Where lines go; replace in tests.
  static void Function(String line) sink = print;

  static int _seq = 0;

  static final RegExp _long = RegExp(
      r'passw|passcode|passphrase|pwd|secret|token|mat_?khau|cvv|authorization|cookie|session|api_?key',
      caseSensitive: false);
  static final RegExp _short = RegExp(
      r'(?<![a-z])([Pp]ass|[Oo]tp|[Pp]in)(?![a-z])|[a-z](Pass|Otp|Pin)(?![a-z])|(?<![A-Z])(PASS|OTP|PIN)(?![A-Z])');

  /// True for keys whose value must never be written.
  static bool isSecret(String key) => _long.hasMatch(key) || _short.hasMatch(key);

  /// Hook for `Alice(onCallFinished: ...)`.
  static void emit(AliceHttpCall call) {
    final text = jsonEncode(toMaskedJson(call));
    final seq = ++_seq;
    final parts = (text.length / chunkChars).ceil().clamp(1, 1 << 30);
    for (var i = 0; i < parts; i++) {
      final end = (i + 1) * chunkChars < text.length ? (i + 1) * chunkChars : text.length;
      sink('$tag $seq ${i + 1}/$parts ${text.substring(i * chunkChars, end)}');
    }
  }

  /// [AliceHttpCall.toJson] with secrets masked and bodies size-limited.
  static Map<String, dynamic> toMaskedJson(AliceHttpCall call) {
    final m = call.toJson();
    m['url'] = maskUrl(m['url'] as String? ?? '');
    for (final k in ['request_body', 'response_body']) {
      final v = _body(m[k]);
      final s = v is String ? v : jsonEncode(v);
      if (s.length > maxBodyChars) {
        m[k] = s.substring(0, maxBodyChars);
        m['${k}_truncated'] = true;
      } else {
        m[k] = v;
      }
    }
    return m;
  }

  static String maskUrl(String url) {
    final q = url.indexOf('?');
    return q < 0 ? url : url.substring(0, q + 1) + _pairs(url.substring(q + 1));
  }

  static dynamic _body(dynamic body) {
    if (body == null) return null;
    if (body is Map || body is List) return _walk(body);
    final s = body.toString();
    final t = s.trimLeft();
    if (t.startsWith('{') || t.startsWith('[')) {
      try {
        return _walk(jsonDecode(s)); // JSON sent / received as a string
      } catch (_) {}
    }
    return s.contains('=') ? _pairs(s) : s;
  }

  static dynamic _walk(dynamic x) {
    if (x is Map) {
      return x.map((k, v) => MapEntry(
          k.toString(), isSecret(k.toString()) && v != null && v != '' ? mask : _walk(v)));
    }
    if (x is List) return x.map(_walk).toList();
    return x;
  }

  /// a=1&password=x → a=1&password=***
  static String _pairs(String text) => text.replaceAllMapped(
      RegExp(r'([^&=?#\s]+)=([^&#\s]*)'),
      (m) => m[2]!.isNotEmpty && isSecret(m[1]!) ? '${m[1]}=$mask' : m[0]!);
}
