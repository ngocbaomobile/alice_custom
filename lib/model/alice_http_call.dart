import 'package:alice_lightweight/model/alice_http_error.dart';
import 'package:alice_lightweight/model/alice_http_request.dart';
import 'package:alice_lightweight/model/alice_http_response.dart';

class AliceHttpCall {
  final int id;
  String client = "";
  bool loading = true;
  bool secure = false;
  String method = "";
  String endpoint = "";
  String server = "";
  String uri = "";
  int duration = 0;

  AliceHttpRequest? request;
  AliceHttpResponse? response;
  AliceHttpError? error;

  AliceHttpCall(this.id) {
    loading = true;
  }

  setResponse(AliceHttpResponse response) {
    this.response = response;
    loading = false;
  }

  /// Plain map of this call (for tests / log export). Values are not masked here:
  /// use [AliceQaLog] to emit it with secrets removed.
  Map<String, dynamic> toJson() => {
        'id': id,
        'client': client,
        'method': method,
        'url': uri.isNotEmpty ? uri : '${secure ? 'https' : 'http'}://$server$endpoint',
        'status': response?.status,
        'duration_ms': duration,
        'request_time': request?.time.millisecondsSinceEpoch,
        'response_time': response?.time.millisecondsSinceEpoch,
        'request_body': request?.body,
        'response_body': response?.body,
        if (error != null) 'error': error!.error?.toString(),
        // answered by AliceQaMock (a fault faked on purpose by the test tool)
        if ((request?.headers ?? const {}).containsKey('x-qa-mocked') ||
            (response?.headers ?? const {}).containsKey('x-qa-mocked'))
          'mocked': true,
      };

  String getCurlCommand() {
    if (request == null) {
      return '';
    }

    var compressed = false;
    var curlCmd = "curl";
    curlCmd += " -X " + method;
    var headers = request!.headers;
    headers.forEach((key, value) {
      if ("Accept-Encoding" == key && "gzip" == value) {
        compressed = true;
      }
      curlCmd += " -H \'$key: $value\'";
    });

    String requestBody = request!.body.toString();
    if (requestBody != '') {
      // try to keep to a single line and use a subshell to preserve any line breaks
      curlCmd += " --data \$'" + requestBody.replaceAll("\n", "\\n") + "'";
    }

    var queryParamMap = request?.queryParameters;
    int paramCount = queryParamMap?.keys.length ?? 0;
    var queryParams = "";
    if (paramCount > 0) {
      queryParams += "?";
      queryParamMap?.forEach((key, dynamic value) {
        queryParams += '$key=$value';
        paramCount -= 1;
        if (paramCount > 0) {
          queryParams += "&";
        }
      });
    }

    // If server already has http(s) don't add it again
    if (server.contains("http://") || server.contains("https://")) {
      // ignore: join_return_with_assignment
      curlCmd +=
          "${compressed ? " --compressed " : " "}${"'$server$endpoint$queryParams'"}";
    } else {
      // ignore: join_return_with_assignment
      curlCmd +=
          "${compressed ? " --compressed " : " "}${"'${secure ? 'https://' : 'http://'}$server$endpoint$queryParams'"}";
    }

    return curlCmd;
  }
}
