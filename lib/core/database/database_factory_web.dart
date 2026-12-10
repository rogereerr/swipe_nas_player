import '../storage/in_memory_media_stats_repository.dart';
import '../storage/media_stats_repository.dart';

/// Creates the Web preview [MediaStatsRepository] without requiring WASM SQLite.
MediaStatsRepository createDefaultMediaStatsRepository() {
  return InMemoryMediaStatsRepository();
}
