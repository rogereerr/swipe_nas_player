import 'package:flutter/material.dart';

import '../../../core/l10n/app_localizations.dart';

/// Opens a modal bottom sheet allowing the user to add, remove, or toggle
/// library tags on a video item. Returns the updated deduplicated tag list on
/// save, or `null` if dismissed.
Future<List<String>?> showTagEditorSheet({
  required BuildContext context,
  required List<String> initialTags,
  required List<String> allKnownTags,
  required String videoTitle,
}) {
  return showModalBottomSheet<List<String>>(
    context: context,
    backgroundColor: Colors.transparent,
    isScrollControlled: true,
    builder: (sheetContext) => _TagEditorSheetContent(
      initialTags: initialTags,
      allKnownTags: allKnownTags,
      videoTitle: videoTitle,
    ),
  );
}

class _TagEditorSheetContent extends StatefulWidget {
  const _TagEditorSheetContent({
    required this.initialTags,
    required this.allKnownTags,
    required this.videoTitle,
  });

  final List<String> initialTags;
  final List<String> allKnownTags;
  final String videoTitle;

  @override
  State<_TagEditorSheetContent> createState() => _TagEditorSheetContentState();
}

class _TagEditorSheetContentState extends State<_TagEditorSheetContent> {
  late final TextEditingController _inputController;
  late final FocusNode _inputFocusNode;
  late final List<String> _activeTags;

  @override
  void initState() {
    super.initState();
    _inputController = TextEditingController();
    _inputFocusNode = FocusNode();
    _activeTags = _deduplicate(widget.initialTags);
  }

  @override
  void dispose() {
    _inputController.dispose();
    _inputFocusNode.dispose();
    super.dispose();
  }

  List<String> _parseRawInput(String raw) {
    return raw
        .split(RegExp(r'[\s,，]+'))
        .map((token) => token.trim().replaceFirst(RegExp(r'^#+'), '').trim())
        .where((token) => token.isNotEmpty)
        .toList(growable: false);
  }

  List<String> _deduplicate(Iterable<String> source) {
    final seen = <String>{};
    final result = <String>[];
    for (final raw in source) {
      final clean = raw.trim().replaceFirst(RegExp(r'^#+'), '').trim();
      if (clean.isEmpty) continue;
      final key = clean.toLowerCase();
      if (seen.add(key)) {
        result.add(clean);
      }
    }
    return result;
  }

  bool _containsTag(String tag) {
    final target = tag.toLowerCase();
    return _activeTags.any((existing) => existing.toLowerCase() == target);
  }

  void _addFromInput() {
    final parsed = _parseRawInput(_inputController.text);
    if (parsed.isEmpty) {
      _inputController.clear();
      return;
    }
    setState(() {
      for (final tag in parsed) {
        if (!_containsTag(tag)) {
          _activeTags.add(tag);
        }
      }
      _inputController.clear();
    });
  }

  void _removeTag(String tag) {
    final target = tag.toLowerCase();
    setState(() {
      _activeTags.removeWhere((existing) => existing.toLowerCase() == target);
    });
  }

  void _toggleKnownTag(String tag) {
    final clean = tag.trim().replaceFirst(RegExp(r'^#+'), '').trim();
    if (clean.isEmpty) return;
    if (_containsTag(clean)) {
      _removeTag(clean);
    } else {
      setState(() {
        _activeTags.add(clean);
      });
    }
  }

  void _handleSave() {
    // Include any pending text typed into the field before tapping Save.
    final pending = _parseRawInput(_inputController.text);
    final merged = _deduplicate([..._activeTags, ...pending]);
    Navigator.of(context).pop<List<String>>(List<String>.unmodifiable(merged));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final l10n = AppLocalizations.of(context);

    final sheetBg = isDark ? const Color(0xFF1A1A1D) : colorScheme.surface;
    final cardBg = isDark
        ? const Color(0xFF28282D)
        : colorScheme.surfaceContainerHighest;
    final primaryText = isDark ? Colors.white : colorScheme.onSurface;
    final secondaryText =
        isDark ? Colors.white60 : colorScheme.onSurfaceVariant;
    final accent = isDark ? const Color(0xFF00D1C1) : colorScheme.primary;
    final accentLabel = isDark ? const Color(0xFF00E5D4) : colorScheme.primary;

    final viewInsetsBottom = MediaQuery.viewInsetsOf(context).bottom;
    final viewPaddingBottom = MediaQuery.viewPaddingOf(context).bottom;
    final bottomPadding =
        viewInsetsBottom > 0 ? viewInsetsBottom + 14.0 : viewPaddingBottom + 16.0;
    final maxHeight = MediaQuery.sizeOf(context).height * 0.85;

    final knownTags = _deduplicate(widget.allKnownTags);

    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxHeight),
      child: Container(
        decoration: BoxDecoration(
          color: sheetBg,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
        ),
        padding: EdgeInsets.fromLTRB(16, 10, 16, bottomPadding),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Drag handle
              Center(
                child: Container(
                  width: 38,
                  height: 4,
                  margin: const EdgeInsets.only(bottom: 12),
                  decoration: BoxDecoration(
                    color: isDark ? Colors.white24 : colorScheme.outlineVariant,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              // Header
              Row(
                children: [
                  Icon(Icons.label_outline_rounded, color: accentLabel, size: 22),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          l10n.manageTags,
                          style: TextStyle(
                            color: primaryText,
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        if (widget.videoTitle.trim().isNotEmpty)
                          Text(
                            widget.videoTitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: secondaryText,
                              fontSize: 12,
                            ),
                          ),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: Icon(Icons.close_rounded, color: secondaryText),
                    onPressed: () => Navigator.of(context).pop(),
                    visualDensity: VisualDensity.compact,
                  ),
                ],
              ),
              const SizedBox(height: 12),
              // Input field + Add button
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      key: const Key('tag_editor_input'),
                      controller: _inputController,
                      focusNode: _inputFocusNode,
                      textInputAction: TextInputAction.done,
                      onSubmitted: (_) => _addFromInput(),
                      style: TextStyle(color: primaryText, fontSize: 14),
                      decoration: InputDecoration(
                        hintText: l10n.tagInputHint,
                        hintStyle: TextStyle(color: secondaryText, fontSize: 13),
                        filled: true,
                        fillColor: cardBg,
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 12,
                        ),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: BorderSide.none,
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: BorderSide(color: accent, width: 1.2),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    key: const Key('tag_editor_add_button'),
                    style: FilledButton.styleFrom(
                      backgroundColor: accent,
                      foregroundColor:
                          isDark ? const Color(0xFF0A1414) : colorScheme.onPrimary,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 12,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    onPressed: _addFromInput,
                    child: Text(
                      l10n.addTagButton,
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                  ),
                ],
              ),
              // Active tags section
              if (_activeTags.isNotEmpty) ...[
                const SizedBox(height: 14),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final tag in _activeTags)
                      InputChip(
                        label: Text(
                          '#$tag',
                          style: TextStyle(
                            color: accentLabel,
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        backgroundColor: accent.withValues(alpha: 0.16),
                        side: BorderSide(color: accent.withValues(alpha: 0.6)),
                        deleteIcon: Icon(
                          Icons.close_rounded,
                          size: 16,
                          color: accentLabel,
                        ),
                        onDeleted: () => _removeTag(tag),
                        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        visualDensity: VisualDensity.compact,
                      ),
                  ],
                ),
              ],
              // Existing library tags section
              if (knownTags.isNotEmpty) ...[
                const SizedBox(height: 16),
                Text(
                  l10n.existingTagsTitle,
                  style: TextStyle(
                    color: secondaryText,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 8),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 170),
                  child: SingleChildScrollView(
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final tag in knownTags)
                          FilterChip(
                            label: Text(
                              '#$tag',
                              style: TextStyle(
                                color: _containsTag(tag)
                                    ? accentLabel
                                    : (isDark
                                        ? Colors.white70
                                        : colorScheme.onSurface),
                                fontSize: 13,
                                fontWeight: _containsTag(tag)
                                    ? FontWeight.w600
                                    : FontWeight.w500,
                              ),
                            ),
                            selected: _containsTag(tag),
                            showCheckmark: false,
                            backgroundColor: cardBg,
                            selectedColor: accent.withValues(alpha: 0.2),
                            side: BorderSide(
                              color: _containsTag(tag)
                                  ? accent
                                  : (isDark
                                      ? Colors.white12
                                      : colorScheme.outlineVariant),
                            ),
                            onSelected: (_) => _toggleKnownTag(tag),
                            materialTapTargetSize:
                                MaterialTapTargetSize.shrinkWrap,
                            visualDensity: VisualDensity.compact,
                          ),
                      ],
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 18),
              // Save button
              FilledButton(
                key: const Key('tag_editor_save_button'),
                style: FilledButton.styleFrom(
                  backgroundColor: accent,
                  foregroundColor:
                      isDark ? const Color(0xFF0A1414) : colorScheme.onPrimary,
                  padding: const EdgeInsets.symmetric(vertical: 13),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
                onPressed: _handleSave,
                child: Text(
                  l10n.saveButton,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
