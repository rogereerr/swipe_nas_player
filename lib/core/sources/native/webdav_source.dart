import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import '../../models/media_item.dart';
import '../../models/source_config.dart';
import '../media_source.dart';
import 'random_access_byte_source.dart';
import 'smb_stream_proxy.dart';
import 'webdav_scan_cache.dart';

/// Real WebDAV media source: PROPFIND for discovery, Basic auth, and the same
/// loopback Range proxy used by SMB for playback (so media_kit/libmpv never
/// has to deal with WebDAV credentials directly).
class WebDavSource with SequentialBatchTrash implements MediaSource {
  WebDavSource({
    required this.config,
    required this.password,
    required this.proxy,
    this.hostOverride = '',
    this.previewToken = '',
    this.previewPort = '',
    this.scanCache,
  });

  @override
  final SourceConfig config;
  final String password;
  final SmbStreamProxy proxy;

  /// Optional host authority override (e.g. switching between LAN and
  /// Tailscale). Only scheme/host/port are swapped; the configured path stays
  /// identical so no source needs to be re-added. Empty means use the stored
  /// address verbatim.
  final String hostOverride;

  /// Shared secret for the NAS preview trigger service, supplied by the user
  /// in Settings. Empty means the request will likely be rejected by the
  /// service; no token is ever bundled in source code.
  final String previewToken;

  /// Port of the user-configured preview trigger service. Empty means the
  /// feature is unconfigured; no fixed port is bundled in source code.
  final String previewPort;

  /// Optional persistent directory-mtime baseline used to skip unchanged
  /// subtrees on repeat scans. Null disables incremental scanning (full scan).
  final WebDavScanCache? scanCache;

  final http.Client _client = http.Client();
  // Reuse byte sources across HTTP Range requests. Otherwise every small
  // Range request from libmpv creates a new instance and repeats a HEAD
  // request to the WebDAV server, adding latency to every seek/start.
  final Map<String, _HttpRangeByteSource> _byteSources = {};

  @override
  String get id => config.id;

  @override
  String get displayName => config.name;

  @override
  MediaSourceType get type => MediaSourceType.webdav;

  Uri get _rootUri {
    final base = Uri.parse(config.rootPath.trim());
    final override = hostOverride.trim();
    if (override.isEmpty) return base;
    // hostOverride may be a bare host or host:port. Preserve the configured
    // port for a bare host; use the explicit port when provided.
    final probe = Uri.tryParse('http://$override');
    if (probe == null || probe.host.isEmpty) return base;
    return base.replace(
      host: probe.host,
      port: probe.hasPort ? probe.port : base.port,
    );
  }

  Map<String, String> get _headers => {
        'Authorization':
            'Basic ${base64.encode(utf8.encode('${config.username}:$password'))}',
      };

  /// Build an absolute WebDAV URI from already-decoded path segments.
  /// Each segment is percent-encoded independently with [Uri.encodeComponent],
  /// so reserved characters in real file/folder names (`#`, `?`, `@`, spaces,
  /// Chinese, literal `%`) can never be parsed as URL syntax. In particular a
  /// folder like `录播#小彤叹气` must be sent as `%23`; string-concatenating the
  /// decoded path into Uri.parse made `#` a fragment and truncated the request
  /// to `录播`, which returns HTTP 404 and aborts the whole scan of large
  /// folders (e.g. the restore/ share).
  Uri _uriForSegments(Iterable<String> decodedSegments) {
    final root = _rootUri;
    final segs = decodedSegments.where((s) => s.isNotEmpty).toList();
    final encodedPath =
        segs.isEmpty ? '/' : '/${segs.map(Uri.encodeComponent).join('/')}';
    final port = root.hasPort ? ':${root.port}' : '';
    return Uri.parse('${root.scheme}://${root.host}$port$encodedPath');
  }

  Uri _childUri(String relativePath) => _uriForSegments([
        // Split the root too: encodeComponent encodes '/' to %2F, so passing
        // the whole "/qd5/restore/downloads" as one segment would corrupt it.
        ..._normalizedRootPath.split('/'),
        ...relativePath.split('/'),
      ]);

  String _decodeXmlEntities(String value) => value
      .replaceAll('&amp;', '&')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&apos;', "'");

  String _decodePercentSafely(String value) {
    try {
      return Uri.decodeFull(value);
    } catch (_) {
      // Uri.decodeFull throws ArgumentError on already-decoded non-ASCII and
      // FormatException on a stray '%'. Keep the original on either.
      return value;
    }
  }

  /// Decode a path until stable (Synology may double-encode hrefs and root
  /// paths, e.g. %25E6%259D%258F). Both the root and each href are normalized
  /// through this so prefix matching and re-encoding always agree.
  String _decodePathFully(String value) {
    var v = value;
    for (var i = 0; i < 4; i++) {
      final next = _decodePercentSafely(v);
      if (next == v) break;
      v = next;
    }
    return v;
  }

  /// Root path decoded to a stable, trailing-slash-free form. Using this BOTH
  /// for prefix stripping and for re-encoding prevents the mismatch that made
  /// a browser-picked Chinese folder resolve to a duplicated path (HTTP 404).
  String get _normalizedRootPath =>
      _decodePathFully(_rootUri.path).replaceAll(RegExp(r'/+$'), '');

  String _relativeFromHref(String href) {
    var raw = href.replaceAll(RegExp(r'<!\[CDATA\[|\]\]>'), '');
    final parsed = Uri.tryParse(raw);
    final usedParsedPath = parsed != null && parsed.path.isNotEmpty;
    var path = usedParsedPath ? parsed.path : raw;
    // Uri.path already decodes one %xx layer; normalize any remaining layers
    // and XML entities to a readable path before stripping the root prefix.
    path = _decodePathFully(_decodeXmlEntities(path));
    final rootPath = _normalizedRootPath;
    final prefix = rootPath.isEmpty ? '' : '$rootPath/';
    if (prefix.isNotEmpty && path.startsWith(prefix)) {
      path = path.substring(prefix.length);
    }
    return path.split('/').where((s) => s.isNotEmpty).join('/');
  }

  String? _tag(String block, String localName) {
    final m = RegExp(
      '<(?:[A-Za-z0-9_-]+:)?$localName\\b[^>]*>(.*?)</(?:[A-Za-z0-9_-]+:)?$localName>',
      caseSensitive: false,
      dotAll: true,
    ).firstMatch(block);
    return m?.group(1)?.trim();
  }

  Future<String> _propfindBody(String relativePath, String depth) async {
    // Large shares issue thousands of sequential PROPFINDs; a transient 5xx or
    // dropped connection must not abort the whole scan. Retry a few times with
    // backoff, but never retry deterministic auth/path errors.
    const maxAttempts = 3;
    Object? lastError;
    for (var attempt = 0; attempt < maxAttempts; attempt++) {
      try {
        final request = http.Request('PROPFIND', _childUri(relativePath))
          ..headers.addAll(_headers)
          ..headers['Depth'] = depth
          ..headers['Content-Type'] = 'application/xml';
        final response = await _client.send(request);
        final body = await response.stream.bytesToString();
        final code = response.statusCode;
        if (code >= 200 && code < 300) return body;

        final retryable = code == 408 || code == 429 || code >= 500;
        final hint = code == 401
            ? '（认证失败：请确认用户名与密码已填写且正确）'
            : code == 404
                ? '（路径不存在：请检查 WebDAV 地址）'
                : code == 405
                    ? '（服务端未启用 WebDAV）'
                    : '';
        lastError = UnsupportedError('WebDAV PROPFIND 失败：HTTP $code$hint');
        if (!retryable) break;
      } catch (e) {
        lastError = e; // network error (socket/timeout) — retry below
      }
      if (attempt < maxAttempts - 1) {
        await Future<void>.delayed(Duration(milliseconds: 200 * (attempt + 1)));
      }
    }
    throw lastError ?? UnsupportedError('WebDAV PROPFIND 失败');
  }

  Iterable<Match> _responses(String body) => RegExp(
        r'<(?:[A-Za-z0-9_-]+:)?response\b[^>]*>(.*?)</(?:[A-Za-z0-9_-]+:)?response>',
        caseSensitive: false,
        dotAll: true,
      ).allMatches(body);

  /// Number of simultaneous PROPFIND requests. Synology handled 8 in parallel
  /// at ~0.16s total in testing, vs ~1.5s for one large root request; a modest
  /// bound avoids tripping the server's MaxRequestWorkers limit.
  static const int _scanConcurrency = 8;

  @override
  Future<List<MediaItem>> scanMedia() async {
    final results = <MediaItem>[];
    final seen = <String>{};
    final visitedDirs = <String>{''};

    // Incremental baseline: directory relative path -> last-seen mtime. Empty
    // baseline (first scan, or cache unavailable) means a full scan.
    final baseline = await scanCache?.load(id) ?? <String, String>{};
    // Start from the old baseline so subtrees that get incrementally skipped
    // keep their entries. Otherwise their grandchildren would vanish from the
    // baseline and be fully rescanned next time, defeating the optimization.
    final freshBaseline = Map<String, String>.from(baseline);

    // Bounded-concurrency breadth-first traversal. Each "wave" PROPFINDs up
    // to _scanConcurrency directories in parallel and collects the child
    // directories for the next wave. A child whose mtime is unchanged is
    // skipped entirely (its videos are already in the DB from last scan).
    // Wave-based batching keeps the concurrency bound deterministic: a naive
    // shared worker pool would exit early when the first wave has only one
    // directory (the root) and never pick up the children discovered after it.
    var wave = <String>[''];
    while (wave.isNotEmpty) {
      final nextWave = <String>[];
      for (var start = 0; start < wave.length; start += _scanConcurrency) {
        final end = (start + _scanConcurrency < wave.length)
            ? start + _scanConcurrency
            : wave.length;
        final batch = wave.sublist(start, end);
        await Future.wait(batch.map((relativeDir) async {
          try {
            await _walkOne(
              relativeDir,
              results,
              seen,
              visitedDirs,
              baseline,
              freshBaseline,
              nextWave,
            );
          } catch (_) {
            // One bad directory must not abort the whole scan. _propfindBody
            // already retries transient errors; here we just skip this branch.
          }
        }));
      }
      wave = nextWave;
    }

    if (scanCache != null) {
      await scanCache!.save(id, freshBaseline);
    }
    return results;
  }

  /// PROPFIND a single directory, collect its videos, and enqueue child
  /// directories that are new or whose mtime changed since the last scan.
  Future<void> _walkOne(
    String relativeDir,
    List<MediaItem> out,
    Set<String> seen,
    Set<String> visitedDirs,
    Map<String, String> baseline,
    Map<String, String> freshBaseline,
    List<String> queue,
  ) async {
    final body = await _propfindBody(relativeDir, '1');
    for (final match in _responses(body)) {
      final block = match.group(1) ?? '';
      final hrefMatch = RegExp(
        r'<(?:[A-Za-z0-9_-]+:)?href\b[^>]*>(.*?)</(?:[A-Za-z0-9_-]+:)?href>',
        caseSensitive: false,
        dotAll: true,
      ).firstMatch(block);
      if (hrefMatch == null) continue;
      final rel = _relativeFromHref(hrefMatch.group(1) ?? '');
      if (rel.isEmpty) continue;
      final modifiedText = _tag(block, 'getlastmodified');
      final isCollection = RegExp(
        r'<(?:[A-Za-z0-9_-]+:)?collection\s*/>',
        caseSensitive: false,
      ).hasMatch(block);
      if (isCollection) {
        if (rel == relativeDir) continue;
        if (rel.startsWith('.')) continue;
        if (rel.split('/').contains(kLocalPreviewFolderName)) continue;
        if (!visitedDirs.add(rel)) continue;
        freshBaseline[rel] = modifiedText ?? '';
        // Incremental skip: unchanged directory (and therefore its whole
        // subtree) needs no PROPFIND on this scan.
        if (baseline.containsKey(rel) &&
            (modifiedText ?? '') == baseline[rel]) {
          continue;
        }
        queue.add(rel);
        continue;
      }
      if (_tag(block, 'resourcetype') != null) {
        if (RegExp(r'collection', caseSensitive: false)
            .hasMatch(_tag(block, 'resourcetype') ?? '')) {
          continue;
        }
      }
      final ext = p.extension(rel).toLowerCase();
      if (!kSupportedVideoExtensions.contains(ext)) continue;
      if (!seen.add(rel)) continue;
      final lengthText = _tag(block, 'getcontentlength');
      out.add(
        MediaItem(
          id: computeMediaId(id, rel),
          sourceId: id,
          sourceType: MediaSourceType.webdav,
          relativePath: rel,
          title: p.basenameWithoutExtension(rel),
          uri: _childUri(rel).toString(),
          sizeBytes: int.tryParse(lengthText ?? '') ?? 0,
          updatedAt: modifiedText == null ? null : DateTime.tryParse(modifiedText),
        ),
      );
    }
  }

  RandomAccessByteSource openByteSource(String relativePath) {
    final existing = _byteSources[relativePath];
    if (existing != null) return existing;
    final created = _HttpRangeByteSource(
      _childUri(relativePath),
      _headers,
      _client,
      SmbStreamProxy.mimeTypeForPath(relativePath),
    );
    _byteSources[relativePath] = created;
    return created;
  }

  @override
  Future<Uri> resolvePlayableUri(MediaItem item) async {
    if (!proxy.isRunning) await proxy.start();
    return proxy.buildStreamUri(sourceId: id, relativePath: item.relativePath);
  }

  /// Fetches a pre-generated full-size preview JPEG using the same
  /// Basic-auth WebDAV client. Previews live in a dedicated
  /// `swipe_nas_player预览/` sub-folder next to each video, named after the
  /// full video file name (e.g. `a.mp4.jpg`), so they never pollute the video
  /// listing. Returns `null` when absent (404) or on any network error, so
  /// callers transparently fall back to frame extraction.
  @override
  Future<Uint8List?> fetchSidecarBytes(MediaItem item) async {
    try {
      final sidecar = _previewUri(item.relativePath);
      final response = await _client.get(sidecar, headers: _headers);
      if (response.statusCode != 200 || response.bodyBytes.isEmpty) {
        return null;
      }
      return response.bodyBytes;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<bool> previewsAvailable(List<MediaItem> items) async {
    for (final item in items.take(5)) {
      try {
        final response = await _client.head(_previewUri(item.relativePath),
            headers: _headers);
        if (response.statusCode == 200) return true;
      } catch (_) {}
    }
    return false;
  }

  /// Notifies the user's preview trigger service (same host as WebDAV, on the
  /// port configured in Settings) to generate previews in the background. The
  /// service is idempotent and resolves the WebDAV path to the real folder.
  @override
  Future<bool> requestPreviewGeneration() async {
    // No token/port configured in Settings -> the trigger service is
    // unconfigured; skip the request rather than assuming any fixed port.
    if (previewToken.trim().isEmpty) return false;
    final port = int.tryParse(previewPort.trim());
    if (port == null || port < 1 || port > 65535) return false;
    final root = _rootUri;
    final trigger = root.replace(port: port, path: '/generate');
    try {
      final response = await _client.post(
        trigger,
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'path': root.path,
          'token': previewToken,
        }),
      );
      return response.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  /// Builds the WebDAV URI for a video's preview sidecar.
  ///
  /// The NAS-side generator writes the JPEG into a `swipe_nas_player预览/`
  /// folder NEXT TO the video, i.e. for a video at
  /// `<root>/<subdir>/<name>.mp4` the sidecar is
  /// `<root>/<subdir>/swipe_nas_player预览/<name>.mp4.jpg`. The old code put
  /// the preview folder directly under the source root, which only worked for
  /// videos at the root level and silently 404'd for every nested folder
  /// (e.g. the `restore` source), forcing needless frame extraction.
  /// [videoRelativePath] is the video path relative to the source root.
  Uri _previewUri(String videoRelativePath) {
    final dir = p.dirname(videoRelativePath);
    final name = '${p.basename(videoRelativePath)}.jpg';
    final segments = <String>[
      ..._normalizedRootPath.split('/'),
      if (dir != '.') ...dir.split('/'),
      kLocalPreviewFolderName,
      name,
    ];
    return _uriForSegments(segments);
  }

  /// WebDAV MOVE does NOT create missing destination parent directories.
  /// Synology returns HTTP 500 ("Could not rename resource") when the target
  /// parent does not exist. Since `.swipe_trash` (and any sub-folder of the
  /// video's relative path) is usually absent, create the whole destination
  /// directory chain with MKCOL first. 201 = created, 405 = already exists;
  /// both mean the directory is ready for MOVE.
  Future<void> _ensureTargetParentDirs(String targetRelativePath) async {
    final parts = targetRelativePath.split('/').where((s) => s.isNotEmpty).toList();
    if (parts.isEmpty) return;
    // The last segment is the file name; everything before it is a directory.
    final dirParts = parts.sublist(0, parts.length - 1);
    var accumulated = '';
    for (final part in dirParts) {
      accumulated = accumulated.isEmpty ? part : '$accumulated/$part';
      try {
        final req = http.Request('MKCOL', _childUri(accumulated))
          ..headers.addAll(_headers);
        final resp = await _client.send(req);
        await resp.stream.drain();
        // 201 created / 405 already exists are both fine; ignore other codes
        // and let the subsequent MOVE surface the real error to the user.
      } catch (_) {
        // Best effort: a failed MKCOL is reported by the following MOVE.
      }
    }
  }

  Future<String> _move(MediaItem item, String targetRelativePath) async {
    await _ensureTargetParentDirs(targetRelativePath);
    final request = http.Request('MOVE', _childUri(item.relativePath))
      ..headers.addAll(_headers)
      ..headers['Destination'] = _childUri(targetRelativePath).toString()
      ..headers['Overwrite'] = 'T';
    final response = await _client.send(request);
    await response.stream.drain();
    if (response.statusCode >= 400) {
      final hint = response.statusCode == 500
          ? '（目标目录不存在或无权限）'
          : response.statusCode == 409
              ? '（目标已存在且同名冲突）'
              : '';
      throw UnsupportedError(
          'WebDAV MOVE 失败：HTTP ${response.statusCode}$hint');
    }
    return _childUri(targetRelativePath).toString();
  }

  @override
  Future<String> moveToTrash(MediaItem item) async {
    final target = '.swipe_trash/${item.relativePath}';
    return _move(item, target);
  }

  @override
  Future<String> restoreFromTrash(MediaItem item) async {
    final target = item.relativePath.replaceFirst(
      RegExp(r'^\.swipe_trash/'),
      '',
    );
    return _move(item, target);
  }

  @override
  Future<bool> deletePermanently(MediaItem item) async {
    final request = http.Request('DELETE', _childUri(item.relativePath))
      ..headers.addAll(_headers);
    final response = await _client.send(request);
    await response.stream.drain();
    return response.statusCode >= 200 && response.statusCode < 300;
  }

  @override
  Future<int> emptyTrash() async {
    try {
      final body = await _propfindBody('.swipe_trash', '1');
      var removed = 0;
      for (final match in _responses(body)) {
        final block = match.group(1) ?? '';
        final hrefMatch = RegExp(
          r'<(?:[A-Za-z0-9_-]+:)?href\b[^>]*>(.*?)</(?:[A-Za-z0-9_-]+:)?href>',
          caseSensitive: false,
          dotAll: true,
        ).firstMatch(block);
        if (hrefMatch == null) continue;
        final rel = _relativeFromHref(hrefMatch.group(1) ?? '');
        if (rel.isEmpty || rel == '.swipe_trash') continue;
        final request = http.Request('DELETE', _childUri(rel))
          ..headers.addAll(_headers);
        final response = await _client.send(request);
        await response.stream.drain();
        if (response.statusCode >= 200 && response.statusCode < 300) removed++;
      }
      return removed;
    } catch (_) {
      return 0;
    }
  }

  @override
  Future<void> dispose() async {
    _byteSources.clear();
    _client.close();
  }
}

class _HttpRangeByteSource implements RandomAccessByteSource {
  _HttpRangeByteSource(this.url, this.headers, this.client, this.contentType);

  final Uri url;
  final Map<String, String> headers;
  final http.Client client;

  @override
  final String contentType;

  int? _length;

  @override
  Future<int> getLength() async {
    if (_length != null) return _length!;
    final request = http.Request('HEAD', url)..headers.addAll(headers);
    final response = await client.send(request);
    await response.stream.drain();
    _length = int.tryParse(response.headers['content-length'] ?? '') ?? 0;
    return _length!;
  }

  @override
  Stream<Uint8List> openRange(int start, int end) async* {
    final request = http.Request('GET', url)
      ..headers.addAll(headers)
      ..headers['Range'] = 'bytes=$start-${end - 1}';
    final response = await client.send(request);
    if (response.statusCode != 200 && response.statusCode != 206) {
      await response.stream.drain();
      throw StateError('WebDAV Range 请求失败：HTTP ${response.statusCode}');
    }

    // If the server ignores Range and returns 200 with the whole file, skip
    // to [start] but never forward more than [end]. Breaking the await-for
    // cancels the upstream response instead of downloading gigabytes.
    final wanted = end - start;
    var skipped = 0;
    var emitted = 0;
    await for (final chunk in response.stream) {
      var bytes = chunk is Uint8List ? chunk : Uint8List.fromList(chunk);
      if (response.statusCode == 200 && start > 0 && skipped < start) {
        final remainingSkip = start - skipped;
        if (bytes.length <= remainingSkip) {
          skipped += bytes.length;
          continue;
        }
        bytes = Uint8List.sublistView(bytes, remainingSkip);
        skipped = start;
      }
      final remainingWanted = wanted - emitted;
      if (remainingWanted <= 0) break;
      final out = bytes.length > remainingWanted
          ? Uint8List.sublistView(bytes, 0, remainingWanted)
          : bytes;
      emitted += out.length;
      yield out;
    }
  }
}
