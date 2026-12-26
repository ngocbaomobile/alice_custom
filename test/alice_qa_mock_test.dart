import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:alice_lightweight/alice.dart';
import 'package:alice_lightweight/core/alice_core.dart';
import 'package:alice_lightweight/core/alice_dio_interceptor.dart';
import 'package:alice_lightweight/model/alice_http_call.dart';
import 'package:dio/dio.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// Stands in for the real server: answers 200 {"real": true} and counts calls.
class _Server implements HttpClientAdapter {
  int calls = 0;

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? body, Future<void>? cancel) async {
    calls++;
    return ResponseBody.fromString('{"real":true}', 200, headers: {
      Headers.contentTypeHeader: ['application/json'],
    });
  }

  @override
  void close({bool force = false}) {}
}

Future<DioException?> _fail(Future<Response<dynamic>> f) async {
  try {
    await f;
    return null;
  } on DioException catch (e) {
    return e;
  }
}

void main() {
  late Directory dir;
  late File rules;
  late _Server server;
  late Dio dio;
  late List<AliceHttpCall> done;

  void write(List<Map<String, dynamic>> r) => rules.writeAsStringSync(jsonEncode({'rules': r}));

  setUp(() {
    dir = Directory.systemTemp.createTempSync('qa_mock');
    rules = File('${dir.path}/qa_mock.json');
    server = _Server();
    done = [];
    final core = AliceCore(GlobalKey<NavigatorState>(), const AliceCustomColors(), null, null, done.add);
    dio = Dio(BaseOptions(baseUrl: 'https://api.test/'))
      ..httpClientAdapter = server
      ..interceptors.add(AliceDioInterceptor(core))
      ..interceptors.add(AliceQaMock(rulesFile: rules.path));
  });

  tearDown(() => dir.deleteSync(recursive: true));

  test('no rules file: real server, not marked mocked', () async {
    final r = await dio.get('api/orders');
    expect(r.data, {'real': true});
    expect(server.calls, 1);
    expect(done.single.toJson()['mocked'], isNull);
  });

  test('500 only the first time, then the real server (Retry works)', () async {
    write([
      {'id': 'r1', 'method': 'GET', 'pattern': '**/api/orders*', 'status': 500, 'times': 1}
    ]);
    final err = await _fail(dio.get('api/orders?page=1'));
    expect(err?.type, DioExceptionType.badResponse);
    expect(err?.response?.statusCode, 500);
    final ok = await dio.get('api/orders?page=1');
    expect(ok.data, {'real': true});
    expect(server.calls, 1); // the faked call never reached the network
    expect(done.map((c) => c.toJson()['status']).toList(), [500, 200]);
    expect(done.first.toJson()['mocked'], true);
    expect(done.last.toJson()['mocked'], isNull);
  });

  test('connection lost (status 0)', () async {
    write([
      {'id': 'r1', 'pattern': 'api/pay', 'status': 0}
    ]);
    final err = await _fail(dio.post('api/pay', data: {'a': 1}));
    expect(err?.type, DioExceptionType.connectionError);
    expect(server.calls, 0);
    expect(done.single.toJson()['mocked'], true);
  });

  test('fake data with status 200, method must match', () async {
    write([
      {'id': 'r1', 'method': 'GET', 'pattern': '**/api/summary', 'status': 200, 'body': '{"total": 7}'}
    ]);
    expect((await dio.get('api/summary')).data, {'total': 7});
    expect((await dio.post('api/summary')).data, {'real': true}); // POST is not faked
    expect(done.first.toJson()['mocked'], true);
  });

  test('delay only: real answer after the delay', () async {
    write([
      {'id': 'r1', 'pattern': '**/api/slow', 'status': null, 'delay_ms': 300}
    ]);
    final sw = Stopwatch()..start();
    final r = await dio.get('api/slow');
    expect(sw.elapsedMilliseconds, greaterThanOrEqualTo(280));
    expect(r.data, {'real': true});
    expect(done.single.toJson()['mocked'], isNull);
  });

  test('rules change while the app runs (unmock = rule removed)', () async {
    write([
      {'id': 'r1', 'pattern': '**/api/x', 'status': 503}
    ]);
    await expectLater(dio.get('api/x'), throwsA(isA<DioException>()));
    rules.deleteSync();
    expect((await dio.get('api/x')).data, {'real': true});
  });

  test('glob: * does not cross /, no * = contains', () {
    expect(AliceQaMock.matches('GET', '**/api/orders', 'GET', 'https://h/api/orders'), true);
    expect(AliceQaMock.matches('GET', '**/api/orders', 'GET', 'https://h/api/orders?page=1'), false);
    expect(AliceQaMock.matches(null, '**/api/orders/*/pay', 'POST', 'https://h/api/orders/12/pay'), true);
    expect(AliceQaMock.matches(null, '**/api/orders/*', 'GET', 'https://h/api/orders/12/pay'), false);
    expect(AliceQaMock.matches(null, 'api/orders', 'GET', 'https://h/api/orders?x=1'), true);
  });
}
