import 'dart:convert';

import 'package:alice_lightweight/alice.dart';
import 'package:alice_lightweight/core/alice_core.dart';
import 'package:alice_lightweight/model/alice_http_call.dart';
import 'package:alice_lightweight/model/alice_http_request.dart';
import 'package:alice_lightweight/model/alice_http_response.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

AliceHttpCall _call(int id, {dynamic reqBody = '', dynamic resBody, int status = 200}) {
  final c = AliceHttpCall(id)
    ..method = 'POST'
    ..uri = 'https://api.test/login?token=abc&page=2'
    ..request = (AliceHttpRequest()..body = reqBody);
  c.response = AliceHttpResponse()
    ..status = status
    ..body = resBody;
  return c;
}

Map<String, dynamic> _join(List<String> lines) {
  final chunks = lines.map((l) => l.split(' ').sublist(3).join(' ')).join();
  return jsonDecode(chunks) as Map<String, dynamic>;
}

void main() {
  late List<String> lines;
  setUp(() {
    lines = [];
    AliceQaLog.sink = lines.add;
    AliceQaLog.chunkChars = 900;
  });

  test('masks secrets in url, JSON string body and map body', () {
    AliceQaLog.emit(_call(1,
        reqBody: '{"email":"a@b.test","password":"mat-khau","otp":"000000"}',
        resBody: {'accessToken': 'tok', 'total': 1250000, 'rows': [{'code': 'A1'}], 'passenger': 'An'}));
    final all = lines.join('\n');
    expect(all.contains('mat-khau') || all.contains('tok"') || all.contains('000000') || all.contains('abc'), isFalse);
    final j = _join(lines);
    expect(j['url'], 'https://api.test/login?token=***&page=2');
    expect(j['status'], 200);
    expect(j['request_body']['email'], 'a@b.test');
    expect(j['response_body']['total'], 1250000);
    expect(j['response_body']['passenger'], 'An');
  });

  test('form body masked', () {
    AliceQaLog.emit(_call(2, reqBody: 'user=a&pin=1234&x=1'));
    expect(_join(lines)['request_body'], 'user=a&pin=***&x=1');
  });

  test('long body is split into several lines with ~4KB limit and joins back', () {
    AliceQaLog.chunkChars = 100;
    final rows = List.generate(50, (i) => {'code': 'Đơn hàng số $i'});
    AliceQaLog.emit(_call(3, resBody: {'rows': rows}));
    expect(lines.length, greaterThan(5));
    expect(lines.every((l) => utf8.encode(l).length < 4000), isTrue);
    expect(lines.first, startsWith('QA_HTTP '));
    expect((_join(lines)['response_body']['rows'] as List).length, 50);
  });

  test('core calls onCallFinished once per call: Dio-style and http-style', () {
    final got = <int>[];
    final core = AliceCore(GlobalKey<NavigatorState>(), const AliceCustomColors(), null, null, (c) => got.add(c.id));
    final pending = AliceHttpCall(10)..request = AliceHttpRequest()..response = AliceHttpResponse();
    core.addCall(pending); // still loading → not finished yet
    expect(got, isEmpty);
    core.addResponse(AliceHttpResponse()..status = 500, 10);
    expect(got, [10]);
    core.addCall(_call(11)..loading = false); // http package adds a complete call
    expect(got, [10, 11]);
  });

  test('a throwing hook does not break Alice', () {
    final core = AliceCore(GlobalKey<NavigatorState>(), const AliceCustomColors(), null, null, (_) => throw 'x');
    core.addCall(_call(12)..loading = false);
    expect(core.callsSubject.value.length, 1);
  });
}
