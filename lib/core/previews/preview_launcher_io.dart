import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Result of trying to launch the detached preview worker.
class PreviewLaunchResult {
  const PreviewLaunchResult({
    required this.launched,
    required this.message,
  });

  final bool launched;
  final String message;
}

/// Launches a **detached** headless worker process that batch-generates
/// `swipe_nas_player预览/<video>.jpg` sidecars for every local video.
///
/// `ProcessStartMode.detachedWindows` makes the child independent of the app:
/// closing the Flutter app leaves the worker running to completion.
class PreviewLauncher {
  const PreviewLauncher();

  Future<PreviewLaunchResult> startAll(List<String> roots) async {
    if (!Platform.isWindows) {
      return const PreviewLaunchResult(
        launched: false,
        message: '后台预览目前仅支持 Windows 桌面端',
      );
    }
    final localRoots = <String>[];
    for (final root in roots) {
      if (root.isEmpty) continue;
      final type = FileSystemEntity.typeSync(root);
      if (type == FileSystemEntityType.directory ||
          type == FileSystemEntityType.file) {
        localRoots.add(root);
      }
    }
    if (localRoots.isEmpty) {
      return const PreviewLaunchResult(
        launched: false,
        message: '没有可生成预览的本地文件夹',
      );
    }

    final exeDir = p.dirname(Platform.resolvedExecutable);
    final workerExe = File(p.join(exeDir, 'preview_worker.exe'));
    if (!await workerExe.exists()) {
      return const PreviewLaunchResult(
        launched: false,
        message: '未找到后台预览组件 preview_worker.exe，请重新解压完整安装包',
      );
    }

    final ffmpeg = _findFfmpeg(exeDir);
    if (ffmpeg == null) {
      return const PreviewLaunchResult(
        launched: false,
        message: '未找到 ffmpeg，无法生成预览图',
      );
    }

    final supportDir = await getApplicationSupportDirectory();
    final configPath = p.join(supportDir.path, 'preview_worker_config.json');
    final statusPath = p.join(supportDir.path, 'preview_worker_status.json');
    final logPath = p.join(supportDir.path, 'preview_worker.log');

    final config = <String, dynamic>{
      'roots': localRoots,
      'ffmpeg': ffmpeg,
      'status': statusPath,
      'log': logPath,
      'concurrency': 8,
      'timeoutSeconds': 120,
    };
    await File(configPath).writeAsString(jsonEncode(config), flush: true);

    // Fresh run: clear the previous status so the UI does not show stale data.
    try {
      final f = File(statusPath);
      if (await f.exists()) await f.delete();
    } catch (_) {
      // Best-effort reset.
    }

    try {
      await Process.start(
        workerExe.path,
        <String>[configPath],
        workingDirectory: exeDir,
        mode: ProcessStartMode.detachedWindows,
      );
    } catch (e) {
      return PreviewLaunchResult(
        launched: false,
        message: '后台预览启动失败：$e',
      );
    }

    return PreviewLaunchResult(
      launched: true,
      message: '已启动后台预览：${localRoots.length} 个本地文件夹，关掉程序也会继续生成',
    );
  }

  String? _findFfmpeg(String exeDir) {
    final candidates = <String>[
      p.join(exeDir, 'ffmpeg.exe'),
      r'C:\Users\Administrator\.dsh-wallpaper-engine\ffmpeg\ffmpeg.exe',
      r'C:\ffmpeg\bin\ffmpeg.exe',
    ];
    for (final c in candidates) {
      if (File(c).existsSync()) return c;
    }
    // Fall back to ffmpeg on PATH via `where`.
    try {
      final result = Process.runSync('where', <String>['ffmpeg']);
      if (result.exitCode == 0) {
        final first = result.stdout
            .toString()
            .split(RegExp(r'\r?\n'))
            .map((l) => l.trim())
            .firstWhere((l) => l.isNotEmpty, orElse: () => '');
        if (first.isNotEmpty && File(first).existsSync()) return first;
      }
    } catch (_) {
      // No ffmpeg on PATH.
    }
    return null;
  }
}
