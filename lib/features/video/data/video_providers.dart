import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers/app_providers.dart';
import 'video_models.dart';
import 'video_repository.dart';
import 'video_style_templates.dart';

final videoRepositoryProvider = Provider<VideoRepository>(
  (ref) => VideoRepository(ref.watch(apiClientProvider)),
);

final videoStatsProvider = FutureProvider.autoDispose<VideoStats>(
  (ref) => ref.watch(videoRepositoryProvider).stats(),
);

/// 管理端维护的风格模板；接口失败或没有启用项时回落内置模板。
final videoStyleTemplatesProvider =
    FutureProvider.autoDispose<List<VideoStyleTemplate>>((ref) async {
  try {
    final rows = await ref.watch(videoRepositoryProvider).styleTemplates();
    if (rows.isNotEmpty) return rows;
  } catch (_) {
    // 接口不可用时用内置模板兜底
  }
  return videoStyleTemplates;
});

typedef VideoListFilter = ({String keyword, String status});

final videoListProvider = FutureProvider.autoDispose
    .family<List<WorkVideoItem>, VideoListFilter>(
  (ref, filter) => ref.watch(videoRepositoryProvider).listVideos(
        keyword: filter.keyword,
        status: filter.status,
      ),
);

final videoCollectionsProvider = FutureProvider.autoDispose
    .family<List<VideoCollectionItem>, String>(
  (ref, keyword) =>
      ref.watch(videoRepositoryProvider).collections(keyword: keyword),
);

final videoCollectionDetailProvider = FutureProvider.autoDispose
    .family<VideoCollectionDetail, int>(
  (ref, workId) =>
      ref.watch(videoRepositoryProvider).collectionDetail(workId),
);

final workPublishedVideosProvider = FutureProvider.autoDispose
    .family<List<VideoCollectionVideo>, int>(
  (ref, workId) =>
      ref.watch(videoRepositoryProvider).publishedVideos(workId),
);

final videoDetailProvider = FutureProvider.autoDispose
    .family<VideoDetailData, int>(
  (ref, videoId) => ref.watch(videoRepositoryProvider).detail(videoId),
);

final videoModelsProvider =
    FutureProvider.autoDispose<List<VideoModelOption>>(
  (ref) => ref.watch(videoRepositoryProvider).models(),
);
