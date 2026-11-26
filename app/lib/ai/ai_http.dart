import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'chat_models.dart';

class AiResponse {
  final int status;
  final Stream<List<int>> body;
  const AiResponse(this.status, this.body);

  Future<String> text() => utf8.decodeStream(body);
}

/// HTTPS for the providers, behind an interface so tests can replay
/// recorded responses. Cancelling the body's subscription drops the connection.
abstract interface class AiHttp {
  Future<AiResponse> request(
    String method,
    Uri url, {
    Map<String, String> headers = const {},
    String? body,
  });
}

class IoAiHttp implements AiHttp {
  const IoAiHttp();

  @override
  Future<AiResponse> request(
    String method,
    Uri url, {
    Map<String, String> headers = const {},
    String? body,
  }) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 20)
      ..idleTimeout = const Duration(seconds: 5);
    try {
      final req = await client.openUrl(method, url);
      headers.forEach(req.headers.set);
      if (body != null) {
        final bytes = utf8.encode(body);
        req.contentLength = bytes.length;
        req.add(bytes);
      }
      final res = await req.close();
      final out = StreamController<List<int>>();
      StreamSubscription<List<int>>? sub;
      out.onListen = () {
        sub = res.listen(
          out.add,
          onError: (Object e) => out.addError(_networkError(e)),
          onDone: () {
            unawaited(out.close());
            client.close();
          },
        );
      };
      out.onCancel = () async {
        await sub?.cancel();
        client.close(force: true);
      };
      return AiResponse(res.statusCode, out.stream);
    } on Object catch (e) {
      client.close(force: true);
      throw _networkError(e);
    }
  }

  static ChatError _networkError(Object e) => ChatError(
    e is SocketException || e is HandshakeException || e is TimeoutException
        ? 'Couldn\'t reach the AI service. Check your internet connection.'
        : 'The connection to the AI service failed: $e',
    retryable: true,
  );
}

/// One server-sent event.
class SseEvent {
  final String event;
  final String data;
  const SseEvent(this.event, this.data);
}

/// Splits a `text/event-stream` body into events. Comment lines (starting
/// with `:`) are dropped.
Stream<SseEvent> parseSse(Stream<List<int>> body) async* {
  var event = '';
  final data = StringBuffer();
  var hasData = false;
  await for (final line in body.transform(utf8.decoder).transform(const LineSplitter())) {
    if (line.isEmpty) {
      if (hasData) yield SseEvent(event.isEmpty ? 'message' : event, data.toString());
      event = '';
      data.clear();
      hasData = false;
      continue;
    }
    if (line.startsWith(':')) continue;
    final colon = line.indexOf(':');
    final field = colon < 0 ? line : line.substring(0, colon);
    var value = colon < 0 ? '' : line.substring(colon + 1);
    if (value.startsWith(' ')) value = value.substring(1);
    switch (field) {
      case 'event':
        event = value;
      case 'data':
        if (hasData) data.write('\n');
        data.write(value);
        hasData = true;
    }
  }
  if (hasData) yield SseEvent(event.isEmpty ? 'message' : event, data.toString());
}

/// Turns a failed response into a message for the user. [provider] names
/// the service ("Anthropic", "OpenRouter").
Future<ChatError> httpError(AiResponse res, String provider) async {
  String? detail;
  try {
    final j = jsonDecode(await res.text());
    if (j is Map) {
      final e = j['error'];
      detail = switch (e) {
        {'message': final String m} => m,
        final String m => m,
        _ => null,
      };
    }
  } on Object {
    // Not JSON; the status says enough.
  }
  final suffix = detail == null ? '' : ' ($detail)';
  return switch (res.status) {
    401 || 403 => ChatError('$provider refused your API key. Check it in AI settings.$suffix'),
    402 => ChatError('Your $provider account is out of credit.$suffix'),
    404 => ChatError('$provider doesn\'t know that model. Pick another in AI settings.$suffix'),
    408 || 409 || 425 || 429 => ChatError(
      '$provider is rate-limiting requests. Wait a moment and try again.$suffix',
      retryable: true,
    ),
    >= 500 => ChatError('$provider is having trouble right now.$suffix', retryable: true),
    _ => ChatError('$provider rejected the request: ${detail ?? 'HTTP ${res.status}'}'),
  };
}
