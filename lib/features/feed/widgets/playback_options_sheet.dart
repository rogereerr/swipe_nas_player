import 'package:flutter/material.dart';

import '../../../core/l10n/app_localizations.dart';
import '../feed_controller.dart';

/// Standard discrete playback speed presets shown in the long-press menu.
const kPlaybackSpeedOptions = <double>[0.75, 1.0, 1.25, 1.5, 2.0, 3.0];

/// Opens the TikTok-style dark bottom sheet with playback configuration,
/// audio-only mode, clear-screen toggle, system cast trigger, and cleanup.
Future<void> showPlaybackOptionsSheet({
  required BuildContext context,
  required double currentRate,
  required ValueChanged<double> onSelectRate,
  required FeedPlaybackMode currentMode,
  required ValueChanged<FeedPlaybackMode> onSelectMode,
  required bool isAudioOnly,
  required ValueChanged<bool> onToggleAudioOnly,
  required bool isClearScreen,
  required ValueChanged<bool> onToggleClearScreen,
  required bool isAutoPlayNext,
  required ValueChanged<bool> onToggleAutoPlayNext,
  required VoidCallback onCastTap,
  required VoidCallback onDeleteTap,
  required bool isDisliked,
  required VoidCallback onToggleDislikeTap,
  required List<String> currentTags,
  required VoidCallback onEditTagsTap,
}) {
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: Colors.transparent,
    isScrollControlled: true,
    builder: (sheetContext) {
      var selectedRate = currentRate;
      var selectedMode = currentMode;
      var audioOnly = isAudioOnly;
      var clearScreen = isClearScreen;
      var autoPlay = isAutoPlayNext;

      return StatefulBuilder(
        builder: (context, setModalState) {
          final bottomInset = MediaQuery.viewPaddingOf(context).bottom;
          final l10n = AppLocalizations.of(context);
          final tagsPreview = currentTags.isEmpty
              ? null
              : currentTags.length <= 2
                  ? currentTags.map((t) => '#$t').join(' ')
                  : '${currentTags.take(2).map((t) => '#$t').join(' ')} +${currentTags.length - 2}';
          return Container(
            decoration: const BoxDecoration(
              color: Color(0xFF1A1A1D),
              borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
            ),
            padding: EdgeInsets.fromLTRB(16, 10, 16, 16 + bottomInset),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // Drag handle
                  Container(
                    width: 38,
                    height: 4,
                    margin: const EdgeInsets.only(bottom: 14),
                    decoration: BoxDecoration(
                      color: Colors.white24,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  // Top quick action card: not interested, tags, delete / trash
                  Material(
                    color: const Color(0xFF28282D),
                    borderRadius: BorderRadius.circular(14),
                    clipBehavior: Clip.antiAlias,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _SheetActionRow(
                          icon: Icons.heart_broken_outlined,
                          title: isDisliked
                              ? l10n.undoNotInterested
                              : l10n.notInterested,
                          highlighted: isDisliked,
                          onTap: () {
                            Navigator.of(sheetContext).pop();
                            onToggleDislikeTap();
                          },
                        ),
                        const Divider(height: 1, color: Colors.white12),
                        _SheetActionRow(
                          icon: Icons.label_outline_rounded,
                          title: l10n.manageTags,
                          trailingText: tagsPreview,
                          onTap: () {
                            Navigator.of(sheetContext).pop();
                            onEditTagsTap();
                          },
                        ),
                        const Divider(height: 1, color: Colors.white12),
                        _SheetActionRow(
                          icon: Icons.delete_outline_rounded,
                          iconColor: Colors.orangeAccent,
                          title: l10n.cleanupToTrash,
                          onTap: () {
                            Navigator.of(sheetContext).pop();
                            onDeleteTap();
                          },
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  // Main settings card
                  Container(
                    decoration: BoxDecoration(
                      color: const Color(0xFF28282D),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        // Speed selector row
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Row(
                                children: [
                                  Icon(
                                    Icons.fast_forward_rounded,
                                    color: Colors.white,
                                    size: 20,
                                  ),
                                  SizedBox(width: 10),
                                  Text(
                                    '倍速',
                                    style: TextStyle(
                                      color: Colors.white,
                                      fontSize: 15,
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 10),
                              SingleChildScrollView(
                                scrollDirection: Axis.horizontal,
                                child: Row(
                                  children: [
                                    for (final rate in kPlaybackSpeedOptions)
                                      Padding(
                                        padding: const EdgeInsets.only(right: 8),
                                        child: _SheetOptionPill(
                                          label: '${rate}x',
                                          selected:
                                              (selectedRate - rate).abs() <
                                                  0.05,
                                          onTap: () {
                                            setModalState(
                                              () => selectedRate = rate,
                                            );
                                            onSelectRate(rate);
                                          },
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                        const Divider(height: 1, color: Colors.white12),
                        // Playback mode selector row
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Row(
                                children: [
                                  Icon(
                                    Icons.repeat_rounded,
                                    color: Colors.white,
                                    size: 20,
                                  ),
                                  SizedBox(width: 10),
                                  Text(
                                    '播放顺序',
                                    style: TextStyle(
                                      color: Colors.white,
                                      fontSize: 15,
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 10),
                              Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                children: [
                                  for (final mode in FeedPlaybackMode.values)
                                    _SheetOptionPill(
                                      label: mode.label,
                                      selected: selectedMode == mode,
                                      onTap: () {
                                        setModalState(
                                          () => selectedMode = mode,
                                        );
                                        onSelectMode(mode);
                                      },
                                    ),
                                ],
                              ),
                            ],
                          ),
                        ),
                        const Divider(height: 1, color: Colors.white12),
                        // Auto-play next video toggle
                        _SheetSwitchRow(
                          icon: Icons.skip_next_rounded,
                          title: l10n.autoPlayNext,
                          subtitle: l10n.autoPlayNextHint,
                          value: autoPlay,
                          onChanged: (v) {
                            setModalState(() => autoPlay = v);
                            onToggleAutoPlayNext(v);
                          },
                        ),
                        const Divider(height: 1, color: Colors.white12),
                        // System wireless cast
                        _SheetActionRow(
                          icon: Icons.cast_rounded,
                          title: '投屏',
                          trailingText: '无线投屏设置',
                          onTap: () {
                            Navigator.of(sheetContext).pop();
                            onCastTap();
                          },
                        ),
                        const Divider(height: 1, color: Colors.white12),
                        // Audio-only background mode
                        _SheetActionRow(
                          icon: Icons.headphones_rounded,
                          title: '听视频',
                          trailingText: audioOnly ? '已开启 (点击关闭)' : '省电熄屏/后台听音',
                          highlighted: audioOnly,
                          onTap: () {
                            final next = !audioOnly;
                            setModalState(() => audioOnly = next);
                            Navigator.of(sheetContext).pop();
                            onToggleAudioOnly(next);
                          },
                        ),
                        const Divider(height: 1, color: Colors.white12),
                        // Clear screen mode
                        _SheetActionRow(
                          icon: Icons.crop_free_rounded,
                          title: '清屏播放',
                          trailingText: clearScreen ? '退出清屏' : '隐藏按钮与文字',
                          highlighted: clearScreen,
                          onTap: () {
                            final next = !clearScreen;
                            setModalState(() => clearScreen = next);
                            Navigator.of(sheetContext).pop();
                            onToggleClearScreen(next);
                          },
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      );
    },
  );
}

class _SheetSwitchRow extends StatelessWidget {
  const _SheetSwitchRow({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: () => onChanged(!value),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 10, 8),
        child: Row(
          children: [
            Icon(
              icon,
              color: value ? const Color(0xFF00E5D4) : Colors.white,
              size: 21,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 15,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: const TextStyle(color: Colors.white54, fontSize: 12),
                  ),
                ],
              ),
            ),
            Switch(
              value: value,
              activeThumbColor: Colors.white,
              activeTrackColor: const Color(0xFF00C2B3),
              onChanged: onChanged,
            ),
          ],
        ),
      ),
    );
  }
}

class _SheetOptionPill extends StatelessWidget {
  const _SheetOptionPill({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(18),
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: selected
              ? const Color(0xFF00D1C1).withValues(alpha: 0.2)
              : Colors.white.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: selected ? const Color(0xFF00D1C1) : Colors.transparent,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: selected ? const Color(0xFF00E5D4) : Colors.white70,
            fontSize: 13,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
          ),
        ),
      ),
    );
  }
}

class _SheetActionRow extends StatelessWidget {
  const _SheetActionRow({
    required this.icon,
    required this.title,
    this.iconColor,
    this.trailingText,
    this.highlighted = false,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final Color? iconColor;
  final String? trailingText;
  final bool highlighted;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final accent = highlighted ? const Color(0xFF00E5D4) : Colors.white;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        child: Row(
          children: [
            Icon(icon, color: iconColor ?? accent, size: 21),
            const SizedBox(width: 12),
            Text(
              title,
              style: TextStyle(
                color: accent,
                fontSize: 15,
                fontWeight: FontWeight.w500,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: trailingText != null
                  ? Text(
                      trailingText!,
                      textAlign: TextAlign.end,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: highlighted
                            ? const Color(0xFF00E5D4)
                            : Colors.white54,
                        fontSize: 12,
                      ),
                    )
                  : const SizedBox.shrink(),
            ),
            const SizedBox(width: 4),
            const Icon(
              Icons.chevron_right_rounded,
              color: Colors.white38,
              size: 20,
            ),
          ],
        ),
      ),
    );
  }
}
