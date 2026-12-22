import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';

/// A recorded request: method, path (relative to the base URL), JSON body and headers.
class RecordedRequest {
  final String method;
  final String path;
  final Object? body;
  final Map<String, dynamic> headers;

  RecordedRequest(this.method, this.path, this.body, this.headers);

  Map<String, dynamic> get json => body as Map<String, dynamic>;
}

/// Answer for one request: a JSON response or an error to throw.
class FakeReply {
  final int status;
  final Object? json;
  final DioExceptionType? errorType;

  const FakeReply.ok(this.json, {this.status = 200}) : errorType = null;
  const FakeReply.status(this.status, this.json) : errorType = null;
  const FakeReply.error(this.errorType)
      : status = 0,
        json = null;
}

/// Dio adapter that records every request and answers from [handler].
class FakeHttpAdapter implements HttpClientAdapter {
  final FakeReply Function(RecordedRequest request) handler;
  final List<RecordedRequest> requests = [];

  FakeHttpAdapter(this.handler);

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    Object? body;
    if (requestStream != null) {
      final bytes = await requestStream.fold<List<int>>([], (all, chunk) => all..addAll(chunk));
      body = bytes.isEmpty ? null : jsonDecode(utf8.decode(bytes));
    }
    final request = RecordedRequest(
      options.method,
      options.uri.path.replaceFirst(RegExp(r'^/api'), ''),
      body,
      Map<String, dynamic>.from(options.headers),
    );
    requests.add(request);

    final reply = handler(request);
    if (reply.errorType != null) {
      throw DioException(requestOptions: options, type: reply.errorType!);
    }
    return ResponseBody.fromString(
      jsonEncode(reply.json),
      reply.status,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}
