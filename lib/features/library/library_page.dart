import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/l10n/app_localizations.dart';
import '../../core/layout/responsive_layout.dart';
import '../../core/models/media_item.dart';
import '../../core/models/source_config.dart';
import '../../core/previews/preview_launcher.dart';
import '../../core/providers/app_providers.dart';
import '../../core/sources/media_source.dart';
import '../../core/theme/app_themes.dart';
import '../../core/thumbnails/local_thumbnail_image.dart';
import '../../core/thumbnails/thumbnail_service.dart';
import '../../core/ui/quick_snackbar.dart';
import '../feed/feed_controller.dart';
import 'widgets/add_source_dialog.dart';
import 'widgets/cold_cleanup_sheet.dart';

enum _LibraryFilter { all, favorites, disliked, trashed }

/// Responsive waterfall media library with a compact collapsible header,
/// lazy hardware/keyframe thumbnails, multi-tag & disliked filtering,
/// batch selection/deletion, source management, and Cold Data Cleanup.
class LibraryPage extends ConsumerStatefulWidget {
  const LibraryPage({super.key});

  @override
  ConsumerState<LibraryPage> createState() => _LibraryPageState();
}

class _LibraryPageState extends ConsumerState<LibraryPage> {
  List<SourceConfig> _sources = const [];
  List<MediaItem> _items = const [];
  List<String> _availableTags = const [];
  String? _selectedSourceId;
  _LibraryFilter _filter = _LibraryFilter.all;
  LibrarySort _sort = LibrarySort.coldLargeFirst;
  final Set<String> _selectedTags = {};
  TagMatchMode _tagMatchMode = TagMatchMode.any;
  String _searchQuery = '';
  bool _searchExpanded = false;
  bool _loading = false;
  bool _selectionMode = false;
  bool _batchBusy = false;
  bool _folderMode = false;
  String _folderPath = '';
  bool _showAllRecursive = false;
  final Set<String> _selectedItemIds = {};
  final TextEditingController _searchCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    // If the player requested a "back to folder" jump, land directly in folder
    // mode at the video's parent folder instead of the flat grid.
    final jump = ref.read(libraryFolderJumpProvider);
    if (jump != null) {
      _folderMode = true;
      _folderPath = jump;
      _showAllRecursive = false;
      ref.read(libraryFolderJumpProvider.notifier).consume();
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadData());
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  List<MediaItem> get _selectedItems => _items
      .where((item) => _selectedItemIds.contains(item.id))
      .toList(growable: false);

  int get _selectedTotalBytes =>
      _selectedItems.fold<int>(0, (sum, item) => sum + item.sizeBytes);

  bool get _allVisibleSelected {
    final visible = _visibleItems;
    return visible.isNotEmpty &&
        visible.every((item) => _selectedItemIds.contains(item.id));
  }

  Future<void> _loadData() async {
    setState(() => _loading = true);
    final repo = ref.read(mediaStatsRepositoryProvider);
    var sources = await repo.getSources();

    if (kIsWeb && sources.isEmpty) {
      final demoConfig = SourceConfig(
        id: 'web_demo_source',
        name: 'Web 演示媒体库',
        type: MediaSourceType.local,
        rootPath: '/demo',
        createdAt: DateTime.now(),
      );
      await repo.upsertSource(demoConfig);
      final source =
          await ref.read(mediaSourceRegistryProvider).getOrCreate(demoConfig);
      final discovered = await source.scanMedia();
      await repo.upsertDiscoveredItems(discovered);
      sources = await repo.getSources();
    } else if (!kIsWeb && sources.isEmpty) {
      await ref.read(feedControllerProvider.notifier).scanDefaultLocalMedia();
      sources = await repo.getSources();
    }

    final availableTags = await repo.getAllTags(sourceId: _selectedSourceId);
    final items = await repo.queryLibrary(
      sourceId: _selectedSourceId,
      sort: _sort,
      favoritesOnly: _filter == _LibraryFilter.favorites,
      trashedOnly: _filter == _LibraryFilter.trashed,
      dislikedOnly: _filter == _LibraryFilter.disliked,
      excludeDisliked: _filter == _LibraryFilter.all,
      filterTags: _selectedTags.toList(growable: false),
      tagMatchMode: _tagMatchMode,
      searchQuery: _searchQuery,
    );

    if (!mounted) return;
    final visibleIds = items.map((e) => e.id).toSet();
    setState(() {
      _sources = sources;
      _availableTags = availableTags;
      _items = items;
      _selectedItemIds.retainAll(visibleIds);
      _loading = false;
    });
  }

  void _toggleSelectionMode() {
    setState(() {
      _selectionMode = !_selectionMode;
      if (!_selectionMode) {
        _selectedItemIds.clear();
      }
    });
  }

  void _enterSelectionWith(MediaItem item) {
    setState(() {
      _selectionMode = true;
      _selectedItemIds.add(item.id);
    });
  }

  void _toggleItemSelection(MediaItem item) {
    setState(() {
      if (_selectedItemIds.contains(item.id)) {
        _selectedItemIds.remove(item.id);
      } else {
        _selectedItemIds.add(item.id);
      }
    });
  }

  /// Long-pressing a folder enters selection mode with every video under it
  /// (recursively) selected, so the "delete selected" batch action can remove
  /// the whole folder in one go through the existing source delete path.
  void _enterSelectionWithFolder(_FolderEntry folder) {
    final videos = _videosUnder(folder.path, recursive: true);
    if (videos.isEmpty) return;
    setState(() {
      _selectionMode = true;
      _selectedItemIds.addAll(videos.map((e) => e.id));
    });
  }

  void _toggleFolderSelection(_FolderEntry folder) {
    final videos = _videosUnder(folder.path, recursive: true);
    if (videos.isEmpty) return;
    final allSelected = videos.every((v) => _selectedItemIds.contains(v.id));
    setState(() {
      for (final v in videos) {
        if (allSelected) {
          _selectedItemIds.remove(v.id);
        } else {
          _selectedItemIds.add(v.id);
        }
      }
    });
  }

  void _toggleSelectAllVisible() {
    setState(() {
      if (_allVisibleSelected) {
        _selectedItemIds.clear();
      } else {
        _selectedItemIds
          ..clear()
          ..addAll(_visibleItems.map((e) => e.id));
      }
    });
  }

  Future<void> _batchRestoreInterested() async {
    final targets = _selectedItems;
    if (targets.isEmpty || _batchBusy) return;
    setState(() => _batchBusy = true);
    try {
      final repo = ref.read(mediaStatsRepositoryProvider);
      for (final item in targets) {
        await repo.setDisliked(itemId: item.id, isDisliked: false);
      }
      if (mounted) {
        setState(() {
          _selectedItemIds.clear();
          _selectionMode = false;
        });
      }
      await ref.read(feedControllerProvider.notifier).reloadFromRepository();
      await _loadData();
      _showSnack('已恢复 ${targets.length} 个视频');
    } finally {
      if (mounted) setState(() => _batchBusy = false);
    }
  }

  Future<void> _startBackgroundPreviews() async {
    final localRoots = _sources
        .where((s) => s.type == MediaSourceType.local)
        .map((s) => s.rootPath)
        .toList();
    if (localRoots.isEmpty) {
      _showSnack('请先在媒体库加入本地文件夹，再启动后台预览');
      return;
    }
    final result = await const PreviewLauncher().startAll(localRoots);
    _showSnack(
      result.message,
      duration: const Duration(seconds: 4),
    );
  }

  void _showSnack(
    String text, {
    Duration duration = kDefaultFeedbackDuration,
  }) {
    if (!mounted) return;
    showQuickFeedbackSnackBar(
      ScaffoldMessenger.of(context),
      message: text,
      duration: duration,
      maxLines: 2,
    );
  }

  Map<String, List<MediaItem>> _groupBySource(List<MediaItem> items) {
    final grouped = <String, List<MediaItem>>{};
    for (final item in items) {
      grouped.putIfAbsent(item.sourceId, () => []).add(item);
    }
    return grouped;
  }

  List<String> _pathParts(String relativePath) => relativePath
      .split('/')
      .where((s) => s.isNotEmpty)
      .toList(growable: false);

  /// Direct child folders of [path], with recursive video counts.
  List<_FolderEntry> _foldersAt(String path) {
    final prefixParts = _pathParts(path);
    final depth = prefixParts.length;
    final names = <String>{};
    final counts = <String, int>{};
    for (final item in _items) {
      final parts = _pathParts(item.relativePath);
      if (parts.length <= depth + 1) continue;
      var matches = true;
      for (var i = 0; i < depth; i++) {
        if (parts[i] != prefixParts[i]) {
          matches = false;
          break;
        }
      }
      if (!matches) continue;
      final child = parts[depth];
      names.add(child);
      counts[child] = (counts[child] ?? 0) + 1;
    }
    return names
        .map(
          (name) => _FolderEntry(
            path: path.isEmpty ? name : '$path/$name',
            name: name,
            count: counts[name] ?? 0,
          ),
        )
        .toList(growable: false)
      ..sort((a, b) => a.name.compareTo(b.name));
  }

  /// Videos inside [path]. When [recursive] is false only direct children are
  /// returned; otherwise nested subfolders are included too.
  List<MediaItem> _videosUnder(String path, {required bool recursive}) {
    final prefixParts = _pathParts(path);
    final depth = prefixParts.length;
    return _items.where((item) {
      final parts = _pathParts(item.relativePath);
      if (parts.length <= depth) return false;
      for (var i = 0; i < depth; i++) {
        if (parts[i] != prefixParts[i]) return false;
      }
      if (parts.length == depth + 1) return true;
      return recursive;
    }).toList(growable: false);
  }

  List<MediaItem> get _visibleItems {
    if (!_folderMode) return _items;
    final recursive = _showAllRecursive || _foldersAt(_folderPath).isEmpty;
    return _videosUnder(_folderPath, recursive: recursive);
  }

  Future<void> _batchRestoreTrashed() async {
    final targets = _selectedItems;
    if (targets.isEmpty || _batchBusy) return;
    setState(() => _batchBusy = true);
    try {
      final repo = ref.read(mediaStatsRepositoryProvider);
      final registry = ref.read(mediaSourceRegistryProvider);
      var restoredCount = 0;
      for (final entry in _groupBySource(targets).entries) {
        final cfg = _sources.where((s) => s.id == entry.key).firstOrNull;
        Map<String, String> restoredMap = {
          for (final item in entry.value) item.id: item.uri,
        };
        if (cfg != null) {
          final src = await registry.getOrCreate(cfg);
          restoredMap = await src.restoreManyFromTrash(entry.value);
        }
        for (final item in entry.value) {
          final nextUri = restoredMap[item.id];
          if (nextUri == null) continue;
          await repo.setTrashed(
            itemId: item.id,
            isTrashed: false,
            trashedUri: nextUri,
          );
          restoredCount++;
        }
      }
      if (mounted) {
        setState(() {
          _selectedItemIds.clear();
          _selectionMode = false;
        });
      }
      await ref.read(feedControllerProvider.notifier).reloadFromRepository();
      await _loadData();
      _showSnack('已从待清理箱恢复 $restoredCount 个视频');
    } on MediaTrashCancelledException {
      _showSnack('已取消恢复');
    } catch (e) {
      _showSnack('恢复失败：$e');
    } finally {
      if (mounted) setState(() => _batchBusy = false);
    }
  }

  Future<void> _batchDeleteSelected() async {
    final targets = _selectedItems;
    if (targets.isEmpty || _batchBusy) return;

    final deleteBehavior = ref.read(appPreferencesProvider).deleteBehavior;
    final permanent = _filter == _LibraryFilter.trashed ||
        deleteBehavior == DeleteBehavior.permanentWithConfirm;

    if (permanent) {
      final totalBytes =
          targets.fold<int>(0, (sum, item) => sum + item.sizeBytes);
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('确认永久删除'),
          content: Text(
            '确定要永久删除选中的 ${targets.length} 个视频（共 ${_formatSize(totalBytes)}）吗？此操作无法撤销。',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('取消'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: Theme.of(ctx).colorScheme.error,
                foregroundColor: Theme.of(ctx).colorScheme.onError,
              ),
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('永久删除'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
    }

    setState(() => _batchBusy = true);
    try {
      final repo = ref.read(mediaStatsRepositoryProvider);
      final registry = ref.read(mediaSourceRegistryProvider);
      var processed = 0;

      for (final entry in _groupBySource(targets).entries) {
        final cfg = _sources.where((s) => s.id == entry.key).firstOrNull;
        if (permanent) {
          Set<String> removedIds = {for (final item in entry.value) item.id};
          if (cfg != null) {
            final src = await registry.getOrCreate(cfg);
            removedIds = await src.deleteManyPermanently(entry.value);
          }
          for (final id in removedIds) {
            await repo.removeItem(id);
            processed++;
          }
        } else {
          Map<String, String> movedMap = {
            for (final item in entry.value) item.id: item.uri,
          };
          if (cfg != null) {
            final src = await registry.getOrCreate(cfg);
            movedMap = await src.moveManyToTrash(entry.value);
          }
          for (final item in entry.value) {
            final trashedUri = movedMap[item.id];
            if (trashedUri == null) continue;
            await repo.setTrashed(
              itemId: item.id,
              isTrashed: true,
              trashedUri: trashedUri,
            );
            processed++;
          }
        }
      }

      if (mounted) {
        setState(() {
          _selectedItemIds.clear();
          _selectionMode = false;
        });
      }
      await ref.read(feedControllerProvider.notifier).reloadFromRepository();
      await _loadData();
      _showSnack(
        permanent ? '已永久删除 $processed 个视频' : '已移入待清理箱：$processed 个视频',
      );
    } on MediaTrashCancelledException {
      _showSnack('已取消清理');
    } catch (e) {
      _showSnack('操作失败：$e');
    } finally {
      if (mounted) setState(() => _batchBusy = false);
    }
  }

  Future<void> _editSource(SourceConfig config) async {
    final result = await showDialog<AddSourceResult>(
      context: context,
      builder: (_) => AddSourceDialog(existing: config),
    );
    if (result == null) return;

    final repo = ref.read(mediaStatsRepositoryProvider);
    final vault = ref.read(credentialVaultProvider);
    final registry = ref.read(mediaSourceRegistryProvider);

    // Drop the cached source instance so it is rebuilt with the new config.
    await registry.remove(config.id);

    // Only purge the local index when the root path actually changed. For a
    // rename / credential-only edit, deleting the source would wipe every
    // item's play count, favorites, tags and progress, then force a full
    // re-scan. Incremental upsert below preserves all of that local data.
    final rootChanged = result.config.rootPath.trim() != config.rootPath.trim();
    if (rootChanged) {
      await repo.deleteSource(config.id);
    }

    // Password is never pre-filled in the dialog for security. If the user
    // left it blank, keep the stored password; deleting it here would break
    // SMB/WebDAV auth on the next scan (HTTP 401).
    final needsPassword = config.type == MediaSourceType.smb ||
        config.type == MediaSourceType.webdav;
    final oldPassword =
        needsPassword ? await vault.readSourcePassword(config.id) : null;
    final effectivePassword = result.password.isNotEmpty
        ? result.password
        : (oldPassword ?? '');

    await repo.upsertSource(result.config);
    if (effectivePassword.isNotEmpty) {
      await vault.saveSourcePassword(result.config.id, effectivePassword);
    } else if (needsPassword) {
      await vault.deleteSourcePassword(config.id);
    }
    if (_selectedSourceId == config.id) {
      _selectedSourceId = result.config.id;
    }
    await _scanSource(result.config);
  }

  Future<void> _deleteSource(SourceConfig config) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('删除媒体库'),
        content: Text('确定要删除「${config.name}」吗？\n'
            '这会移除该数据源及其在本地索引中的全部视频记录，不会删除 NAS 上的实际文件。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    final repo = ref.read(mediaStatsRepositoryProvider);
    final vault = ref.read(credentialVaultProvider);
    final registry = ref.read(mediaSourceRegistryProvider);
    await registry.remove(config.id);
    await repo.deleteSource(config.id);
    if (config.type == MediaSourceType.smb ||
        config.type == MediaSourceType.webdav) {
      await vault.deleteSourcePassword(config.id);
    }
    if (_selectedSourceId == config.id) _selectedSourceId = null;
    await ref.read(feedControllerProvider.notifier).reloadFromRepository();
    await _loadData();
    _showSnack('已删除媒体库「${config.name}」');
  }

  Future<void> _addSource() async {
    final result = await showDialog<AddSourceResult>(
      context: context,
      builder: (_) => const AddSourceDialog(),
    );
    if (result == null) return;

    final repo = ref.read(mediaStatsRepositoryProvider);
    final vault = ref.read(credentialVaultProvider);
    await repo.upsertSource(result.config);
    if (result.password.isNotEmpty) {
      await vault.saveSourcePassword(result.config.id, result.password);
    }

    await _scanSource(result.config);
  }

  Future<void> _scanSource(SourceConfig config) async {
    setState(() => _loading = true);
    try {
      final source =
          await ref.read(mediaSourceRegistryProvider).getOrCreate(config);
      final discovered = await source.scanMedia();
      await ref
          .read(mediaStatsRepositoryProvider)
          .upsertDiscoveredItems(discovered);
      await ref.read(feedControllerProvider.notifier).reloadFromRepository();
      _showSnack('扫描完成：在「${config.name}」发现 ${discovered.length} 个视频');

      // New local library: automatically generate full-size preview sidecars
      // in a `swipe_nas_player预览` folder next to each video, in background.
      // Already-generated previews are skipped, so repeat scans are cheap.
      if (config.type == MediaSourceType.local && discovered.isNotEmpty) {
        final queued = await ref.read(thumbnailServiceProvider).backfillLocalPreviews(
          discovered,
          (item) => source.resolvePlayableUri(item),
        );
        if (queued > 0) {
          _showSnack('已开始后台生成 $queued 个预览图（放在各视频旁的 swipe_nas_player预览 文件夹）');
        }
      }

      // WebDAV source: always ask the NAS-side trigger service to check and
      // backfill previews after a scan. The generator is idempotent (existing
      // sidecars are skipped) and only does a cheap existence check per video,
      // so this is safe to call on every scan. Probing a few sample videos was
      // removed: it could not detect a deeply nested folder whose previews are
      // ALL missing (the sample came from another folder that already had
      // previews), which silently left such folders without any preview.
      if (config.type == MediaSourceType.webdav && discovered.isNotEmpty) {
        final accepted = await source.requestPreviewGeneration();
        if (accepted && mounted) {
          _showSnack('已通知 NAS 后台检查并补全预览图，稍后重新进入即可看到');
        }
      }
    } catch (e) {
      _showSnack('扫描失败：$e');
    } finally {
      await _loadData();
    }
  }

  Future<void> _openColdCleanupAssistant() async {
    final repo = ref.read(mediaStatsRepositoryProvider);
    final cutoff = DateTime.now().subtract(const Duration(days: 90));
    final coldItems = await repo.findColdItems(cutoff: cutoff, maxPlayCount: 0);
    if (!mounted) return;

    await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (_) => ColdCleanupSheet(
        coldItems: coldItems,
        onMoveSelectedToTrash: (selected) async {
          final registry = ref.read(mediaSourceRegistryProvider);
          try {
            for (final entry in _groupBySource(selected).entries) {
              final cfg = _sources.where((s) => s.id == entry.key).firstOrNull;
              Map<String, String> movedMap = {
                for (final item in entry.value) item.id: item.uri,
              };
              if (cfg != null) {
                final src = await registry.getOrCreate(cfg);
                movedMap = await src.moveManyToTrash(entry.value);
              }
              for (final item in entry.value) {
                final trashedUri = movedMap[item.id];
                if (trashedUri == null) continue;
                await repo.setTrashed(
                  itemId: item.id,
                  isTrashed: true,
                  trashedUri: trashedUri,
                );
              }
            }
            await ref
                .read(feedControllerProvider.notifier)
                .reloadFromRepository();
            await _loadData();
          } on MediaTrashCancelledException {
            _showSnack('已取消清理');
          } catch (e) {
            _showSnack('清理失败：$e');
          }
        },
        onEmptyAllTrash: _emptyAllTrash,
      ),
    );
  }

  Future<void> _emptyAllTrash() async {
    final repo = ref.read(mediaStatsRepositoryProvider);
    final registry = ref.read(mediaSourceRegistryProvider);
    var totalRemoved = 0;
    for (final cfg in _sources) {
      final src = await registry.getOrCreate(cfg);
      totalRemoved += await src.emptyTrash();
    }
    final trashed = await repo.queryLibrary(trashedOnly: true);
    for (final item in trashed) {
      await repo.removeItem(item.id);
    }
    await _loadData();
    _showSnack('已清空 .swipe_trash，共释放 $totalRemoved 个文件');
  }

  Future<void> _restoreTrashedItem(MediaItem item) async {
    final repo = ref.read(mediaStatsRepositoryProvider);
    final cfg = _sources.where((s) => s.id == item.sourceId).firstOrNull;
    try {
      var restoredUri = item.uri;
      if (cfg != null) {
        final src = await ref.read(mediaSourceRegistryProvider).getOrCreate(cfg);
        restoredUri = await src.restoreFromTrash(item);
      }
      await repo.setTrashed(
        itemId: item.id,
        isTrashed: false,
        trashedUri: restoredUri,
      );
      await ref.read(feedControllerProvider.notifier).reloadFromRepository();
      await _loadData();
      _showSnack('已恢复：${item.title}');
    } on MediaTrashCancelledException {
      _showSnack('已取消恢复');
    } catch (e) {
      _showSnack('恢复失败：$e');
    }
  }

  Future<Uri?> _resolveThumbUri(MediaItem item) async {
    final cfg = _sources.where((s) => s.id == item.sourceId).firstOrNull;
    if (cfg == null) return Uri.tryParse(item.uri);
    final src = await ref.read(mediaSourceRegistryProvider).getOrCreate(cfg);
    return src.resolvePlayableUri(item);
  }

  void _openInFeed(int index, {List<MediaItem>? queue}) {
    if (_filter == _LibraryFilter.trashed) return;
    ref
        .read(feedControllerProvider.notifier)
        .setQueue(queue ?? _items, initialIndex: index);
    ref.read(navigationTabProvider.notifier).selectTab(0);
  }

  String _formatSize(int bytes) {
    if (bytes >= 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
    }
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  String _sortLabel(LibrarySort sort) {
    switch (sort) {
      case LibrarySort.coldLargeFirst:
        return '冷门大文件';
      case LibrarySort.sizeDesc:
        return '体积最大';
      case LibrarySort.playCountAsc:
        return '浏览最少';
      case LibrarySort.playCountDesc:
        return '浏览最多';
      case LibrarySort.newestAdded:
        return '最近更新';
      case LibrarySort.nameAsc:
        return '名称 A-Z';
      case LibrarySort.lastPlayedDesc:
        return '最近观看';
    }
  }

  int _columnsForWidth(double width) {
    if (width >= ResponsiveLayout.desktopBreakpoint) return 5;
    if (width >= 800) return 4;
    if (width >= ResponsiveLayout.tabletBreakpoint) return 3;
    return 2;
  }

  String _emptyMessage() {
    if (_filter == _LibraryFilter.trashed) {
      return '待清理箱（.swipe_trash）为空';
    }
    if (_filter == _LibraryFilter.disliked) {
      return '暂无「不感兴趣」的视频';
    }
    if (_selectedTags.isNotEmpty) {
      return '没有匹配当前标签筛选的视频';
    }
    return '暂无视频，点击右上角 + 添加本地文件夹或 SMB 共享';
  }

  Widget _buildVideoGrid(
    BuildContext context,
    int cols,
    List<MediaItem> items,
  ) {
    return SliverPadding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 16),
      sliver: SliverGrid(
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: cols,
          crossAxisSpacing: 10,
          mainAxisSpacing: 10,
          childAspectRatio: 0.72,
        ),
        delegate: SliverChildBuilderDelegate(
          (context, index) {
            final item = items[index];
            final isSelected = _selectedItemIds.contains(item.id);
            return _MediaCard(
              key: ValueKey(item.id),
              item: item,
              formattedSize: _formatSize(item.sizeBytes),
              resolveUri: () => _resolveThumbUri(item),
              selectionMode: _selectionMode,
              selected: isSelected,
              onTap: _selectionMode
                  ? () => _toggleItemSelection(item)
                  : () => _openInFeed(index, queue: items),
              onLongPress: _selectionMode
                  ? () => _toggleItemSelection(item)
                  : () => _enterSelectionWith(item),
              onRestore: item.isTrashed && !_selectionMode
                  ? () => _restoreTrashedItem(item)
                  : null,
            );
          },
          childCount: items.length,
        ),
      ),
    );
  }

  Widget _buildFolderGrid(
    BuildContext context,
    int cols,
    List<_FolderEntry> folders,
  ) {
    return SliverPadding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
      sliver: SliverGrid(
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: cols,
          crossAxisSpacing: 10,
          mainAxisSpacing: 10,
          childAspectRatio: 1.35,
        ),
        delegate: SliverChildBuilderDelegate(
          (context, index) {
            final folder = folders[index];
            final folderItems = _videosUnder(folder.path, recursive: true);
            final allSelected = folderItems.isNotEmpty &&
                folderItems.every((v) => _selectedItemIds.contains(v.id));
            return _FolderCard(
              key: ValueKey(folder.path),
              entry: folder,
              selectionMode: _selectionMode,
              selected: allSelected,
              onTap: _selectionMode
                  ? () => _toggleFolderSelection(folder)
                  : () => setState(() {
                        _folderPath = folder.path;
                        _showAllRecursive = false;
                      }),
              onLongPress: () => _enterSelectionWithFolder(folder),
            );
          },
          childCount: folders.length,
        ),
      ),
    );
  }

  Widget _buildFolderBreadcrumb(BuildContext context) {
    final parts = _pathParts(_folderPath);
    final style = Theme.of(context).textTheme.labelMedium;
    return SliverToBoxAdapter(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 6, 8, 2),
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              TextButton.icon(
                onPressed: () => setState(() {
                  _folderPath = '';
                  _showAllRecursive = false;
                }),
                icon: const Icon(Icons.folder_open_outlined, size: 16),
                label: const Text('根目录'),
              ),
              for (var i = 0; i < parts.length; i++) ...[
                const Icon(Icons.chevron_right, size: 16),
                TextButton(
                  onPressed: () => setState(() {
                    _folderPath = parts.sublist(0, i + 1).join('/');
                    _showAllRecursive = false;
                  }),
                  child: Text(
                    _decodeForDisplay(parts[i]),
                    style: style,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildFolderActionRow(
    BuildContext context,
    List<_FolderEntry> folders,
    List<MediaItem> videos,
  ) {
    return SliverToBoxAdapter(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
        child: Row(
          children: [
            if (folders.isNotEmpty)
              FilledButton.icon(
                onPressed: () =>
                    setState(() => _showAllRecursive = !_showAllRecursive),
                icon: Icon(
                  _showAllRecursive
                      ? Icons.folder_outlined
                      : Icons.playlist_play_rounded,
                  size: 18,
                ),
                label: Text(
                  _showAllRecursive
                      ? '返回文件夹'
                      : '显示全部视频（含 ${folders.length} 个子文件夹）',
                ),
              ),
            const SizedBox(width: 8),
            Text(
              '${videos.length} 个视频',
              style: Theme.of(context).textTheme.labelMedium,
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _openTagFilterDropdown(
    BuildContext context,
    AppLocalizations l10n,
    AppThemeTokens tokens,
  ) async {
    final allTags = <String>{..._availableTags, ..._selectedTags}.toList();
    if (allTags.isEmpty) return;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (sheetCtx) {
        var searchQuery = '';
        return StatefulBuilder(
          builder: (ctx, setModalState) {
            final scheme = Theme.of(ctx).colorScheme;
            final q = searchQuery.trim().toLowerCase();
            final visibleTags = q.isEmpty
                ? allTags
                : allTags
                    .where((t) => t.toLowerCase().contains(q))
                    .toList(growable: false);

            return ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(ctx).height * 0.65,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const SizedBox(height: 10),
                  Container(
                    width: 38,
                    height: 4,
                    decoration: BoxDecoration(
                      color: tokens.hairlineSeparator,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 12, 8),
                    child: Row(
                      children: [
                        Icon(
                          Icons.label_outline_rounded,
                          size: 20,
                          color: scheme.primary,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            l10n.tagFilterLabel,
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        if (_selectedTags.length >= 2)
                          TextButton(
                            onPressed: () {
                              setModalState(() {
                                _tagMatchMode = _tagMatchMode == TagMatchMode.any
                                    ? TagMatchMode.all
                                    : TagMatchMode.any;
                              });
                              _loadData();
                            },
                            child: Text(
                              _tagMatchMode == TagMatchMode.any
                                  ? l10n.tagMatchAny
                                  : l10n.tagMatchAll,
                            ),
                          ),
                        if (_selectedTags.isNotEmpty)
                          TextButton(
                            onPressed: () {
                              setModalState(() {
                                _selectedTags.clear();
                                _tagMatchMode = TagMatchMode.any;
                              });
                              _loadData();
                            },
                            child: Text(l10n.clearTagFilter),
                          ),
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          onPressed: () => Navigator.of(sheetCtx).pop(),
                          icon: const Icon(Icons.close_rounded),
                        ),
                      ],
                    ),
                  ),
                  if (allTags.length >= 6)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                      child: TextField(
                        onChanged: (v) => setModalState(() => searchQuery = v),
                        decoration: InputDecoration(
                          hintText: l10n.searchLibraryHint,
                          prefixIcon: const Icon(Icons.search_rounded, size: 18),
                        ),
                      ),
                    ),
                  Flexible(
                    child: ListView.separated(
                      shrinkWrap: true,
                      padding: const EdgeInsets.fromLTRB(8, 0, 8, 16),
                      itemCount: visibleTags.length,
                      separatorBuilder: (_, _) => const Divider(indent: 16),
                      itemBuilder: (_, idx) {
                        final tag = visibleTags[idx];
                        final checked = _selectedTags.contains(tag);
                        return CheckboxListTile(
                          value: checked,
                          dense: true,
                          controlAffinity: ListTileControlAffinity.trailing,
                          title: Text('#$tag'),
                          onChanged: (_) {
                            setModalState(() {
                              if (checked) {
                                _selectedTags.remove(tag);
                              } else {
                                _selectedTags.add(tag);
                              }
                            });
                            _loadData();
                          },
                        );
                      },
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildTagFilterRow(
    BuildContext context,
    AppLocalizations l10n,
    AppThemeTokens tokens,
  ) {
    final accent = Theme.of(context).colorScheme.primary;
    final selectedSorted = _selectedTags.toList()
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    final unselected = _availableTags
        .where((t) => !_selectedTags.contains(t))
        .toList(growable: false);
    final orderedTags = [...selectedSorted, ...unselected];

    return SizedBox(
      key: const Key('library_tag_filter_row'),
      height: 38,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
        child: Row(
          children: [
            InkWell(
              key: const Key('library_tag_filter_button'),
              borderRadius: BorderRadius.circular(14),
              onTap: () => _openTagFilterDropdown(context, l10n, tokens),
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 5,
                ),
                decoration: BoxDecoration(
                  color: _selectedTags.isNotEmpty
                      ? accent.withValues(alpha: 0.18)
                      : tokens.secondaryFill.withValues(alpha: 0.72),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.label_outline_rounded,
                      size: 14,
                      color:
                          _selectedTags.isNotEmpty ? accent : tokens.mutedText,
                    ),
                    const SizedBox(width: 3),
                    Text(
                      _selectedTags.isEmpty
                          ? l10n.tagFilterLabel
                          : '${l10n.tagFilterLabel}(${_selectedTags.length})',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: _selectedTags.isNotEmpty
                            ? FontWeight.w600
                            : FontWeight.w400,
                        color: _selectedTags.isNotEmpty
                            ? accent
                            : tokens.mutedText,
                      ),
                    ),
                    Icon(
                      Icons.arrow_drop_down_rounded,
                      size: 16,
                      color:
                          _selectedTags.isNotEmpty ? accent : tokens.mutedText,
                    ),
                  ],
                ),
              ),
            ),
            if (_selectedTags.isNotEmpty) ...[
              const SizedBox(width: 4),
              Tooltip(
                message: l10n.clearTagFilter,
                child: InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: () {
                    _selectedTags.clear();
                    _tagMatchMode = TagMatchMode.any;
                    _loadData();
                  },
                  child: Container(
                    padding: const EdgeInsets.all(5),
                    decoration: BoxDecoration(
                      color: tokens.secondaryFill.withValues(alpha: 0.72),
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      Icons.close_rounded,
                      size: 14,
                      color: tokens.mutedText,
                    ),
                  ),
                ),
              ),
            ],
            const SizedBox(width: 6),
            Expanded(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    if (_selectedTags.length >= 2) ...[
                      InkWell(
                        borderRadius: BorderRadius.circular(14),
                        onTap: () {
                          _tagMatchMode = _tagMatchMode == TagMatchMode.any
                              ? TagMatchMode.all
                              : TagMatchMode.any;
                          _loadData();
                        },
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 9,
                            vertical: 5,
                          ),
                          decoration: BoxDecoration(
                            color: accent.withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: Text(
                            _tagMatchMode == TagMatchMode.any
                                ? l10n.tagMatchAny
                                : l10n.tagMatchAll,
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: accent,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                    ],
                    for (var i = 0; i < orderedTags.length; i++) ...[
                      if (i > 0) const SizedBox(width: 6),
                      _FilterPill(
                        label: '#${orderedTags[i]}',
                        selected: _selectedTags.contains(orderedTags[i]),
                        onTap: () {
                          final tag = orderedTags[i];
                          if (_selectedTags.contains(tag)) {
                            _selectedTags.remove(tag);
                          } else {
                            _selectedTags.add(tag);
                          }
                          _loadData();
                        },
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBatchActionBar(
    BuildContext context,
    AppLocalizations l10n,
    AppThemeTokens tokens,
  ) {
    final scheme = Theme.of(context).colorScheme;
    final selectedCount = _selectedItems.length;
    final totalBytes = _selectedTotalBytes;
    final hasSelection = selectedCount > 0 && !_batchBusy;

    return Container(
      decoration: BoxDecoration(
        color: tokens.cardBackground,
        border: Border(
          top: BorderSide(color: tokens.hairlineSeparator, width: 0.6),
        ),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  TextButton.icon(
                    onPressed:
                        _items.isEmpty || _batchBusy ? null : _toggleSelectAllVisible,
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      visualDensity: VisualDensity.compact,
                    ),
                    icon: Icon(
                      _allVisibleSelected
                          ? Icons.deselect_rounded
                          : Icons.select_all_rounded,
                      size: 18,
                    ),
                    label: Text(
                      _allVisibleSelected ? l10n.deselectAll : l10n.selectAll,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '$selectedCount / ${_items.length} · ${_formatSize(totalBytes)}',
                      textAlign: TextAlign.end,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: tokens.mutedText,
                            fontWeight: FontWeight.w500,
                          ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Row(
                children: [
                  if (_filter == _LibraryFilter.disliked) ...[
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: hasSelection ? _batchRestoreInterested : null,
                        icon: const Icon(Icons.thumb_up_alt_outlined, size: 17),
                        label: Text(
                          l10n.restoreInterested,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                  ] else if (_filter == _LibraryFilter.trashed) ...[
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: hasSelection ? _batchRestoreTrashed : null,
                        icon: const Icon(Icons.restore_rounded, size: 17),
                        label: const Text(
                          '恢复',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                  ],
                  Expanded(
                    child: FilledButton.icon(
                      style: FilledButton.styleFrom(
                        backgroundColor: scheme.error,
                        foregroundColor: scheme.onError,
                      ),
                      onPressed: hasSelection ? _batchDeleteSelected : null,
                      icon: Icon(
                        _filter == _LibraryFilter.trashed
                            ? Icons.delete_forever_rounded
                            : Icons.delete_outline_rounded,
                        size: 18,
                      ),
                      label: Text(
                        _batchBusy
                            ? '...'
                            : '${l10n.deleteSelected}${selectedCount > 0 ? ' ($selectedCount)' : ''}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final tokens = AppThemeTokens.of(context);
    final accent = Theme.of(context).colorScheme.primary;
    final hasTagsBar = _availableTags.isNotEmpty || _selectedTags.isNotEmpty;
    final bottomHeight = 44.0 +
        (_sources.isNotEmpty ? 38.0 : 0.0) +
        (hasTagsBar ? 38.0 : 0.0);

    return Scaffold(
      bottomNavigationBar:
          _selectionMode ? _buildBatchActionBar(context, l10n, tokens) : null,
      body: LayoutBuilder(
        builder: (context, constraints) {
          final cols = _columnsForWidth(constraints.maxWidth);
          return CustomScrollView(
            slivers: [
              SliverAppBar(
                floating: true,
                snap: true,
                pinned: false,
                titleSpacing: 16,
                title: _searchExpanded
                    ? TextField(
                        controller: _searchCtrl,
                        autofocus: true,
                        decoration: InputDecoration(
                          isDense: true,
                          hintText: l10n.searchLibraryHint,
                          border: InputBorder.none,
                          suffixIcon: IconButton(
                            icon: const Icon(Icons.close, size: 20),
                            onPressed: () {
                              _searchCtrl.clear();
                              _searchQuery = '';
                              _searchExpanded = false;
                              _loadData();
                            },
                          ),
                        ),
                        onChanged: (v) {
                          _searchQuery = v;
                          _loadData();
                        },
                      )
                    : Text(l10n.libraryTitle),
                actions: [
                  IconButton(
                    tooltip: _folderMode ? '显示全部视频' : '按文件夹浏览',
                    onPressed: () => setState(() {
                      _folderMode = !_folderMode;
                      _folderPath = '';
                      _showAllRecursive = false;
                    }),
                    icon: Icon(
                      _folderMode
                          ? Icons.grid_view_rounded
                          : Icons.folder_outlined,
                    ),
                  ),
                  if (!_searchExpanded)
                    IconButton(
                      tooltip: '搜索',
                      onPressed: () => setState(() => _searchExpanded = true),
                      icon: const Icon(Icons.search),
                    ),
                  IconButton(
                    tooltip:
                        _selectionMode ? l10n.exitBatchSelect : l10n.batchSelect,
                    onPressed: _toggleSelectionMode,
                    icon: Icon(
                      _selectionMode
                          ? Icons.close_rounded
                          : Icons.checklist_rounded,
                    ),
                  ),
                  IconButton(
                    tooltip: '扫描本机全部视频',
                    onPressed: () async {
                      final count = await ref
                          .read(feedControllerProvider.notifier)
                          .scanDefaultLocalMedia(force: true);
                      await ref
                          .read(feedControllerProvider.notifier)
                          .reloadFromRepository();
                      await _loadData();
                      _showSnack('本机媒体库扫描完成：发现 $count 个视频');
                    },
                    icon: const Icon(Icons.perm_media_outlined),
                  ),
                  IconButton(
                    tooltip: '硬盘瘦身助手',
                    onPressed: _openColdCleanupAssistant,
                    icon: const Icon(Icons.cleaning_services_outlined),
                  ),
                  IconButton(
                    tooltip: '添加数据源',
                    onPressed: _addSource,
                    icon: const Icon(Icons.add_circle_outline),
                  ),
                ],
                bottom: PreferredSize(
                  preferredSize: Size.fromHeight(bottomHeight),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (_sources.isNotEmpty)
                        _ScrollablePills(
                          children: [
                              Padding(
                                padding: const EdgeInsets.only(right: 6),
                                child: ChoiceChip(
                                  visualDensity: VisualDensity.compact,
                                  side: BorderSide.none,
                                  shape: const StadiumBorder(),
                                  backgroundColor: tokens.secondaryFill,
                                  selectedColor: accent.withValues(alpha: 0.2),
                                  showCheckmark: false,
                                  label: Text(l10n.allSources),
                                  selected: _selectedSourceId == null,
                                  onSelected: (_) {
                                    _selectedSourceId = null;
                                    _folderPath = '';
                                    _showAllRecursive = false;
                                    _loadData();
                                  },
                                ),
                              ),
                              for (final s in _sources)
                                Padding(
                                  padding: const EdgeInsets.only(right: 6),
                                  child: InputChip(
                                    visualDensity: VisualDensity.compact,
                                    side: BorderSide.none,
                                    shape: const StadiumBorder(),
                                    backgroundColor: tokens.secondaryFill,
                                    selectedColor:
                                        accent.withValues(alpha: 0.2),
                                    showCheckmark: false,
                                    avatar: Icon(
                                      s.type == MediaSourceType.smb
                                          ? Icons.dns_outlined
                                          : Icons.folder_outlined,
                                      size: 15,
                                    ),
                                    label: Text(s.name),
                                    selected: _selectedSourceId == s.id,
                                    onSelected: (_) {
                                      _selectedSourceId = s.id;
                                      _folderPath = '';
                                      _showAllRecursive = false;
                                      _loadData();
                                    },
                                    onDeleted: () async {
                                      await showModalBottomSheet(
                                        context: context,
                                        builder: (ctx) => SafeArea(
                                          child: Column(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              ListTile(
                                                leading: const Icon(Icons.edit_outlined),
                                                title: const Text('编辑配置'),
                                                onTap: () {
                                                  Navigator.of(ctx).pop();
                                                  _editSource(s);
                                                },
                                              ),
                                              ListTile(
                                                leading: const Icon(Icons.refresh),
                                                title: const Text('重新扫描'),
                                                onTap: () {
                                                  Navigator.of(ctx).pop();
                                                  _scanSource(s);
                                                },
                                              ),
                                              ListTile(
                                                leading: const Icon(Icons.delete_outline,
                                                    color: Colors.red),
                                                title: const Text('删除媒体库',
                                                    style:
                                                        TextStyle(color: Colors.red)),
                                                onTap: () {
                                                  Navigator.of(ctx).pop();
                                                  _deleteSource(s);
                                                },
                                              ),
                                            ],
                                          ),
                                        ),
                                      );
                                    },
                                    deleteIcon:
                                        const Icon(Icons.more_vert, size: 15),
                                    deleteButtonTooltipMessage: '管理媒体库',
                                  ),
                                ),
                          ],
                        ),
                      SizedBox(
                        key: const Key('library_status_filter_row'),
                        height: 44,
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(12, 4, 8, 6),
                          child: Row(
                            children: [
                              Expanded(
                                child: SingleChildScrollView(
                                  scrollDirection: Axis.horizontal,
                                  child: Row(
                                    children: [
                                      _FilterPill(
                                        label: l10n.filterAll,
                                        selected: _filter == _LibraryFilter.all,
                                        onTap: () {
                                          _filter = _LibraryFilter.all;
                                          _loadData();
                                        },
                                      ),
                                      const SizedBox(width: 6),
                                      _FilterPill(
                                        label: l10n.filterFavorites,
                                        selected:
                                            _filter == _LibraryFilter.favorites,
                                        onTap: () {
                                          _filter = _LibraryFilter.favorites;
                                          _loadData();
                                        },
                                      ),
                                      const SizedBox(width: 6),
                                      _FilterPill(
                                        label: l10n.filterDisliked,
                                        selected:
                                            _filter == _LibraryFilter.disliked,
                                        onTap: () {
                                          _filter = _LibraryFilter.disliked;
                                          _loadData();
                                        },
                                      ),
                                      const SizedBox(width: 6),
                                      _FilterPill(
                                        label: l10n.filterTrash,
                                        selected:
                                            _filter == _LibraryFilter.trashed,
                                        onTap: () {
                                          _filter = _LibraryFilter.trashed;
                                          _loadData();
                                        },
                                      ),
                                      if (!kIsWeb &&
                                          defaultTargetPlatform ==
                                              TargetPlatform.windows)
                                        ...[
                                          const SizedBox(width: 6),
                                          Tooltip(
                                            message:
                                                '为所有本地视频后台生成预览图，关闭程序也会继续',
                                            child: FilledButton.tonalIcon(
                                              onPressed: _startBackgroundPreviews,
                                              icon: const Icon(
                                                Icons.play_circle_outline,
                                                size: 16,
                                              ),
                                              label: const Text('后台预览'),
                                              style: FilledButton.styleFrom(
                                                minimumSize:
                                                    const Size(0, 34),
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                  horizontal: 12,
                                                ),
                                                textStyle: const TextStyle(
                                                  fontSize: 12,
                                                  fontWeight: FontWeight.w600,
                                                ),
                                              ),
                                            ),
                                          ),
                                        ],
                                    ],
                                  ),
                                ),
                              ),
                              PopupMenuButton<LibrarySort>(
                                tooltip: '排序方式',
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(14),
                                ),
                                color: tokens.cardBackground,
                                initialValue: _sort,
                                onSelected: (val) {
                                  _sort = val;
                                  _loadData();
                                },
                                itemBuilder: (_) => const [
                                  PopupMenuItem(
                                    value: LibrarySort.coldLargeFirst,
                                    child: Text('冷门大文件优先'),
                                  ),
                                  PopupMenuItem(
                                    value: LibrarySort.sizeDesc,
                                    child: Text('体积从大到小'),
                                  ),
                                  PopupMenuItem(
                                    value: LibrarySort.playCountAsc,
                                    child: Text('播放次数从少到多'),
                                  ),
                                  PopupMenuItem(
                                    value: LibrarySort.playCountDesc,
                                    child: Text('最常看优先'),
                                  ),
                                  PopupMenuItem(
                                    value: LibrarySort.newestAdded,
                                    child: Text('最近更新'),
                                  ),
                                  PopupMenuItem(
                                    value: LibrarySort.nameAsc,
                                    child: Text('按名称 A-Z'),
                                  ),
                                ],
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 4,
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      const Icon(Icons.sort, size: 17),
                                      const SizedBox(width: 4),
                                      Text(
                                        _sortLabel(_sort),
                                        style: Theme.of(context)
                                            .textTheme
                                            .labelMedium,
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      if (hasTagsBar) _buildTagFilterRow(context, l10n, tokens),
                    ],
                  ),
                ),
              ),
              if (_loading)
                const SliverFillRemaining(
                  child: Center(child: CircularProgressIndicator()),
                )
              else if (_items.isEmpty)
                SliverFillRemaining(
                  child: Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.video_library_outlined, size: 52),
                        const SizedBox(height: 12),
                        Text(_emptyMessage()),
                      ],
                    ),
                  ),
                )
              else if (_folderMode) ...[
                _buildFolderBreadcrumb(context),
                _buildFolderActionRow(
                  context,
                  _foldersAt(_folderPath),
                  _visibleItems,
                ),
                if (!_showAllRecursive && _foldersAt(_folderPath).isNotEmpty)
                  _buildFolderGrid(context, cols, _foldersAt(_folderPath)),
                if (_visibleItems.isNotEmpty)
                  _buildVideoGrid(context, cols, _visibleItems),
              ] else
                _buildVideoGrid(context, cols, _items),
            ],
          );
        },
      ),
    );
  }
}

/// Decode percent-encoded names for display only. Old WebDAV indexes may
/// still contain %E6%9D%8F... paths; decoding at render time avoids needing a
/// full rescan just to read Chinese folder/video names.
String _decodeForDisplay(String value) {
  if (!value.contains('%')) return value;
  try {
    final decoded = Uri.decodeFull(value);
    return decoded.isEmpty ? value : decoded;
  } on FormatException {
    return value;
  }
}

class _FolderEntry {
  const _FolderEntry({
    required this.path,
    required this.name,
    required this.count,
  });

  final String path;
  final String name;
  final int count;
}

class _FolderCard extends StatelessWidget {
  const _FolderCard({
    super.key,
    required this.entry,
    required this.onTap,
    this.onLongPress,
    this.selectionMode = false,
    this.selected = false,
  });

  final _FolderEntry entry;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final bool selectionMode;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final tokens = AppThemeTokens.of(context);
    return Card(
      color: selected ? scheme.primaryContainer : tokens.cardBackground,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: selected
            ? BorderSide(color: scheme.primary, width: 2)
            : BorderSide.none,
      ),
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        child: Stack(
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.folder_rounded, size: 28, color: scheme.primary),
                  const SizedBox(height: 8),
                  Text(
                    _decodeForDisplay(entry.name),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: scheme.onSurface,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '${entry.count} 个视频',
                    style: TextStyle(
                      color: scheme.onSurface.withValues(alpha: 0.65),
                      fontSize: 11,
                    ),
                  ),
                ],
              ),
            ),
            if (selectionMode)
              Positioned(
                top: 6,
                right: 6,
                child: Icon(
                  selected ? Icons.check_circle : Icons.circle_outlined,
                  color: selected ? scheme.primary : scheme.onSurface.withValues(alpha: 0.45),
                  size: 20,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// 横向可滚动的标签行：内容溢出时两端显示半透明翻页箭头，
/// 点击箭头翻一屏，也可用鼠标滚轮/触摸横向拖动。
class _ScrollablePills extends StatefulWidget {
  const _ScrollablePills({required this.children});

  final List<Widget> children;

  @override
  State<_ScrollablePills> createState() => _ScrollablePillsState();
}

class _ScrollablePillsState extends State<_ScrollablePills> {
  final ScrollController _ctrl = ScrollController();
  bool _canBack = false;
  bool _canForward = false;

  @override
  void initState() {
    super.initState();
    _ctrl.addListener(_syncArrows);
    WidgetsBinding.instance.addPostFrameCallback((_) => _syncArrows());
  }

  @override
  void didUpdateWidget(covariant _ScrollablePills oldWidget) {
    super.didUpdateWidget(oldWidget);
    WidgetsBinding.instance.addPostFrameCallback((_) => _syncArrows());
  }

  void _syncArrows() {
    if (!_ctrl.hasClients) return;
    final pos = _ctrl.position;
    final back = pos.pixels > 1;
    final forward = pos.pixels < pos.maxScrollExtent - 1;
    if (back != _canBack || forward != _canForward) {
      setState(() {
        _canBack = back;
        _canForward = forward;
      });
    }
  }

  void _page(bool forward) {
    if (!_ctrl.hasClients) return;
    final width = context.size?.width ?? 300;
    final target = (_ctrl.offset + (forward ? width * 0.8 : -width * 0.8))
        .clamp(0.0, _ctrl.position.maxScrollExtent);
    _ctrl.animateTo(
      target,
      duration: const Duration(milliseconds: 260),
      curve: Curves.easeOut,
    );
  }

  @override
  void dispose() {
    _ctrl.removeListener(_syncArrows);
    _ctrl.dispose();
    super.dispose();
  }

  Widget _arrow(bool forward, Color bg) {
    return Positioned(
      top: 0,
      bottom: 0,
      left: forward ? null : 0,
      right: forward ? 0 : null,
      child: IgnorePointer(
        ignoring: false,
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              colors: forward
                  ? [bg.withValues(alpha: 0), bg]
                  : [bg, bg.withValues(alpha: 0)],
            ),
          ),
          child: Padding(
            padding: EdgeInsets.only(left: forward ? 0 : 4, right: forward ? 4 : 0),
            child: Align(
              alignment: forward ? Alignment.centerRight : Alignment.centerLeft,
              widthFactor: 1.6,
              child: Material(
                color: bg,
                shape: const CircleBorder(),
                child: IconButton(
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints.tightFor(width: 26, height: 26),
                  icon: Icon(
                    forward ? Icons.chevron_right : Icons.chevron_left,
                    size: 18,
                  ),
                  onPressed: () => _page(forward),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bg = Theme.of(context).colorScheme.surface;
    // 手机端直接触摸横滑即可，显示翻页箭头反而拥挤；仅桌面端显示。
    final desktop = !kIsWeb &&
        (defaultTargetPlatform == TargetPlatform.windows ||
            defaultTargetPlatform == TargetPlatform.macOS ||
            defaultTargetPlatform == TargetPlatform.linux);
    return SizedBox(
      height: 38,
      child: Stack(
        alignment: Alignment.center,
        children: [
          ListView(
            controller: _ctrl,
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            children: widget.children,
          ),
          if (desktop && _canBack) _arrow(false, bg),
          if (desktop && _canForward) _arrow(true, bg),
        ],
      ),
    );
  }
}

class _FilterPill extends StatelessWidget {
  const _FilterPill({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final tokens = AppThemeTokens.of(context);
    return InkWell(
      borderRadius: BorderRadius.circular(16),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
        decoration: BoxDecoration(
          color: selected
              ? scheme.primary.withValues(alpha: 0.18)
              : tokens.secondaryFill.withValues(alpha: 0.72),
          borderRadius: BorderRadius.circular(16),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
            color: selected ? scheme.primary : tokens.mutedText,
          ),
        ),
      ),
    );
  }
}

class _MediaCard extends ConsumerStatefulWidget {
  const _MediaCard({
    super.key,
    required this.item,
    required this.formattedSize,
    required this.resolveUri,
    required this.onTap,
    this.onLongPress,
    this.selectionMode = false,
    this.selected = false,
    this.onRestore,
  });

  final MediaItem item;
  final String formattedSize;
  final Future<Uri?> Function() resolveUri;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final bool selectionMode;
  final bool selected;
  final VoidCallback? onRestore;

  @override
  ConsumerState<_MediaCard> createState() => _MediaCardState();
}

class _MediaCardState extends ConsumerState<_MediaCard> {
  late final ThumbnailService _thumbnailService;
  String? _thumbPath;

  @override
  void initState() {
    super.initState();
    _thumbnailService = ref.read(thumbnailServiceProvider);
    _loadThumbnail();
  }

  @override
  void didUpdateWidget(covariant _MediaCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.item.id != widget.item.id) {
      _thumbPath = null;
      _loadThumbnail();
    }
  }

  @override
  void dispose() {
    _thumbnailService.cancelPending(widget.item.id);
    super.dispose();
  }

  Future<void> _loadThumbnail() async {
    final cached = await _thumbnailService.getCachedPath(widget.item.id);
    if (cached != null) {
      if (mounted) setState(() => _thumbPath = cached);
      return;
    }
    final generated = await _thumbnailService.requestThumbnail(
      widget.item,
      (_) => widget.resolveUri(),
    );
    if (generated != null && mounted) {
      setState(() => _thumbPath = generated);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isCold = widget.item.playCount == 0;
    final visibleTags = widget.item.tags.take(2).toList(growable: false);

    return Card(
      clipBehavior: Clip.antiAlias,
      shape: widget.selected
          ? RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: BorderSide(color: scheme.primary, width: 2),
            )
          : null,
      child: InkWell(
        onTap: widget.onTap,
        onLongPress: widget.onLongPress,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: Container(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      Colors.deepPurple.shade900,
                      Colors.blueGrey.shade900,
                    ],
                  ),
                ),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (_thumbPath != null)
                      buildLocalThumbnailImage(_thumbPath!, fit: BoxFit.cover)
                    else
                      const Center(
                        child: Icon(
                          Icons.play_circle_outline,
                          size: 40,
                          color: Colors.white54,
                        ),
                      ),
                    if (widget.selected)
                      ColoredBox(
                        color: scheme.primary.withValues(alpha: 0.18),
                      ),
                    Positioned(
                      top: 6,
                      left: 6,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: isCold
                              ? Colors.orange.withValues(alpha: 0.85)
                              : Colors.black54,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          '👁 ${widget.item.playCount} 次',
                          style: const TextStyle(
                            fontSize: 11,
                            color: Colors.white,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                    if (widget.item.isFavorite)
                      Positioned(
                        top: 6,
                        right: widget.selectionMode ? 34 : 6,
                        child: const Icon(
                          Icons.favorite,
                          size: 18,
                          color: Colors.pinkAccent,
                        ),
                      ),
                    if (widget.selectionMode)
                      Positioned(
                        top: 6,
                        right: 6,
                        child: Container(
                          decoration: BoxDecoration(
                            color: widget.selected
                                ? Colors.white
                                : Colors.black45,
                            shape: BoxShape.circle,
                          ),
                          child: Icon(
                            widget.selected
                                ? Icons.check_circle_rounded
                                : Icons.radio_button_unchecked_rounded,
                            size: 22,
                            color: widget.selected
                                ? scheme.primary
                                : Colors.white,
                          ),
                        ),
                      ),
                    Positioned(
                      bottom: 6,
                      right: 6,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.black54,
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          widget.formattedSize,
                          style: const TextStyle(
                            fontSize: 10,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _decodeForDisplay(widget.item.title),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  if (visibleTags.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        for (var i = 0; i < visibleTags.length; i++) ...[
                          if (i > 0) const SizedBox(width: 4),
                          Flexible(
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 5,
                                vertical: 1.5,
                              ),
                              decoration: BoxDecoration(
                                color: scheme.primary.withValues(alpha: 0.14),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                '#${visibleTags[i]}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w500,
                                  color: scheme.primary,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ],
                  if (widget.onRestore != null) ...[
                    const SizedBox(height: 4),
                    TextButton.icon(
                      onPressed: widget.onRestore,
                      icon: const Icon(Icons.restore, size: 16),
                      label: const Text('恢复'),
                      style: TextButton.styleFrom(
                        padding: EdgeInsets.zero,
                        visualDensity: VisualDensity.compact,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
