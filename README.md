# Lightweight version of Alice: https://github.com/jhomlala/alice

Removed the following dependencies:

- flutter_local_notifications
- path_provider
- permission_handler
- package_info
- open_file
- shake
- chopper: ^3.0.2
- chewie: ^0.9.10
- video_player: ^0.10.8+1
- http: ^1.1.0

## Automated testing hooks (qa-agent)

Both are for **test builds only** and are off unless you turn them on with a `--dart-define`.
Alice works the same without them.

```dart
const qaLog = bool.fromEnvironment('QA_HTTP_LOG');
const qaMock = bool.fromEnvironment('QA_MOCK');

final alice = Alice(onCallFinished: qaLog ? AliceQaLog.emit : null);
final dio = Dio()
  ..interceptors.add(alice.getDioInterceptor())
  ..interceptors.addAll([if (qaMock) AliceQaMock()]); // AFTER Alice's interceptor
```

Build with `--dart-define=QA_HTTP_LOG=true --dart-define=QA_MOCK=true`.

- `AliceQaLog`: writes each finished call to the device log as `QA_HTTP` lines (secrets masked, no headers), so a
  test tool can check which APIs the app called and compare the screen with the response.
- `AliceQaMock`: fakes API answers from a rules file the test tool writes (error status, connection lost, delay,
  fake data, first N times only). It must come after Alice's interceptor so the faked calls are still recorded,
  marked `mocked`. Rules file: iOS simulator `~/Library/Developer/CoreSimulator/Devices/<UDID>/data/qa_mock.json`;
  Android `/data/user/0/<package>/files/qa_mock.json` (debug builds, written with `adb run-as`). Dio only.
