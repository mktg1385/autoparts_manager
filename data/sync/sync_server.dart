import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';

import 'sync_crypto.dart' show kMaxBodyBytes, kSyncProtocol;

/// وضعیت سرور همگام‌سازی این گوشی
class SyncServerStatus {
  const SyncServerStatus.stopped()
      : running = false,
        port = null,
        error = null;

  const SyncServerStatus.running(int this.port)
      : running = true,
        error = null;

  const SyncServerStatus.failed(String this.error)
      : running = false,
        port = null;

  final bool running;
  final int? port;
  final String? error;
}

/// درخواست POST دریافتی (مسیرهای /sync/...)
class SyncIncoming {
  const SyncIncoming({
    required this.method,
    required this.path,
    required this.headers,
    required this.body,
    this.remoteIp = '',
  });

  final String method;
  final String path;

  /// نام سربرگ‌ها با حروف کوچک
  final Map<String, String> headers;

  /// بایت‌های خام (فشرده) بدنه
  final Uint8List body;

  /// آدرس IP گوشی درخواست‌دهنده (خالی اگر معلوم نباشد)
  final String remoteIp;
}

/// پاسخ سرور. در خطا بدنه خالی است و کد خطا در سربرگ x-error می‌آید.
class SyncReply {
  const SyncReply(this.status, this.body, [this.headers = const {}]);

  factory SyncReply.error(int status, String code) =>
      SyncReply(status, Uint8List(0), {'x-error': code});

  final int status;
  final Uint8List body;
  final Map<String, String> headers;
}

typedef SyncHandler = Future<SyncReply> Function(SyncIncoming request);

/// سرور HTTP کوچک داخل برنامه. فقط وقتی برنامه باز است اجرا می‌شود.
/// مسیرها: GET /hello (معرفی)، GET /ping (تست اتصال)
/// و POST /sync/... که به [handler] سپرده می‌شود.
class SyncServer {
  SyncServer({required this.infoProvider, this.handler});

  static const int port = 8765;

  /// شناسه برنامه، تا گوشی‌های دیگر مطمئن شوند با همین برنامه صحبت می‌کنند
  static const String appId = 'autoparts_manager';

  /// اطلاعات این گوشی (شناسه، نام، نقش) برای پاسخ به /hello
  final Future<Map<String, Object?>> Function() infoProvider;

  /// پردازشگر مسیرهای /sync/... (اگر null باشد این مسیرها 404 می‌دهند)
  final SyncHandler? handler;

  HttpServer? _server;

  final ValueNotifier<SyncServerStatus> status =
      ValueNotifier<SyncServerStatus>(const SyncServerStatus.stopped());

  Future<void> start() async {
    if (_server != null) return;
    try {
      final server = await HttpServer.bind(
        InternetAddress.anyIPv4,
        port,
        shared: true,
      );
      // امضا روی بایت‌های فشرده‌شده است، پس سرور نباید خودش فشرده کند
      server.autoCompress = false;
      _server = server;
      status.value = const SyncServerStatus.running(port);
      server.listen(
        _handle,
        onError: (Object _) {},
        cancelOnError: false,
      );
    } catch (e) {
      status.value = SyncServerStatus.failed('$e');
    }
  }

  Future<void> stop() async {
    final server = _server;
    _server = null;
    status.value = const SyncServerStatus.stopped();
    await server?.close(force: true);
  }

  Future<void> _handle(HttpRequest req) async {
    try {
      final path = req.uri.path;

      if (req.method == 'GET' && path == '/hello') {
        final info = await infoProvider();
        await _json(req, {...info, 'app': appId, 'protocol': kSyncProtocol});
      } else if (req.method == 'GET' && path == '/ping') {
        await _json(req, {
          'pong': true,
          'time': DateTime.now().millisecondsSinceEpoch,
        });
      } else if (req.method == 'POST' &&
          path.startsWith('/sync/') &&
          handler != null) {
        await _handleSync(req, path, handler!);
      } else {
        req.response.statusCode = HttpStatus.notFound;
        await req.response.close();
      }
    } catch (_) {
      try {
        req.response.statusCode = HttpStatus.internalServerError;
        await req.response.close();
      } catch (_) {}
    }
  }

  Future<void> _handleSync(
    HttpRequest req,
    String path,
    SyncHandler handler,
  ) async {
    if (req.contentLength > kMaxBodyBytes) {
      await _reply(req, SyncReply.error(413, 'too_big'));
      return;
    }

    final builder = BytesBuilder(copy: false);
    await for (final chunk in req) {
      builder.add(chunk);
      if (builder.length > kMaxBodyBytes) {
        await _reply(req, SyncReply.error(413, 'too_big'));
        return;
      }
    }

    final headers = <String, String>{};
    req.headers.forEach((name, values) {
      if (values.isNotEmpty) headers[name.toLowerCase()] = values.first;
    });

    final reply = await handler(SyncIncoming(
      method: req.method,
      path: path,
      headers: headers,
      body: builder.takeBytes(),
      remoteIp: req.connectionInfo?.remoteAddress.address ?? '',
    ));
    await _reply(req, reply);
  }

  Future<void> _reply(HttpRequest req, SyncReply reply) async {
    final res = req.response;
    res.statusCode = reply.status;
    reply.headers.forEach((k, v) => res.headers.set(k, v));
    res.headers.contentType = ContentType.binary;
    res.contentLength = reply.body.length;
    res.add(reply.body);
    await res.close();
  }

  Future<void> _json(HttpRequest req, Map<String, Object?> body) async {
    req.response.headers.contentType = ContentType.json;
    req.response.write(jsonEncode(body));
    await req.response.close();
  }
}