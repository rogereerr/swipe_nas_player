import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

/// Persists the last-seen WebDAV `getlastmodified` value for every scanned
/// directory, keyed by source id. Used to skip unchanged directory trees on
/// repeat scans of very large shares (e.g. a 11k-folder NAS library).
///
/// Deliberately a plain JSON file rather than a Drift table: no schema change
/// and no `build_runner`/codegen step is needed, which keeps CI simple.
/// All I/O failures are swallowed — a missing/corrupt cache just means the
/// next scan is a full one, which is always correct.
class WebDavScanCache {
  WebDavScanCache({this.fileName = 'webdav_scan_cache.json'});

  final String fileName;
  Map<String, Map<String, String>>? _all;
  File? _file;

  Future<File> get _resolvedFile async {
    final existing = _file;
    if (existing != null) return existing;
    final dir = await getApplicationDocumentsDirectory();
    final created = File('${dir.path}/${fileName}');
    _file = created;
    return created;
  }

  /// Returns a copy of the cached directory→mtime map for [sourceId].
  Future<Map<String, String>> load(String sourceId) async {
    final all = await _loadAll();
    return Map<String, String>.from(all[sourceId] ?? const <String, String>{});
  }

  /// Replaces the cached map for [sourceId] with [dirs].
  Future<void> save(String sourceId, Map<String, String> dirs) async {
    final all = await _loadAll();
    all[sourceId] = Map<String, String>.from(dirs);
    await _writeAll(all);
  }

  Future<void> clear(String sourceId) async {
    final all = await _loadAll();
    all.remove(sourceId);
    await _writeAll(all);
  }

  Future<Map<String, Map<String, String>>> _loadAll() async {
    final cached = _all;
    if (cached != null) return cached;
    final result = <String, Map<String, String>>{};
    try {
      final file = await _resolvedFile;
      if (await file.exists()) {
        final decoded = jsonDecode(await file.readAsString());
        if (decoded is Map) {
          decoded.forEach((key, value) {
            if (key is String && value is Map) {
              result[key] = value.map(
                (k, v) => MapEntry<String, String>(
                  k.toString(),
                  v.toString(),
                ),
              );
            }
          });
        }
      }
    } catch (_) {
      // Ignore: corrupt/unreadable cache simply triggers a full scan.
    }
    _all = result;
    return result;
  }

  Future<void> _writeAll(Map<String, Map<String, String>> all) async {
    _all = all;
    try {
      final file = await _resolvedFile;
      await file.writeAsString(jsonEncode(all), flush: true);
    } catch (_) {
      // Cache is best-effort; never let persistence failure break a scan.
    }
  }
}
