import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:path/path.dart' as p;

import 'random_access_byte_source.dart';

/// Resolver callback that returns a [RandomAccessByteSource] for a registered
/// `sourceId` and `relativePath`.
typedef ByteSourceResolver = Future<RandomAccessByteSource?> Function(
  String sourceId,
  String relativePath,
);

/// Local loopback (`127.0.0.1`) HTTP `Range` proxy server.
///
/// Translates standard HTTP `GET`/`HEAD` requests (including RFC 7233 `Range`
/// headers) from `media_kit` into random-access byte reads from SMB shares.
/// Protected by a random per-session [sessionToken] query parameter so other
/// apps on the device cannot enumerate or fetch private streams.
class SmbStreamProxy {
  SmbStreamProxy({required this.resolver});

  final ByteSourceResolver resolver;

  HttpServer? _server;
  String? _sessionToken;

  bool get isRunning => _server != null;
  int? get port => _server?.port;
  String? get sessionToken => _sessionToken;

  /// Starts the loopback HTTP server on an ephemeral port if not already running.
  Future<void> start() async {
    if (_server != null) return;
    _sessionToken = _generateToken();
    _server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _server!.listen(_handleRequest);
  }

  /// Stops the HTTP server cleanly.
  Future<void> stop() async {
    final server = _server;
    _server = null;
    _sessionToken = null;
    if (server != null) {
      await server.close(force: true);
    }
  }

  /// Builds an authenticated loopback URL for the given [sourceId] and [relativePath].
  Uri buildStreamUri({
    required String sourceId,
    required String relativePath,
  }) {
    final server = _server;
    final token = _sessionToken;
    if (server == null || token == null) {
      throw StateError('SmbStreamProxy must be started before building URIs.');
    }
    return Uri(
      scheme: 'http',
      host: InternetAddress.loopbackIPv4.address,
      port: server.port,
      path: '/stream',
      queryParameters: {
        'token': token,
        'source': sourceId,
        'path': relativePath,
      },
    );
  }

  Future<void> _handleRequest(HttpRequest request) async {
    final response = request.response;
    try {
      if (request.uri.path != '/stream') {
        response.statusCode = HttpStatus.notFound;
        await response.close();
        return;
      }

      if (request.method != 'GET' && request.method != 'HEAD') {
        response.statusCode = HttpStatus.methodNotAllowed;
        await response.close();
        return;
      }

      final token = request.uri.queryParameters['token'];
      if (token == null || token != _sessionToken) {
        response.statusCode = HttpStatus.forbidden;
        await response.close();
        return;
      }

      final sourceId = request.uri.queryParameters['source'];
      final relativePath = request.uri.queryParameters['path'];
      if (sourceId == null ||
          sourceId.isEmpty ||
          relativePath == null ||
          relativePath.isEmpty) {
        response.statusCode = HttpStatus.badRequest;
        await response.close();
        return;
      }

      final byteSource = await resolver(sourceId, relativePath);
      if (byteSource == null) {
        response.statusCode = HttpStatus.notFound;
        await response.close();
        return;
      }

      final totalLength = await byteSource.getLength();
      response.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
      response.headers.set(
        HttpHeaders.contentTypeHeader,
        byteSource.contentType,
      );

      final rangeHeader = request.headers.value(HttpHeaders.rangeHeader);
      if (rangeHeader == null || rangeHeader.isEmpty) {
        response.statusCode = HttpStatus.ok;
        response.headers.contentLength = totalLength;
        if (request.method == 'HEAD') {
          await response.close();
          return;
        }
        await _pipeStream(byteSource.openRange(0, totalLength), response);
        return;
      }

      final parsed = _parseRangeHeader(rangeHeader, totalLength);
      if (parsed == null) {
        response.statusCode = HttpStatus.requestedRangeNotSatisfiable;
        response.headers.set(
          HttpHeaders.contentRangeHeader,
          'bytes */$totalLength',
        );
        await response.close();
        return;
      }

      final (start, endRequested) = parsed;
      // libmpv typically issues an open-ended `Range: bytes=N-` and expects a
      // continuous stream. Answering that with the real end-of-file makes this
      // proxy pull the ENTIRE (often ~700 MB) file in a single response. Paired
      // with the un-throttled write below, pausing playback (or leaving the feed
      // page) stops libmpv from consuming but NOT the proxy from downloading —
      // the phone keeps showing tens of MB/s until the app is killed.
      //
      // Cap every single response to an 8 MB window. libmpv will simply issue
      // the next Range request when it needs more, which is standard HTTP
      // byte-serving behaviour and keeps bandwidth tied to actual playback.
      const maxRangeChunk = 8 * 1024 * 1024;
      final endInclusive = endRequested > start + maxRangeChunk - 1
          ? start + maxRangeChunk - 1
          : endRequested;
      final contentLength = endInclusive - start + 1;
      response.statusCode = HttpStatus.partialContent;
      response.headers.set(
        HttpHeaders.contentRangeHeader,
        'bytes $start-$endInclusive/$totalLength',
      );
      response.headers.contentLength = contentLength;

      if (request.method == 'HEAD') {
        await response.close();
        return;
      }

      await _pipeStream(
        byteSource.openRange(start, endInclusive + 1),
        response,
      );
    } on SocketException {
      // Client disconnected (e.g. user swiped to next video).
    } on HttpException {
      // Connection closed mid-stream.
    } catch (_) {
      try {
        response.statusCode = HttpStatus.internalServerError;
        await response.close();
      } catch (_) {}
    }
  }

  Future<void> _pipeStream(
    Stream<List<int>> source,
    HttpResponse response,
  ) async {
    // addStream() honours back-pressure: it waits for the socket buffer to
    // drain before pulling the next chunk from the byte source. When the
    // player pauses (or its connection drops), writes stall and the upstream
    // Range stream stops advancing instead of buffering the whole remote file.
    try {
      await response.addStream(source);
      await response.flush();
      await response.close();
    } on SocketException {
      // Client disconnected (e.g. user swiped away or paused).
    } on HttpException {
      // Connection closed mid-stream.
    } catch (_) {
      try {
        await response.close();
      } catch (_) {}
    }
  }

  /// Parses `bytes=start-end`, `bytes=start-`, or `bytes=-suffix`.
  /// Returns `(start, endInclusive)` or `null` when unsatisfiable.
  (int, int)? _parseRangeHeader(String header, int totalLength) {
    if (totalLength <= 0 || !header.startsWith('bytes=')) return null;
    final rangeSpec = header.substring('bytes='.length).split(',').first.trim();
    final parts = rangeSpec.split('-');
    if (parts.length != 2) return null;

    final startStr = parts[0].trim();
    final endStr = parts[1].trim();

    if (startStr.isEmpty && endStr.isEmpty) return null;

    if (startStr.isEmpty) {
      // Suffix byte range: bytes=-500
      final suffixLength = int.tryParse(endStr);
      if (suffixLength == null || suffixLength <= 0) return null;
      final start = (totalLength - suffixLength).clamp(0, totalLength - 1);
      return (start, totalLength - 1);
    }

    final start = int.tryParse(startStr);
    if (start == null || start < 0 || start >= totalLength) return null;

    if (endStr.isEmpty) {
      return (start, totalLength - 1);
    }

    final end = int.tryParse(endStr);
    if (end == null || end < start) return null;
    final clampedEnd = end >= totalLength ? totalLength - 1 : end;
    return (start, clampedEnd);
  }

  String _generateToken() {
    final rng = Random.secure();
    final bytes = List<int>.generate(16, (_) => rng.nextInt(256));
    return bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }

  /// Guesses standard video MIME type from file extension.
  static String mimeTypeForPath(String filePath) {
    switch (p.extension(filePath).toLowerCase()) {
      case '.mp4':
      case '.m4v':
        return 'video/mp4';
      case '.mkv':
        return 'video/x-matroska';
      case '.webm':
        return 'video/webm';
      case '.mov':
        return 'video/quicktime';
      case '.avi':
        return 'video/x-msvideo';
      case '.flv':
        return 'video/x-flv';
      case '.mpg':
      case '.mpeg':
        return 'video/mpeg';
      case '.ts':
        return 'video/mp2t';
      default:
        return 'application/octet-stream';
    }
  }
}
