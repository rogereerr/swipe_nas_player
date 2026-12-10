import '../models/media_item.dart';
import '../models/source_config.dart';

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

  /// Updates trash state and optional updated URI for [itemId].
  Future<void> setTrashed({
    required String itemId,
    required bool isTrashed,
    String? trashedUri,
  });

  /// Updates Phase 2 local-AI summary and tags for [itemId].
  Future<void> updateAiMetadata({
    required String itemId,
    required String summary,
    required List<String> tags,
  });

  /// Permanently removes a media item record from local DB.
  Future<void> removeItem(String itemId);

  /// Queries media items with source, favorite, trash, search, and sort filters.
  Future<List<MediaItem>> queryLibrary({
    String? sourceId,
    LibrarySort sort = LibrarySort.newestAdded,
    bool favoritesOnly = false,
    bool trashedOnly = false,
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
