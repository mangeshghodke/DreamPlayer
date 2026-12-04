import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// One canned HTTP answer: [status] plus [body].
typedef FakeHttpResponse = ({int status, String body});

/// In-memory [HttpClient] for the skip-segment client tests (issue #75).
///
/// [respond] maps the method + URL to a canned answer, so one stub can serve
/// both `api.introdb.app` and `api.themoviedb.org` inside a single call
/// chain, and can throw from the lambda to simulate a dead network.
///
/// The clients touch only a handful of members (`getUrl`, `postUrl`,
/// `write`, `headers.set`, `close`, `statusCode`, `transform`); everything
/// else falls through to [noSuchMethod], which answers null for
/// accessors/setters and fails loudly for anything else - so a member the
/// stub silently forgot is a test failure, not a wrong pass.
class FakeHttpClient implements HttpClient {
  FakeHttpClient(this.respond);

  final FakeHttpResponse Function(String method, Uri url) respond;

  @override
  Future<HttpClientRequest> getUrl(Uri url) async => _request('GET', url);

  @override
  Future<HttpClientRequest> postUrl(Uri url) async => _request('POST', url);

  FakeHttpClientRequest _request(String method, Uri url) {
    final answer = respond(method, url);
    return FakeHttpClientRequest(answer.status, answer.body);
  }

  @override
  void close({bool force = false}) {}

  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.isAccessor || invocation.isSetter) return null;
    throw StateError('FakeHttpClient.${invocation.memberName} not stubbed');
  }
}

/// The request half of [FakeHttpClient]: remembers nothing, writes nothing,
/// and hands back a canned response on [close].
class FakeHttpClientRequest implements HttpClientRequest {
  FakeHttpClientRequest(this._status, this._body);

  final int _status;
  final String _body;

  @override
  void write(Object? object) {}

  @override
  HttpHeaders get headers => _FakeHttpHeaders();

  @override
  Future<HttpClientResponse> close() async =>
      FakeHttpClientResponse(_status, _body);

  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.isAccessor || invocation.isSetter) return null;
    throw StateError(
        'FakeHttpClientRequest.${invocation.memberName} not stubbed');
  }
}

class _FakeHttpHeaders implements HttpHeaders {
  final Map<String, String> _values = <String, String>{};

  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) =>
      _values[name.toLowerCase()] = '$value';

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

/// The response half: [statusCode] plus a body stream that decodes as UTF-8
/// exactly like a real one, so `transform(utf8.decoder)` works.
class FakeHttpClientResponse implements HttpClientResponse {
  FakeHttpClientResponse(this.statusCode, this._body);

  @override
  final int statusCode;

  final String _body;

  @override
  Stream<S> transform<S>(StreamTransformer<List<int>, S> streamTransformer) =>
      Stream<List<int>>.fromIterable([utf8.encode(_body)])
          .transform(streamTransformer);

  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.isAccessor || invocation.isSetter) return null;
    throw StateError(
        'FakeHttpClientResponse.${invocation.memberName} not stubbed');
  }
}

/// A network that is simply not there: every call throws
/// [SocketException] - the same failure an offline device produces. [close]
/// stays a no-op because closing a dead transport is harmless, and the
/// clients call it in their `finally` blocks (a throw there would escape
/// their catch and turn "answered null" into an exception).
class ThrowingHttpClient implements HttpClient {
  const ThrowingHttpClient();

  @override
  void close({bool force = false}) {}

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw const SocketException('offline');
}