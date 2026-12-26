import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';

/// Fakes API answers for an automated test tool (qa-agent), the way it does on
/// the web: an error status, a lost connection, a slow answer, fake data, only
/// the first N times.
///
/// The test tool writes the rules to a JSON file before the step that needs
/// them; this interceptor reads the file on each request (only when the file
/// changed). Use it only in test builds, **after** Alice's interceptor so Alice
/// (and [AliceQaLog]) still record the faked calls, marked `mocked`:
/// ```dart
/// dio.interceptors.add(alice.getDioInterceptor());
/// if (const bool.fromEnvironment('QA_MOCK')) dio.interceptors.add(AliceQaMock());
/// ```
/// and build with `--dart-define=QA_MOCK=true`.
///
/// Rules file:
/// `{"rules": [{"id": "r1", "method": "GET", "pattern": "**/api/orders*",
///   "status": 500, "body": null, "delay_ms": 0, "times": 1}]}`
/// - `pattern`: glob on the full URL, `**` = anything, `*` = anything but `/`,
///   `?` is a literal `?`; without `*` it matches any URL that contains it.
/// - `status`: HTTP status to answer; `0` = connection lost; `null` = let the
///   request go to the real server (after `delay_ms`).
/// - `times`: fake only the first N matching requests (`null` = every time).
///   Counted per rule `id`.
///
/// Where the file is: [rulesFile] if given; else on the iOS simulator
/// `~/Library/Developer/CoreSimulator/Devices/<UDID>/data/qa_mock.json`, found
/// from the app's temp folder (Dart sees no environment variables on iOS);
/// else on Android `/data/user/0/<package>/files/qa_mock.json` (written with
/// `adb run-as`, debug builds only).
class AliceQaMock extends Interceptor {
  AliceQaMock({this.rulesFile});

  /// Header added to faked requests (never sent: a faked request does not
  /// reach the network). [AliceHttpCall.toJson] reports it as `mocked`.
  static const String mockedHeader = 'x-qa-mocked';

  final String? rulesFile;

  final Map<String, int> _used = {};
  List<Map<String, dynamic>> _rules = const [];
  String? _stamp;

  String? get _path {
    if (rulesFile != null) return rulesFile;
    if (Platform.isIOS) {
      final t = Directory.systemTemp.path;
      final i = t.indexOf('/data/Containers/');
      if (i > 0) return '${t.substring(0, i)}/data/qa_mock.json';
    }
    if (Platform.isAndroid) {
      try {
        final name = File('/proc/self/cmdline').readAsStringSync().split('\u0000').first.split(':').first;
        if (name.isNotEmpty) return '/data/user/0/$name/files/qa_mock.json';
      } catch (_) {}
    }
    return null;
  }

  /// Rules now in force (reads the file again only when it changed).
  List<Map<String, dynamic>> rules() {
    final p = _path;
    final f = p == null ? null : File(p);
    if (f == null || !f.existsSync()) {
      _rules = const [];
      _stamp = null;
      return _rules;
    }
    try {
      final st = f.statSync();
      final stamp = '${st.modified.microsecondsSinceEpoch}:${st.size}';
      if (stamp != _stamp) {
        final data = jsonDecode(f.readAsStringSync());
        _rules = [for (final r in (data['rules'] as List? ?? const [])) Map<String, dynamic>.from(r as Map)];
        _stamp = stamp;
      }
    } catch (_) {
      // half-written file: keep the previous rules, read again next time
    }
    return _rules;
  }

  /// Same glob as qa-agent (`apiwatch.matcher`).
  static bool matches(String? method, String pattern, String reqMethod, String url) {
    if (method != null && method.isNotEmpty && method.toUpperCase() != reqMethod.toUpperCase()) return false;
    if (!pattern.contains('*')) return url.contains(pattern);
    final rx = RegExp('^${RegExp.escape(pattern).replaceAll(r'\*\*', '\u0000').replaceAll(r'\*', '[^/]*').replaceAll('\u0000', '.*')}\$');
    return rx.hasMatch(url);
  }

  Map<String, dynamic>? _pick(RequestOptions o) {
    for (final r in rules()) {
      if (!matches(r['method'] as String?, r['pattern'] as String? ?? '', o.method, o.uri.toString())) continue;
      final id = (r['id'] ?? r['pattern']).toString();
      final times = r['times'];
      if (times is int && (_used[id] ?? 0) >= times) continue;
      _used[id] = (_used[id] ?? 0) + 1;
      return r;
    }
    return null;
  }

  @override
  Future<void> onRequest(RequestOptions options, RequestInterceptorHandler handler) async {
    final r = _pick(options);
    if (r == null) return handler.next(options);
    final delay = r['delay_ms'];
    if (delay is num && delay > 0) await Future<void>.delayed(Duration(milliseconds: delay.toInt()));
    final status = r['status'];
    if (status == null) return handler.next(options); // only slower, real server answers
    options.headers[mockedHeader] = '1';
    if (status == 0) {
      return handler.reject(
          DioException.connectionError(requestOptions: options, reason: 'qa mock: connection lost'), true);
    }
    final body = r['body'];
    dynamic data = body;
    if (body is String && options.responseType == ResponseType.json) {
      final t = body.trimLeft();
      if (t.startsWith('{') || t.startsWith('[')) {
        try {
          data = jsonDecode(body);
        } catch (_) {}
      }
    }
    final response = Response<dynamic>(
      requestOptions: options,
      statusCode: status as int,
      data: data ?? '',
      headers: Headers.fromMap({
        mockedHeader: ['1'],
        Headers.contentTypeHeader: [data is String ? 'text/plain' : 'application/json'],
      }),
    );
    final ok = options.validateStatus(status);
    if (ok) return handler.resolve(response, true);
    return handler.reject(
        DioException.badResponse(statusCode: status, requestOptions: options, response: response), true);
  }
}
