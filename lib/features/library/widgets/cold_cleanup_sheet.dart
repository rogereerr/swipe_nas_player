import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/models/media_item.dart';

/// Bottom sheet / dialog for identifying cold (0-play or stale) large videos,
/// batch-moving them into `.swipe_trash`, or exporting a transcode list for
/// HandBrake / FFmpeg H.265 compression.
class ColdCleanupSheet extends StatefulWidget {
  const ColdCleanupSheet({
    super.key,
    required this.coldItems,
    required this.onMoveSelectedToTrash,
    required this.onEmptyAllTrash,
  });

  final List<MediaItem> coldItems;
  final Future<void> Function(List<MediaItem> selected) onMoveSelectedToTrash;
  final Future<void> Function() onEmptyAllTrash;

  @override
  State<ColdCleanupSheet> createState() => _ColdCleanupSheetState();
}

class _ColdCleanupSheetState extends State<ColdCleanupSheet> {
  final Set<String> _selectedIds = {};
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    for (final item in widget.coldItems) {
      _selectedIds.add(item.id);
    }
  }

  List<MediaItem> get _selectedItems => widget.coldItems
      .where((e) => _selectedIds.contains(e.id))
      .toList(growable: false);

  int get _selectedTotalBytes =>
      _selectedItems.fold<int>(0, (sum, e) => sum + e.sizeBytes);

  String _formatSize(int bytes) {
    if (bytes >= 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
    }
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  Future<void> _exportTranscodeList() async {
    final lines = _selectedItems
        .map((e) => '${e.relativePath}  # ${_formatSize(e.sizeBytes)} | 播放${e.playCount}次')
        .join('\n');
    await Clipboard.setData(ClipboardData(text: lines));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('已复制 ${_selectedItems.length} 条待 H.265 压缩文件路径到剪贴板'),
      ),
    );
  }

  Future<void> _moveSelected() async {
    if (_selectedItems.isEmpty || _busy) return;
    setState(() => _busy = true);
    try {
      await widget.onMoveSelectedToTrash(_selectedItems);
      if (mounted) Navigator.of(context).pop(true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Icon(Icons.cleaning_services_outlined),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text(
                    '硬盘瘦身助手（冷门大文件）',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
                  ),
                ),
                TextButton.icon(
                  onPressed: _busy ? null : widget.onEmptyAllTrash,
                  icon: const Icon(Icons.delete_forever_outlined),
                  label: const Text('清空待清理箱'),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              '已勾选 ${_selectedItems.length} / ${widget.coldItems.length} 个冷门视频，预计可释放或压缩 ${_formatSize(_selectedTotalBytes)}',
              style: Theme.of(context).textTheme.bodyMedium,
            ),
            const SizedBox(height: 12),
            if (widget.coldItems.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 32),
                child: Center(child: Text('暂无长期吃灰的大体积视频，硬盘很健康！')),
              )
            else
              Flexible(
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: widget.coldItems.length,
                  itemBuilder: (context, index) {
                    final item = widget.coldItems[index];
                    final checked = _selectedIds.contains(item.id);
                    return CheckboxListTile(
                      value: checked,
                      onChanged: (v) {
                        setState(() {
                          if (v == true) {
                            _selectedIds.add(item.id);
                          } else {
                            _selectedIds.remove(item.id);
                          }
                        });
                      },
                      title: Text(
                        item.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Text(
                        '${_formatSize(item.sizeBytes)} · 播放 ${item.playCount} 次 · ${item.sourceType.name.toUpperCase()}',
                      ),
                    );
                  },
                ),
              ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed:
                        _selectedItems.isEmpty || _busy ? null : _exportTranscodeList,
                    icon: const Icon(Icons.copy_all),
                    label: const Text('导出待压缩清单'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: FilledButton.icon(
                    onPressed: _selectedItems.isEmpty || _busy ? null : _moveSelected,
                    icon: const Icon(Icons.delete_outline),
                    label: Text(_busy ? '处理中...' : '移入 .swipe_trash'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
