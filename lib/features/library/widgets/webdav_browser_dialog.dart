import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import '../../../core/sources/media_source.dart';

/// One entry shown by [WebDavBrowserDialog]: either a sub-directory or a
/// video file. [href] is the raw (still percent-encoded) server href and is
/// what we send back to the server; [name] is the decoded display label.
class _WebDavEntry {
  _WebDavEntry({
    required this.name,
    required this.href,
    required this.isDirectory,
  });

  final String name;
  final String href;
  final bool isDirectory;
}

/// Result of picking a directory in [WebDavBrowserDialog].
class WebDavBrowserResult {
  const WebDavBrowserResult({required this.url, required this.name});

  /// Full WebDAV URL of the chosen directory, ready to store as rootPath.
  final String url;

  /// Decoded last path segment, used as a default source name.
  final String name;
}

/// A lightweight, cross-platform WebDAV directory browser.
///
/// Uses plain `package:http` PROPFIND (Depth: 1) so it compiles on web too —
/// it deliberately does NOT import the native WebDavSource (which pulls in
/// dart:io through the stream proxy). Reuses the same href-decoding rules as
/// the scanner: XML entities + Synology's double percent-encoding.
class WebDavBrowserDialog extends StatefulWidget {
  const WebDavBrowserDialog({
    super.key,
    required this.baseUrl,
    required this.username,
    required this.password,
  });

  /// Server root, e.g. `http://192.168.1.107:50045` (no share path needed).
  final String baseUrl;
  final String username;
  final String password;

  @override
  State<WebDavBrowserDialog> createState() => _WebDavBrowserDialogState();
}

class _WebDavBrowserDialogState extends State<WebDavBrowserDialog> {
  final http.Client _client = http.Client();

  /// Stack of (displayName, href) for breadcrumb navigation. Empty = root.
  final List<_WebDavEntry> _stack = [];
  List<_WebDavEntry> _entries = [];
  final Set<String> _visited = {};

  bool _loading = true;
  String? _error;

  /// videoCount per directory href, filled asynchronously.
  final Map<String, int> _videoCounts = {};

  String get _base => widget.baseUrl.trim().replaceAll(RegExp(r'/+$'), '');

  String get _currentHref {
    if (_stack.isEmpty) return '/';
    final last = _stack.last.href.replaceAll(RegExp(r'/+$'), '');
    return last.isEmpty ? '/' : '$last/';
  }

  Map<String, String> get _headers => {
        'Authorization':
            'Basic ${base64.encode(utf8.encode('${widget.username}:${widget.password}'))}',
      };

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _client.close();
    super.dispose();
  }

  String _decodeEntities(String value) => value
      .replaceAll('&amp;', '&')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&apos;', "'");

  String _decodePercentSafely(String value) {
    try {
      return Uri.decodeFull(value);
    } catch (_) {
      // Uri.decodeFull throws ArgumentError on non-ASCII input (e.g. an
      // already-decoded Chinese folder name) and FormatException on a
      // malformed %XX. Keep the original on either so browsing never crashes.
      return value;
    }
  }

  /// Synology sometimes returns hrefs containing a bare `%` (e.g. a folder
  /// named `100%`) or a `%` followed by fewer/more than two hex digits.
  /// `Uri.parse` throws "Illegal percent encoding in URI" on those. Escape
  /// every non-conforming `%` to `%25` so parsing and requests never fail.
  String _sanitizePercents(String value) =>
      value.replaceAllMapped(RegExp(r'%(?![0-9a-fA-F]{2})'), (_) => '%25');

  /// Decodes a server href into a readable label (handles CDATA, XML
  /// entities and Synology's double percent-encoding).
  String _displayName(String hrefRaw) {
    var raw = hrefRaw.replaceAll(RegExp(r'<!\[CDATA\[|\]\]>'), '');
    // Uri.path already decodes a single %XX layer into UTF-8 (Chinese chars).
    // Calling decodeFull again on that result throws ArgumentError
    // ("Illegal percent encoding in URI"), which is what crashed the browser.
    final parsed = Uri.tryParse(_sanitizePercents(raw));
    var path = (parsed != null && parsed.path.isNotEmpty) ? parsed.path : raw;
    path = _decodeEntities(path);
    // Only decode another layer if a well-formed %XX still remains — that is
    // Synology's double-encoding. decodeFull is guarded so it never throws.
    if (RegExp(r'%[0-9A-Fa-f]{2}').hasMatch(path)) {
      path = _decodePercentSafely(path);
    }
    final segments = path.split('/').where((s) => s.isNotEmpty).toList();
    return segments.isEmpty ? '/' : segments.last;
  }

  /// Resolves a raw href to an absolute URL against the server root.
  Uri _absoluteUri(String hrefRaw) {
    var raw = hrefRaw.replaceAll(RegExp(r'<!\[CDATA\[|\]\]>'), '');
    // Sanitize malformed `%` before any Uri.parse/resolve — otherwise a
    // bare `%` in a Synology href throws "Illegal percent encoding in URI".
    raw = _sanitizePercents(raw);
    final baseUri = Uri.parse(_sanitizePercents(_base));
    if (raw.startsWith('http://') || raw.startsWith('https://')) {
      return Uri.parse(raw);
    }
    return baseUri.resolve(raw);
  }

  Future<String> _propfind(String href) async {
    // Always resolve rather than Uri.replace(path:): replace() re-encodes
    // existing %xx sequences, which would double-encode Chinese share names.
    final uri = _absoluteUri(href);
    final request = http.Request('PROPFIND', uri)
      ..headers.addAll(_headers)
      ..headers['Depth'] = '1'
      ..headers['Content-Type'] = 'application/xml';
    final response = await _client.send(request);
    final body = await response.stream.bytesToString();
    if (response.statusCode < 200 || response.statusCode >= 300) {
      final hint = response.statusCode == 401
          ? '（用户名或密码错误）'
          : response.statusCode == 404
              ? '（路径不存在）'
              : response.statusCode == 405
                  ? '（服务端未启用 WebDAV）'
                  : '';
      throw Exception('PROPFIND 失败：HTTP ${response.statusCode}$hint');
    }
    return body;
  }

  Iterable<Match> _responses(String body) => RegExp(
        r'<(?:[A-Za-z0-9_-]+:)?response\b[^>]*>(.*?)</(?:[A-Za-z0-9_-]+:)?response>',
        caseSensitive: false,
        dotAll: true,
      ).allMatches(body);

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final body = await _propfind(_currentHref);
      final dirs = <_WebDavEntry>[];
      final files = <_WebDavEntry>[];
      final currentClean = _currentHref.replaceAll(RegExp(r'/+$'), '');

      for (final match in _responses(body)) {
        final block = match.group(1) ?? '';
        final hrefMatch = RegExp(
          r'<(?:[A-Za-z0-9_-]+:)?href\b[^>]*>(.*?)</(?:[A-Za-z0-9_-]+:)?href>',
          caseSensitive: false,
          dotAll: true,
        ).firstMatch(block);
        if (hrefMatch == null) continue;
        final href = (hrefMatch.group(1) ?? '').trim();
        if (href.isEmpty) continue;

        // Skip the directory itself (PROPFIND includes it as the first entry).
        final hrefClean =
            _absoluteUri(href).path.replaceAll(RegExp(r'/+$'), '');
        if (hrefClean == currentClean) continue;

        final name = _displayName(href);
        if (name.isEmpty || name.startsWith('.')) continue;
        // Never browse into generated preview folders.
        if (name == kLocalPreviewFolderName) continue;

        final isDir = RegExp(
          r'<(?:[A-Za-z0-9_-]+:)?collection\s*/>',
          caseSensitive: false,
        ).hasMatch(block);

        final entry = _WebDavEntry(name: name, href: href, isDirectory: isDir);
        if (isDir) {
          dirs.add(entry);
        } else {
          if (kSupportedVideoExtensions.contains(_extOf(name))) {
            files.add(entry);
          }
        }
      }

      dirs.sort((a, b) => a.name.compareTo(b.name));
      files.sort((a, b) => a.name.compareTo(b.name));

      if (!mounted) return;
      setState(() {
        _entries = [...dirs, ...files];
        _loading = false;
      });

      // Count videos in each sub-directory asynchronously (non-blocking).
      for (final dir in dirs) {
        _countVideos(dir);
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString().replaceAll('Exception: ', '');
        _loading = false;
      });
    }
  }

  String _extOf(String name) {
    final dot = name.lastIndexOf('.');
    return dot < 0 ? '' : name.substring(dot).toLowerCase();
  }

  Future<void> _countVideos(_WebDavEntry dir) async {
    final key = _absoluteUri(dir.href).path;
    if (_visited.contains(key)) return;
    _visited.add(key);
    try {
      final body = await _propfind(dir.href);
      var count = 0;
      for (final match in _responses(body)) {
        final block = match.group(1) ?? '';
        if (RegExp(r'<(?:[A-Za-z0-9_-]+:)?collection\s*/>',
                caseSensitive: false)
            .hasMatch(block)) {
          continue;
        }
        final hrefMatch = RegExp(
          r'<(?:[A-Za-z0-9_-]+:)?href\b[^>]*>(.*?)</(?:[A-Za-z0-9_-]+:)?href>',
          caseSensitive: false,
          dotAll: true,
        ).firstMatch(block);
        if (hrefMatch == null) continue;
        final name = _displayName((hrefMatch.group(1) ?? '').trim());
        if (kSupportedVideoExtensions.contains(_extOf(name))) count++;
      }
      if (!mounted) return;
      setState(() => _videoCounts[key] = count);
    } catch (_) {
      // Counting is best-effort; leave the count blank on failure.
    }
  }

  void _enter(_WebDavEntry dir) {
    if (!dir.isDirectory) return;
    setState(() {
      _stack.add(dir);
      _entries = [];
      _videoCounts.clear();
      _visited.clear();
    });
    _load();
  }

  void _goBack() {
    if (_stack.isEmpty) return;
    setState(() {
      _stack.removeLast();
      _entries = [];
      _videoCounts.clear();
      _visited.clear();
    });
    _load();
  }

  void _pickCurrent() {
    final url = _currentHref == '/'
        ? '$_base/'
        : _absoluteUri(_currentHref).toString();
    final name = _stack.isEmpty
        ? (Uri.tryParse(_sanitizePercents(_base))?.host ?? 'WebDAV')
        : _stack.last.name;
    Navigator.of(context).pop(WebDavBrowserResult(url: url, name: name));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Dialog(
      child: SizedBox(
        width: 560,
        height: 620,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 18, 12, 8),
              child: Row(
                children: [
                  Icon(Icons.folder_special_outlined,
                      color: theme.colorScheme.primary),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      '浏览 WebDAV 目录',
                      style: theme.textTheme.titleLarge,
                    ),
                  ),
                  IconButton(
                    tooltip: '关闭',
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Text(
                '${widget.baseUrl}  →  $_currentHref',
                style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const SizedBox(height: 10),
            if (_stack.isNotEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed: _goBack,
                    icon: const Icon(Icons.arrow_upward, size: 16),
                    label: const Text('返回上一级'),
                  ),
                ),
              ),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : _error != null
                      ? Center(
                          child: Padding(
                            padding: const EdgeInsets.all(24),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.error_outline,
                                    size: 40,
                                    color: theme.colorScheme.error),
                                const SizedBox(height: 12),
                                Text(
                                  _error!,
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                      color: theme.colorScheme.error),
                                ),
                                const SizedBox(height: 12),
                                FilledButton.tonal(
                                  onPressed: _load,
                                  child: const Text('重试'),
                                ),
                              ],
                            ),
                          ),
                        )
                      : _entries.isEmpty
                          ? const Center(child: Text('这个文件夹里没有子目录或视频'))
                          : ListView.separated(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 12, vertical: 4),
                              itemCount: _entries.length,
                              separatorBuilder: (context, index) =>
                                  const Divider(height: 1),
                              itemBuilder: (context, index) {
                                final entry = _entries[index];
                                final countKey =
                                    _absoluteUri(entry.href).path;
                                final count = _videoCounts[countKey];
                                return ListTile(
                                  leading: Icon(
                                    entry.isDirectory
                                        ? Icons.folder_outlined
                                        : Icons.movie_outlined,
                                    color: entry.isDirectory
                                        ? theme.colorScheme.primary
                                        : theme.colorScheme.onSurfaceVariant,
                                  ),
                                  title: Text(entry.name),
                                  subtitle: entry.isDirectory
                                      ? Text(count == null
                                          ? '正在统计视频…'
                                          : '$count 个视频')
                                      : const Text('视频文件'),
                                  trailing: entry.isDirectory
                                      ? const Icon(Icons.chevron_right)
                                      : null,
                                  onTap: entry.isDirectory
                                      ? () => _enter(entry)
                                      : null,
                                );
                              },
                            ),
            ),
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      _stack.isEmpty ? '根目录' : _currentHref,
                      style: theme.textTheme.bodyMedium,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: 12),
                  FilledButton.icon(
                    onPressed: _pickCurrent,
                    icon: const Icon(Icons.check),
                    label: const Text('用这个目录'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
