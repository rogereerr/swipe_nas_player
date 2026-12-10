import '../models/media_item.dart';
import '../models/source_config.dart';

/// Sanitizes user- or AI-provided tags: trims whitespace, strips leading `#`,
/// drops empty entries, and deduplicates case-insensitively while preserving
/// first-seen order and casing.
List<String> sanitizeMediaTags(Iterable<String> rawTags) {
  final seen = <String>{};
  final result = <String>[];
  for (final raw in rawTags) {
    var cleaned = raw.trim();
    while (cleaned.startsWith('#')) {
      cleaned = cleaned.substring(1).trim();
    }
    if (cleaned.isEmpty) continue;
    if (seen.add(cleaned.toLowerCase())) {
      result.add(cleaned);
    }
  }
  return List<String>.unmodifiable(result);
}

/// Local persistence contract for media sources, playback statistics,
/// favorites, `.swipe_trash` status, AI tags, and cold-data cleanup queries.
abstract interface class MediaStatsRepository {
  /// Inserts or updates a configured source metadata record.
  Future<void> upsertSource(SourceConfig config);

  /// Lists all configured sources.
  Future<List<SourceConfig>> getSources();

  /// Removes a source and its indexed media records.
  Future<void> deleteSource(String sourceId);

  /// Incrementally upserts discovered items while preserving existing
  /// [MediaItem.playCount], [MediaItem.lastPlayedAt], [MediaItem.completionRate],
  /// [MediaItem.isFavorite], [MediaItem.aiSummary], and [MediaItem.tags].
  Future<void> upsertDiscoveredItems(List<MediaItem> items);

  /// Records a playback event and updates position and maximum completion rate.
  Future<void> recordPlayback({
    required String itemId,
    required int positionMs,
    required double completionRate,
    bool incrementPlayCount = true,
  });

  /// Updates the favorite state for [itemId].
  Future<void> setFavorite({
    required String itemId,
    required bool isFavorite,
  });

  /// Updates the disliked ("not interested") state for [itemId].
  Future<void> setDisliked({
    required String itemId,
    required bool isDisliked,
  });

  /// Updates trash state and optional updated URI for [itemId].
  Future<void> setTrashed({
    required String itemId,
    required bool isTrashed,
    String? trashedUri,
  });

  /// Updates tags for [itemId] without modifying its existing AI summary.
  Future<void> updateTags({
    required String itemId,
    required List<String> tags,
  });

  /// Collects all non-empty tags from non-trashed items (optionally filtered
  /// by [sourceId]), deduplicated and sorted alphabetically.
  Future<List<String>> getAllTags({String? sourceId});

  /// Updates Phase 2 local-AI summary and tags for [itemId].
  Future<void> updateAiMetadata({
    required String itemId,
    required String summary,
    required List<String> tags,
  });

  /// Permanently removes a media item record from local DB.
  Future<void> removeItem(String itemId);

  /// Queries media items with source, favorite, trash, disliked, tag, search,
  /// and sort filters.
  Future<List<MediaItem>> queryLibrary({
    String? sourceId,
    LibrarySort sort = LibrarySort.newestAdded,
    bool favoritesOnly = false,
    bool trashedOnly = false,
    bool dislikedOnly = false,
    bool excludeDisliked = false,
    List<String> filterTags = const [],
    TagMatchMode tagMatchMode = TagMatchMode.any,
    String? searchQuery,
  });

  /// Returns items considered "cold" (e.g., `playCount <= maxPlayCount` or
  /// unplayed since [cutoff]) sorted by largest [MediaItem.sizeBytes] first.
  Future<List<MediaItem>> findColdItems({
    required DateTime cutoff,
    int maxPlayCount = 0,
    int minSizeBytes = 0,
  });
}
