import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers/app_providers.dart';
import '../../../core/providers/cache_for.dart';
import '../../user_center/data/paged_data.dart';
import 'author_work_models.dart';
import 'author_work_repository.dart';
import 'work_character_models.dart';

/// B 模块「我的作品」写作链路依赖注入（A 套 /users/me/works，复用框架层网络栈）。

final authorWorkRepositoryProvider = Provider<AuthorWorkRepository>(
  (ref) => AuthorWorkRepository(ref.watch(apiClientProvider)),
);

/// 我的作品按审核状态和所需页码查询。
final myWorksPageProvider = FutureProvider.autoDispose.family<
    PagedData<AuthorWorkItem>, ({String status, int page, int pageSize})>(
  (ref, query) => ref.watch(authorWorkRepositoryProvider).pageWorks(
        status: query.status,
        page: query.page,
        pageSize: query.pageSize,
      ),
);

/// 作品工作台详情（单一数据源：作品 + 章节 + 最近审核）。
///
/// 设置 Tab 保存、章节增删改后由页面 `ref.invalidate(authorWorkDetailProvider(workId))`
/// 刷新，保证顶部作品卡与各 Tab 数据一致。
final authorWorkDetailProvider =
    FutureProvider.autoDispose.family<AuthorWorkDetail, int>(
  (ref, workId) => ref.watch(authorWorkRepositoryProvider).workDetail(workId),
);

final authorWorkCatalogProvider =
    FutureProvider.autoDispose.family<AuthorWorkDetail, int>(
  (ref, workId) => ref
      .watch(authorWorkRepositoryProvider)
      .workDetail(workId, includeChapterContent: false),
);

final authorWorkEditorProvider = FutureProvider.autoDispose.family<
    AuthorWorkDetail, ({int workId, int chapterId})>(
  (ref, query) => ref.watch(authorWorkRepositoryProvider).workDetail(
    query.workId, editorChapterId: query.chapterId,
  ),
);

/// 审核记录列表（审核历史 + 管理员意见）。
final authorReviewRecordsProvider =
    FutureProvider.autoDispose.family<List<ReviewRecordItem>, int>(
  (ref, workId) =>
      ref.watch(authorWorkRepositoryProvider).reviewRecords(workId),
);

/// 作品角色列表（含未设置头像的人物）。
///
/// 首次加载时后端从 AI 台账「主要人物」惰性导入；绑定/移除头像后
/// 由页面 `ref.invalidate(workCharactersProvider(workId))` 刷新。
final workCharactersProvider =
    FutureProvider.autoDispose.family<List<WorkCharacter>, int>(
  (ref, workId) =>
      ref.watch(authorWorkRepositoryProvider).listCharacters(workId),
);

/// 预置动漫头像库（全局缓存，选择弹层共用）。
final avatarPresetsProvider = FutureProvider.autoDispose<List<AvatarPreset>>(
  (ref) async {
    var disposed = false;
    ref.onDispose(() => disposed = true);
    final result =
        await ref.watch(authorWorkRepositoryProvider).listAvatarPresets();
    if (!disposed) ref.cacheFor(const Duration(minutes: 2));
    return result;
  },
);
