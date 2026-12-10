import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:swipe_nas_player/core/database/app_database.dart';
import 'package:swipe_nas_player/core/models/media_item.dart';
import 'package:swipe_nas_player/core/models/source_config.dart';

void main() {
  late AppDatabase db;
  late DriftMediaStatsRepository repo;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    repo = DriftMediaStatsRepository(db);
  });

  tearDown(() async {
    await db.close();
  });

  test('incremental upsert preserves playCount, favorites, and AI tags', () async {
    await repo.upsertSource(
      const SourceConfig(
        id: 'src_1',
        name: 'NAS Share',
        type: MediaSourceType.smb,
        host: '192.168.1.10',
        shareName: 'videos',
        rootPath: '',
      ),
    );

    final initial = MediaItem(
      id: 'item_a',
      sourceId: 'src_1',
      sourceType: MediaSourceType.smb,
      relativePath: 'a.mp4',
      title: 'Clip A',
      uri: '/videos/a.mp4',
      sizeBytes: 500 * 1024 * 1024,
    );

    await repo.upsertDiscoveredItems([initial]);
    await repo.recordPlayback(
      itemId: 'item_a',
      positionMs: 12000,
      completionRate: 0.75,
    );
    await repo.setFavorite(itemId: 'item_a', isFavorite: true);
    await repo.updateAiMetadata(
      itemId: 'item_a',
      summary: '海边日落航拍',
      tags: const ['日落', '航拍'],
    );

    // Re-scan same file with updated size; stats & AI tags must stay intact.
    await repo.upsertDiscoveredItems([
      initial.copyWith(sizeBytes: 510 * 1024 * 1024),
    ]);

    final found = await repo.queryLibrary(searchQuery: '航拍');
    expect(found, hasLength(1));
    expect(found.first.playCount, 1);
    expect(found.first.isFavorite, isTrue);
    expect(found.first.completionRate, closeTo(0.75, 0.001));
    expect(found.first.sizeBytes, 510 * 1024 * 1024);
    expect(found.first.tags, containsAll(['日落', '航拍']));
  });

  test('trash filter and cold large file query sort largest first', () async {
    await repo.upsertDiscoveredItems([
      const MediaItem(
        id: 'small_cold',
        sourceId: 's1',
        sourceType: MediaSourceType.local,
        relativePath: 'small.mp4',
        title: 'Small Cold',
        uri: '/small.mp4',
        sizeBytes: 100,
      ),
      const MediaItem(
        id: 'huge_cold',
        sourceId: 's1',
        sourceType: MediaSourceType.local,
        relativePath: 'huge.mkv',
        title: 'Huge Cold',
        uri: '/huge.mkv',
        sizeBytes: 9000,
      ),
      const MediaItem(
        id: 'hot_watched',
        sourceId: 's1',
        sourceType: MediaSourceType.local,
        relativePath: 'hot.mp4',
        title: 'Hot Watched',
        uri: '/hot.mp4',
        sizeBytes: 5000,
      ),
    ]);

    await repo.recordPlayback(
      itemId: 'hot_watched',
      positionMs: 5000,
      completionRate: 0.9,
    );

    final cold = await repo.findColdItems(
      cutoff: DateTime.now().subtract(const Duration(days: 30)),
      maxPlayCount: 0,
    );
    expect(cold.map((e) => e.id).toList(), ['huge_cold', 'small_cold']);

    await repo.setTrashed(
      itemId: 'huge_cold',
      isTrashed: true,
      trashedUri: '/.swipe_trash/huge.mkv',
    );

    final active = await repo.queryLibrary(trashedOnly: false);
    final trashed = await repo.queryLibrary(trashedOnly: true);
    expect(active.map((e) => e.id), isNot(contains('huge_cold')));
    expect(trashed.map((e) => e.id), ['huge_cold']);
  });
}
