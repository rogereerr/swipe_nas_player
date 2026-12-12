import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

/// Folder name for full-size preview sidecars, matching the app-side
/// `kLocalPreviewFolderName`. Kept as a literal so this file stays usable by a
/// standalone `dart compile exe` target with no Flutter imports.
const String kWorkerPreviewFolder = 'swipe_nas_player预览';

const Set<String> _kVideoExt = {
  '.mp4',
  '.mkv',
  '.avi',
  '.mov',
  '.m4v',
  '.ts',
  '.wmv',
};

/// Live progress snapshot written by the worker so the UI can show status.
class PreviewWorkerStatus {
  const PreviewWorkerStatus({
    required this.running,
    required this.total,
    required this.done,
    required this.ok,
    required this.fail,
    required this.skip,
    required this.updatedMs,
  });

  final bool running;
  final int total;
  final int done;
  final int ok;
  final int fail;
  final int skip;
  final int updatedMs;

  Map<String, dynamic> toJson() => {
        'running': running,
        'total': total,
        'done': done,
        'ok': ok,
        'fail': fail,
        'skip': skip,
        'updatedMs': updatedMs,
      };

  factory PreviewWorkerStatus.fromJson(Map<String, dynamic> m) {
    return PreviewWorkerStatus(
      running: m['running'] == true,
      total: (m['total'] as num?)?.toInt() ?? 0,
      done: (m['done'] as num?)?.toInt() ?? 0,
      ok: (m['ok'] as num?)?.toInt() ?? 0,
      fail: (m['fail'] as num?)?.toInt() ?? 0,
      skip: (m['skip'] as num?)?.toInt() ?? 0,
      updatedMs: (m['updatedMs'] as num?)?.toInt() ?? 0,
    );
  }
}

Future<void> _appendLog(String path, String msg) async {
  final line = '${DateTime.now().toIso8601String().substring(11, 19)} $msg';
  try {
    final f = File(path);
    await f.writeAsString('$line\n', mode: FileMode.append, flush: true);
  } catch (_) {
    // Logging is best-effort.
  }
}

Future<void> _writeStatus(String path, PreviewWorkerStatus status) async {
  try {
    await File(path).writeAsString(jsonEncode(status.toJson()), flush: true);
  } catch (_) {
    // Status is best-effort.
  }
}

Future<List<String>> _collectVideos(List<String> roots) async {
  final videos = <String>[];
  for (final root in roots) {
    final entity = FileSystemEntity.typeSync(root);
    if (entity == FileSystemEntityType.file) {
      if (_kVideoExt.contains(p.extension(root).toLowerCase())) {
        videos.add(root);
      }
      continue;
    }
    if (entity != FileSystemEntityType.directory) continue;
    final pending = <Directory>[Directory(root)];
    while (pending.isNotEmpty) {
      final dir = pending.removeLast();
      try {
        await for (final entry
            in dir.list(followLinks: false, recursive: false)) {
          if (entry is Directory) {
            final name = p.basename(entry.path);
            if (name == kWorkerPreviewFolder || name.startsWith('.')) continue;
            pending.add(entry);
          } else if (entry is File) {
            final name = p.basename(entry.path);
            if (name.startsWith('._')) continue;
            if (_kVideoExt.contains(p.extension(name).toLowerCase())) {
              videos.add(entry.path);
            }
          }
        }
      } catch (_) {
        // Skip unreadable folders.
      }
    }
  }
  return videos;
}

/// Result of one frame extraction.
enum _GrabResult { ok, skip, fail }

Future<_GrabResult> _grabOne(
  String video,
  String ffmpeg,
  int timeoutSeconds,
) async {
  final outDir = p.join(p.dirname(video), kWorkerPreviewFolder);
  final out = p.join(outDir, '${p.basename(video)}.jpg');
  try {
    final existing = File(out);
    if (await existing.exists() && (await existing.length()) > 0) {
      return _GrabResult.skip;
    }
  } catch (_) {
    return _GrabResult.fail;
  }

  try {
    await Directory(outDir).create(recursive: true);
  } catch (_) {
    return _GrabResult.fail;
  }

  const vf = 'scale=1920:1080:force_original_aspect_ratio=decrease';
  for (final ss in const ['3', '0.5', '0']) {
    try {
      final result = await Process.run(
        ffmpeg,
        <String>[
          '-nostdin',
          '-v',
          'error',
          '-ss',
          ss,
          '-i',
          video,
          '-frames:v',
          '1',
          '-vf',
          vf,
          '-update',
          '1',
          '-q:v',
          '3',
          '-y',
          out,
        ],
      ).timeout(Duration(seconds: timeoutSeconds));
      if (result.exitCode == 0) {
        final f = File(out);
        if (await f.exists() && (await f.length()) > 0) {
          return _GrabResult.ok;
        }
      }
    } on TimeoutException {
      continue;
    } catch (_) {
      continue;
    }
  }

  try {
    final f = File(out);
    if (await f.exists()) await f.delete();
  } catch (_) {
    // Best-effort cleanup of empty output.
  }
  return _GrabResult.fail;
}

/// Standalone worker entry point. [configPath] points to a JSON file written
/// by the app containing `roots`, `ffmpeg`, `status`, `log`, `concurrency` and
/// `timeoutSeconds`.
Future<void> runPreviewWorker(String configPath) async {
  final configFile = File(configPath);
  final Map<String, dynamic> config;
  try {
    config = jsonDecode(await configFile.readAsString()) as Map<String, dynamic>;
  } catch (e) {
    stderr.writeln('preview worker: cannot read config: $e');
    exitCode = 2;
    return;
  }

  final roots = (config['roots'] as List<dynamic>? ?? const [])
      .map((v) => v.toString())
      .toList();
  final ffmpeg = config['ffmpeg']?.toString() ?? '';
  final statusPath = config['status']?.toString() ?? '';
  final logPath = config['log']?.toString() ?? '';
  final concurrency =
      (config['concurrency'] as num?)?.toInt() ?? 8;
  final timeoutSeconds =
      (config['timeoutSeconds'] as num?)?.toInt() ?? 120;

  if (ffmpeg.isEmpty || !File(ffmpeg).existsSync() || statusPath.isEmpty) {
    stderr.writeln('preview worker: ffmpeg or status path invalid');
    exitCode = 2;
    return;
  }

  await _appendLog(logPath, 'START roots=${roots.length} ffmpeg=$ffmpeg');

  final videos = await _collectVideos(roots);
  var ok = 0;
  var skip = 0;
  var fail = 0;
  var done = 0;

  await _writeStatus(
    statusPath,
    PreviewWorkerStatus(
      running: true,
      total: videos.length,
      done: 0,
      ok: 0,
      fail: 0,
      skip: 0,
      updatedMs: DateTime.now().millisecondsSinceEpoch,
    ),
  );

  final queue = <String>[...videos];
  final workerCount = concurrency.clamp(1, 16).toInt();
  final workers = List<int>.generate(workerCount, (i) => i);
  await Future.wait(workers.map((_) async {
    while (queue.isNotEmpty) {
      final video = queue.removeLast();
      final result = await _grabOne(video, ffmpeg, timeoutSeconds);
      if (result == _GrabResult.ok) {
        ok++;
      } else if (result == _GrabResult.skip) {
        skip++;
      } else {
        fail++;
      }
      done++;
      if (done % 20 == 0 || done == videos.length) {
        await _writeStatus(
          statusPath,
          PreviewWorkerStatus(
            running: true,
            total: videos.length,
            done: done,
            ok: ok,
            fail: fail,
            skip: skip,
            updatedMs: DateTime.now().millisecondsSinceEpoch,
          ),
        );
        await _appendLog(
          logPath,
          'PROGRESS $done/${videos.length} ok=$ok skip=$skip fail=$fail',
        );
      }
    }
  }));

  await _writeStatus(
    statusPath,
    PreviewWorkerStatus(
      running: false,
      total: videos.length,
      done: done,
      ok: ok,
      fail: fail,
      skip: skip,
      updatedMs: DateTime.now().millisecondsSinceEpoch,
    ),
  );
  await _appendLog(
    logPath,
    'DONE total=${videos.length} ok=$ok skip=$skip fail=$fail',
  );
  exitCode = 0;
}

/// Entry point for the standalone headless worker build.
/// GitHub Actions compiles this file with `dart compile exe`.
Future<void> main(List<String> args) async {
  if (args.isEmpty) {
    stderr.writeln('usage: preview_worker <config.json>');
    exitCode = 2;
    return;
  }
  await runPreviewWorker(args.first);
}
