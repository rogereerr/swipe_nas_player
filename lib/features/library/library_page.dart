import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/layout/responsive_layout.dart';
import '../../core/models/media_item.dart';
import '../../core/models/source_config.dart';
import '../../core/providers/app_providers.dart';
import '../feed/feed_controller.dart';
import 'widgets/add_source_dialog.dart';
import 'widgets/cold_cleanup_sheet.dart';

enum _LibraryFilter { all, favorites, trashed }

/// Responsive waterfall media library with source management, AI tag search,
/// play-count badges, and the Cold Data Disk Cleanup Assistant.
class LibraryPage extends ConsumerStatefulWidget {
  const LibraryPage({super.key});

  @override
  ConsumerState<LibraryPage> createState() => _LibraryPageState();
}

class _LibraryPageState extends ConsumerState<LibraryPage> {
  List<SourceConfig> _sources = const [];
  List<MediaItem> _items = const [];
  String? _selectedSourceId;
  _LibraryFilter _filter = _LibraryFilter.all;
  LibrarySort _sort = LibrarySort.coldLargeFirst;
  String _searchQuery = '';
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadData());
  }

  Future<void> _loadData() async {
    setState(() => _loading = true);
    final repo = ref.read(mediaStatsRepositoryProvider);
    var sources = await repo.getSources();

    // Auto-seed demo source on Web preview when empty so Chrome preview works immediately.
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

    final items = await repo.queryLibrary(
      sourceId: _selectedSourceId,
      sort: _sort,
      favoritesOnly: _filter == _LibraryFilter.favorites,
      trashedOnly: _filter == _LibraryFilter.trashed,
      searchQuery: _searchQuery,
    );

    if (!mounted) return;
    setState(() {
      _sources = sources;
      _items = items;
      _loading = false;
    });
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
      await ref.read(mediaStatsRepositoryProvider).upsertDiscoveredItems(discovered);
      await ref.read(feedControllerProvider.notifier).reloadFromRepository();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('扫描完成：在「${config.name}」发现 ${discovered.length} 个视频')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('扫描失败：$e')),
        );
      }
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
          for (final item in selected) {
            final cfg = _sources.where((s) => s.id == item.sourceId).firstOrNull;
            var trashedUri = item.uri;
            if (cfg != null) {
              final src = await registry.getOrCreate(cfg);
              trashedUri = await src.moveToTrash(item);
            }
            await repo.setTrashed(
              itemId: item.id,
              isTrashed: true,
              trashedUri: trashedUri,
            );
          }
          await ref.read(feedControllerProvider.notifier).reloadFromRepository();
          await _loadData();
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
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('已清空 .swipe_trash，共释放 $totalRemoved 个文件')),
    );
  }

  Future<void> _restoreTrashedItem(MediaItem item) async {
    final repo = ref.read(mediaStatsRepositoryProvider);
    final cfg = _sources.where((s) => s.id == item.sourceId).firstOrNull;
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
  }

  void _openInFeed(int index) {
    if (_filter == _LibraryFilter.trashed) return;
    ref.read(feedControllerProvider.notifier).setQueue(_items, initialIndex: index);
    ref.read(navigationTabProvider.notifier).selectTab(0);
  }

  String _formatSize(int bytes) {
    if (bytes >= 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
    }
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  int _columnsForWidth(double width) {
    if (width >= ResponsiveLayout.desktopBreakpoint) return 5;
    if (width >= 800) return 4;
    if (width >= ResponsiveLayout.tabletBreakpoint) return 3;
    return 2;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('媒体库与 NAS 数据源'),
        actions: [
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
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text('本机媒体库扫描完成：发现 $count 个视频')),
                );
              }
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
      ),
      body: Column(
        children: [
          // Source chip selector
          if (_sources.isNotEmpty)
            SizedBox(
              height: 48,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                children: [
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      label: const Text('全部源'),
                      selected: _selectedSourceId == null,
                      onSelected: (_) {
                        _selectedSourceId = null;
                        _loadData();
                      },
                    ),
                  ),
                  for (final s in _sources)
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: InputChip(
                        avatar: Icon(
                          s.type == MediaSourceType.smb
                              ? Icons.dns_outlined
                              : Icons.folder_outlined,
                          size: 16,
                        ),
                        label: Text(s.name),
                        selected: _selectedSourceId == s.id,
                        onSelected: (_) {
                          _selectedSourceId = s.id;
                          _loadData();
                        },
                        onDeleted: () => _scanSource(s),
                        deleteIcon: const Icon(Icons.refresh, size: 16),
                        deleteButtonTooltipMessage: '重新扫描',
                      ),
                    ),
                ],
              ),
            ),
          // Search & filter bar
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 6, 12, 8),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                SizedBox(
                  width: 240,
                  child: TextField(
                    decoration: const InputDecoration(
                      isDense: true,
                      prefixIcon: Icon(Icons.search, size: 20),
                      hintText: '搜索片名或 AI 标签...',
                      border: OutlineInputBorder(),
                    ),
                    onChanged: (v) {
                      _searchQuery = v;
                      _loadData();
                    },
                  ),
                ),
                SegmentedButton<_LibraryFilter>(
                  segments: const [
                    ButtonSegment(value: _LibraryFilter.all, label: Text('全部')),
                    ButtonSegment(
                      value: _LibraryFilter.favorites,
                      label: Text('收藏'),
                    ),
                    ButtonSegment(
                      value: _LibraryFilter.trashed,
                      label: Text('待清理箱'),
                    ),
                  ],
                  selected: {_filter},
                  onSelectionChanged: (sel) {
                    _filter = sel.first;
                    _loadData();
                  },
                ),
                DropdownButton<LibrarySort>(
                  value: _sort,
                  items: const [
                    DropdownMenuItem(
                      value: LibrarySort.coldLargeFirst,
                      child: Text('冷门大文件优先'),
                    ),
                    DropdownMenuItem(
                      value: LibrarySort.sizeDesc,
                      child: Text('体积从大到小'),
                    ),
                    DropdownMenuItem(
                      value: LibrarySort.playCountAsc,
                      child: Text('播放次数从少到多'),
                    ),
                    DropdownMenuItem(
                      value: LibrarySort.playCountDesc,
                      child: Text('最常看优先'),
                    ),
                    DropdownMenuItem(
                      value: LibrarySort.newestAdded,
                      child: Text('最近更新'),
                    ),
                    DropdownMenuItem(
                      value: LibrarySort.nameAsc,
                      child: Text('按名称 A-Z'),
                    ),
                  ],
                  onChanged: (val) {
                    if (val == null) return;
                    _sort = val;
                    _loadData();
                  },
                ),
              ],
            ),
          ),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : _items.isEmpty
                    ? Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.video_library_outlined, size: 52),
                            const SizedBox(height: 12),
                            Text(
                              _filter == _LibraryFilter.trashed
                                  ? '待清理箱（.swipe_trash）为空'
                                  : '暂无视频，点击右上角 + 添加本地文件夹或 SMB 共享',
                            ),
                          ],
                        ),
                      )
                    : LayoutBuilder(
                        builder: (context, constraints) {
                          final cols = _columnsForWidth(constraints.maxWidth);
                          return GridView.builder(
                            padding: const EdgeInsets.all(12),
                            gridDelegate:
                                SliverGridDelegateWithFixedCrossAxisCount(
                              crossAxisCount: cols,
                              crossAxisSpacing: 10,
                              mainAxisSpacing: 10,
                              childAspectRatio: 0.72,
                            ),
                            itemCount: _items.length,
                            itemBuilder: (context, index) {
                              final item = _items[index];
                              return _MediaCard(
                                item: item,
                                formattedSize: _formatSize(item.sizeBytes),
                                onTap: () => _openInFeed(index),
                                onRestore: item.isTrashed
                                    ? () => _restoreTrashedItem(item)
                                    : null,
                              );
                            },
                          );
                        },
                      ),
          ),
        ],
      ),
    );
  }
}

class _MediaCard extends StatelessWidget {
  const _MediaCard({
    required this.item,
    required this.formattedSize,
    required this.onTap,
    this.onRestore,
  });

  final MediaItem item;
  final String formattedSize;
  final VoidCallback onTap;
  final VoidCallback? onRestore;

  @override
  Widget build(BuildContext context) {
    final isCold = item.playCount == 0;
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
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
                  children: [
                    const Center(
                      child: Icon(
                        Icons.play_circle_outline,
                        size: 40,
                        color: Colors.white54,
                      ),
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
                          '👁 ${item.playCount} 次',
                          style: const TextStyle(
                            fontSize: 11,
                            color: Colors.white,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                    if (item.isFavorite)
                      const Positioned(
                        top: 6,
                        right: 6,
                        child: Icon(
                          Icons.favorite,
                          size: 18,
                          color: Colors.pinkAccent,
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
                          formattedSize,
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
                    item.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  if (onRestore != null) ...[
                    const SizedBox(height: 4),
                    TextButton.icon(
                      onPressed: onRestore,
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
