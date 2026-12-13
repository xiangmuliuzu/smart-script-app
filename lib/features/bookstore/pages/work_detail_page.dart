import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/providers/auth_providers.dart';
import '../../../core/router/auth_guard.dart';
import '../../../core/router/route_paths.dart';
import '../../../core/storage/reading_progress_store.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/utils/avatar_url.dart';
import '../../../core/widgets/app_toast.dart';
import '../../../shared/widgets/common_views.dart';
import '../../trade/data/trade_models.dart';
import '../../trade/data/trade_providers.dart';
import '../../user_center/data/user_center_providers.dart';
import '../../video/data/video_models.dart';
import '../../video/data/video_providers.dart';
import '../../video/widgets/video_widgets.dart';
import '../data/bookstore_models.dart';
import '../data/content_providers.dart';
import '../widgets/bookstore_widgets.dart';

/// 作品详情（B 模块，接口 2.7.2 作品详情）。
///
/// 公开页，游客可读。未上架或已删除的作品后端按 404 拒绝，此处落到错误态。
class WorkDetailPage extends ConsumerWidget {
  const WorkDetailPage({super.key, required this.workId});

  final int workId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final detailAsync = ref.watch(workDetailProvider(workId));
    // 并行预热仅依赖 workId 的子区块接口，不阻塞主详情渲染，也不触发本页整树重建。
    if (!detailAsync.hasError) {
      ref.listen(workStoryboardSummaryProvider(workId), (_, __) {});
      if (AuthGuard.isLoggedIn(ref)) {
        ref.listen(workRatingProvider(workId), (_, __) {});
      }
    }
    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        title: const Text('作品详情'),
        actions: [_AccessBadge(workId: workId), _FavoriteButton(workId: workId)],
      ),
      body: detailAsync.when(
        loading: () => const LoadingView(message: '加载中'),
        error: (error, _) => ErrorView(
          message: error is ApiException ? error.message : '加载失败，请稍后重试',
          onRetry: () => ref.invalidate(workDetailProvider(workId)),
        ),
        data: (work) => RefreshIndicator(
          onRefresh: () async {
            final loggedIn = AuthGuard.isLoggedIn(ref);
            ref.invalidate(workDetailProvider(workId));
            ref.invalidate(workStoryboardSummaryProvider(workId));
            ref.invalidate(workPublishedVideosProvider(workId));
            if (loggedIn) {
              ref.invalidate(workRatingProvider(workId));
              ref.invalidate(authorizedProvider(workId));
              ref.invalidate(favoriteStatusProvider(workId));
            }
            try {
              await ref.read(workDetailProvider(workId).future);
            } catch (_) {
              // 错误态由 watch(workDetailProvider) 接管展示。
            }
          },
          child: ListView(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 80),  // 留出底部栏空间，卡片左右留白
            children: [
              _Header(work: work),
              _RatingBar(workId: work.workId),
              if (work.summary.isNotEmpty || work.tags.isNotEmpty)
                _Block(title: '作品简介', content: work.summary, tags: work.tags),
              if (work.characters.isNotEmpty)
                _CharacterSection(characters: work.characters),
              _ChapterEntry(work: work),
              _StoryboardEntry(workId: work.workId, title: work.title),
              _VideoSection(
                workId: work.workId,
                title: work.title,
                authorId: work.authorId,
              ),
              _InfoBlock(work: work),
            ],
          ),
        ),
      ),
      bottomNavigationBar: _TradeBottomBar(workId: workId),
    );
  }
}

/// 读者打分模块：极简细条（不独占整卡）。
///
/// 读者打过分后几乎不再操作，故从独立大卡压缩为头部下方一条浅底细条：
/// 仅保留「我的评分 + 小星星」打分入口；平均分由头部数据栏「评分」格展示，
/// 不再重复、不抢眼。游客点击星星先经 [AuthGuard.pushProtected] 引导登录。
class _RatingBar extends ConsumerStatefulWidget {
  const _RatingBar({required this.workId});

  final int workId;

  @override
  ConsumerState<_RatingBar> createState() => _RatingBarState();
}

class _RatingBarState extends ConsumerState<_RatingBar> {
  /// 星级上限（每星 2 分、满分 10 分，与后端 2~10 口径一致）。
  static const int _maxScore = 5;

  bool _busy = false;

  Future<void> _rate(BuildContext context, int score) async {
    if (!AuthGuard.isLoggedIn(ref)) {
      // 登录成功后回到本作品详情（RouteIntent 会还原整串）。
      AuthGuard.pushProtected(
        context,
        ref,
        target: RoutePath.workDetailUrl(widget.workId),
      );
      return;
    }
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await ref.read(contentRepositoryProvider).submitRating(widget.workId, score);
      // 打分态与作品平均分一并失效：详情页数据栏「评分」与书城列表随之刷新
      ref.invalidate(workRatingProvider(widget.workId));
      ref.invalidate(workDetailProvider(widget.workId));
      // 低危一致性修复：评分会改动作品平均分，首页「热门作品」与各榜单预览可能仍是旧值。
      // 仅做失效（invalidate）让其下次 watch 时重新拉取，不改数据流：
      // - hotWorksProvider 是普通 autoDispose FutureProvider，直接失效；
      // - rankingProvider 是 <String, …> family（type: view/favorite/sale/rating），
      //   首页预览默认停在某一档、用户可切 chip，故按 RankingType.all 逐档失效，
      //   覆盖当前正在展示的那档，避免漏刷。
      ref.invalidate(hotWorksProvider);
      for (final type in RankingType.all) {
        ref.invalidate(rankingProvider(type.code));
      }
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('评分成功：$score 分')),
      );
    } on ApiException catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final loggedIn = AuthGuard.isLoggedIn(ref);
    final rating =
        loggedIn ? ref.watch(workRatingProvider(widget.workId)).valueOrNull : null;
    final int myScore = rating?.myScore ?? 0;
    final String hint = !loggedIn
        ? '登录后可评分'
        : (rating?.myScore == null ? '点击星星评分' : '已评 $myScore 分，可修改');

    return Container(
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: AppColors.primaryTint,
        borderRadius: BorderRadius.circular(AppRadius.rSmall),
      ),
      child: Row(
        children: [
          const Text('我的评分', style: TextStyle(fontSize: 12, color: AppColors.text3)),
          const SizedBox(width: 8),
          for (int star = 1; star <= _maxScore; star++)
            GestureDetector(
              // 每星 2 分：第 N 颗星提交 N*2 分（2/4/6/8/10）
              onTap: _busy ? null : () => _rate(context, star * 2),
              behavior: HitTestBehavior.opaque,
              child: Padding(
                padding: const EdgeInsets.only(right: 3),
                child: Icon(
                  star * 2 <= myScore ? Icons.star_rounded : Icons.star_border_rounded,
                  size: 18,
                  color: star * 2 <= myScore ? AppColors.warning : AppColors.text3,
                ),
              ),
            ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              hint,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12, color: AppColors.text2),
            ),
          ),
        ],
      ),
    );
  }
}

/// 阅读权限状态标识（接口 2.7.12）。
///
/// 书架已改为「已购买 / 已获授权作品」派生，详情页不再提供加入/移出书架的动作，
/// 此处只按服务端下发的授权态回显：「已获授权 · 可读全文」或「试读」。
/// 游客不请求授权态（必然为否），直接按试读展示。
class _AccessBadge extends ConsumerWidget {
  const _AccessBadge({required this.workId});

  final int workId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final loggedIn = AuthGuard.isLoggedIn(ref);
    final authorized =
        loggedIn && (ref.watch(authorizedProvider(workId)).valueOrNull ?? false);
    final label = authorized ? '已获授权' : '试读';
    final color = authorized ? AppColors.primary : AppColors.text3;
    return Center(
      child: Container(
        margin: const EdgeInsets.only(right: 8),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: color.withOpacity(0.1),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Text(
          label,
          style: TextStyle(fontSize: 11, color: color),
        ),
      ),
    );
  }
}

/// 收藏按钮（接口 2.7.10）。
///
/// 详情页是公开页：游客点击时先经 [AuthGuard.pushProtected] 引导登录并回跳，
/// 不为必然 401 的请求往返；登录态下按服务端下发的收藏态切换。
class _FavoriteButton extends ConsumerStatefulWidget {
  const _FavoriteButton({required this.workId});

  final int workId;

  @override
  ConsumerState<_FavoriteButton> createState() => _FavoriteButtonState();
}

class _FavoriteButtonState extends ConsumerState<_FavoriteButton> {
  bool _busy = false;

  Future<void> _toggle(BuildContext context) async {
    if (!AuthGuard.isLoggedIn(ref)) {
      // 登录成功后回到本作品详情（RouteIntent 会还原整串）。
      AuthGuard.pushProtected(
        context,
        ref,
        target: RoutePath.workDetailUrl(widget.workId),
      );
      return;
    }
    if (_busy) return;
    // 双保险：接口未返回有效值（加载中/失败）时不做任何反向操作，
    // 避免把未知态误判为「未收藏」而重复收藏并弹出与事实相反的提示。
    final favorited =
        ref.read(favoriteStatusProvider(widget.workId)).valueOrNull?.favorited;
    if (favorited == null) return;
    setState(() => _busy = true);
    try {
      final repo = ref.read(contentRepositoryProvider);
      if (favorited) {
        await repo.removeFavorite(widget.workId);
      } else {
        await repo.addFavorite(widget.workId);
      }
      ref.invalidate(favoriteStatusProvider(widget.workId));
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(favorited ? '已取消收藏' : '已收藏')),
      );
    } on ApiException catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final loggedIn = AuthGuard.isLoggedIn(ref);
    final favoriteStatus =
        loggedIn ? ref.watch(favoriteStatusProvider(widget.workId)) : null;
    final favorited = favoriteStatus?.valueOrNull?.favorited ?? false;
    // 登录态下接口尚未返回有效值（加载中/失败）时禁用按钮，未知态不可操作；
    // 游客保持可点，点击走登录引导。
    final enabled = loggedIn ? favoriteStatus?.valueOrNull != null : true;
    return IconButton(
      onPressed: (_busy || !enabled) ? null : () => _toggle(context),
      icon: Icon(
        favorited ? Icons.star : Icons.star_border,
        color: favorited ? AppColors.warning : null,
      ),
      tooltip: favorited ? '取消收藏' : '收藏',
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({required this.work});

  final BookItem work;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(AppRadius.r),
        boxShadow: AppColors.cardShadow,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // 封面 + 浅蓝衬底（番茄/七猫式封面强调，突出作品主体）
              Container(
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  color: AppColors.primaryTint,
                  borderRadius: BorderRadius.circular(AppRadius.r + 4),
                ),
                child: WorkCover(
                  url: work.cover,
                  width: 96,
                  height: 132,
                  radius: AppRadius.rSmall,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // 作品名：加大加粗，作为头部唯一主视觉
                    Text(
                      work.title.isEmpty ? '未命名作品' : work.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                        color: AppColors.text1,
                        height: 1.25,
                      ),
                    ),
                    // 价格居中承接标题与作者行；三档定价时展示最低价 + 「起」。
                    const SizedBox(height: 14),
                    Text(
                      work.detailPriceLabel,
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                        color: work.isFree ? AppColors.success : AppColors.warning,
                      ),
                    ),
                    const SizedBox(height: 12),
                    _AuthorLine(work: work),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              _Stat(label: '浏览', value: _compactCount(work.viewCount)),
              const SizedBox(width: 8),
              _Stat(label: '收藏', value: _compactCount(work.favoriteCount)),
              const SizedBox(width: 8),
              _Stat(label: '销量', value: _compactCount(work.saleCount)),
              const SizedBox(width: 8),
              _Stat(
                label: '评分',
                value: work.rating.toStringAsFixed(1),
                icon: Icons.star_rounded,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// 作者行：头像 + 昵称，点击进入作者个人主页。
///
/// 头像优先取详情下发的 authorAvatar；旧后端未下发时，登录态下补查一次
/// 公开资料（未登录公开页不发必然 401 的请求），仍无则回退昵称首字。
class _AuthorLine extends ConsumerWidget {
  const _AuthorLine({required this.work});

  final BookItem work;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final nickname = work.authorName.isEmpty ? '匿名作者' : work.authorName;
    final profileAvatar = work.authorId > 0 && AuthGuard.isLoggedIn(ref)
        ? ref.watch(userProfileViewProvider(work.authorId)).valueOrNull?.avatar
        : null;
    final url = avatarUrl(
      work.authorAvatar.isNotEmpty ? work.authorAvatar : profileAvatar,
    );
    final row = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        ClipOval(
          child: Container(
            width: 28,
            height: 28,
            color: AppColors.primaryTint,
            child: url.isEmpty
                ? Center(
                    child: Text(
                      nickname.substring(0, 1),
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: AppColors.text1,
                      ),
                    ),
                  )
                : Image.network(
                    url,
                    fit: BoxFit.cover,
                    cacheWidth: (28 * MediaQuery.devicePixelRatioOf(context))
                        .round()
                        .clamp(1, 512)
                        .toInt(),
                    errorBuilder: (_, __, ___) =>
                        const Icon(Icons.person, size: 16, color: AppColors.text3),
                  ),
          ),
        ),
        const SizedBox(width: 8),
        Flexible(
          child: Text(
            nickname,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 13, color: AppColors.text2),
          ),
        ),
        if (work.authorId > 0) ...[
          const SizedBox(width: 2),
          const Icon(Icons.chevron_right_rounded, size: 16, color: AppColors.text3),
        ],
      ],
    );
    if (work.authorId <= 0) return row;
    return InkWell(
      borderRadius: BorderRadius.circular(16),
      onTap: () => context.push(RoutePath.userProfileUrl(work.authorId)),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: row,
      ),
    );
  }
}

/// 章节目录入口（B 模块试读链路）。
class _ChapterEntry extends StatelessWidget {
  const _ChapterEntry({required this.work});

  final BookItem work;

  @override
  Widget build(BuildContext context) {
    // 试读状态合并判定：平台试读范围（当前无写入方，恒为未开）+ 作者逐章标记的免费章节
    final String subtitle = work.previewEnabled && work.previewEpisodes > 0
        ? '可试读前 ${work.previewEpisodes} 集'
        : (work.freeChapterCount > 0
            ? '${work.freeChapterCount} 章可免费阅读'
            : '暂未开启试读');
    return Container(
      margin: const EdgeInsets.only(top: 8),
      decoration: BoxDecoration(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(AppRadius.r),
        boxShadow: AppColors.cardShadow,
      ),
      child: InkWell(
        onTap: () => context.push(
          RoutePath.chapterListUrl(work.workId, title: work.title),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
          child: Row(
            children: [
              const Icon(Icons.menu_book_outlined, size: 18, color: AppColors.primary),
              const SizedBox(width: 8),
              const Text(
                '章节目录',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  color: AppColors.text1,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12, color: AppColors.text3),
                ),
              ),
              const Icon(Icons.chevron_right, size: 20, color: AppColors.text3),
            ],
          ),
        ),
      ),
    );
  }
}

/// 分镜目录入口。
///
/// 分镜与章节目录是同一级内容，无论当前作品是否已有章节或分镜成果，
/// 作品详情都要展示入口。数据为空时由目录页展示空状态，不能通过隐藏入口
/// 让用户误以为作品没有分镜能力。
class _StoryboardEntry extends ConsumerWidget {
  const _StoryboardEntry({required this.workId, required this.title});

  final int workId;
  final String title;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final count = ref.watch(workStoryboardSummaryProvider(workId)).valueOrNull ?? 0;
    return Container(
      margin: const EdgeInsets.only(top: 8),
      decoration: BoxDecoration(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(AppRadius.r),
        boxShadow: AppColors.cardShadow,
      ),
      child: InkWell(
        onTap: () => context.push(
          RoutePath.workStoryboardsUrl(workId, title: title),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
          child: Row(
            children: [
              const Icon(Icons.movie_filter_outlined, size: 18, color: AppColors.primary),
              const SizedBox(width: 8),
              const Text(
                '分镜目录',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  color: AppColors.text1,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  count > 0 ? '$count 个分镜' : '查看分镜目录',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12, color: AppColors.text3),
                ),
              ),
              const Icon(Icons.chevron_right, size: 20, color: AppColors.text3),
            ],
          ),
        ),
      ),
    );
  }
}

/// 作品视频：作者本人可进入视频合集（生成 / 上传 / 审核发布）。
/// 视频接口仅作者可访问，非作者不发起请求，避免无谓的 403。
class _VideoSection extends ConsumerWidget {
  const _VideoSection({
    required this.workId,
    required this.title,
    required this.authorId,
  });

  final int workId;
  final String title;
  final int authorId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final currentUserId =
        ref.watch(authControllerProvider).user?.userId ?? 0;
    final isOwner = currentUserId > 0 && currentUserId == authorId;

    if (!isOwner) {
      final videosAsync = ref.watch(workPublishedVideosProvider(workId));
      final videos = videosAsync.valueOrNull ?? const <VideoCollectionVideo>[];
      final loading = videosAsync.isLoading && videos.isEmpty;
      final failed = videosAsync.hasError && videos.isEmpty;
      return Container(
        margin: const EdgeInsets.only(top: 8),
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
        decoration: BoxDecoration(
          color: AppColors.card,
          borderRadius: BorderRadius.circular(AppRadius.r),
          boxShadow: AppColors.cardShadow,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(
                  Icons.smart_display_outlined,
                  size: 18,
                  color: AppColors.primary,
                ),
                const SizedBox(width: 8),
                const Text(
                  '作品视频',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: AppColors.text1,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    loading
                        ? '正在加载…'
                        : failed
                            ? '视频暂时无法加载'
                            : videos.isEmpty
                                ? '作者暂未公开视频'
                                : '共 ${videos.length} 个公开视频',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 12, color: AppColors.text3),
                  ),
                ),
              ],
            ),
            for (final video in videos)
              InkWell(
                onTap: () => _playPublishedVideo(context, video),
                borderRadius: BorderRadius.circular(10),
                child: Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Row(
                    children: [
                      VideoCover(
                        url: video.coverUrl,
                        width: 96,
                        height: 56,
                        radius: 8,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              video.title.isEmpty ? '未命名视频' : video.title,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: AppColors.text1,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              formatVideoDuration(video.durationSeconds),
                              style: const TextStyle(
                                fontSize: 11,
                                color: AppColors.text3,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const Icon(
                        Icons.play_circle_outline,
                        size: 22,
                        color: AppColors.text3,
                      ),
                    ],
                  ),
                ),
              ),
            const SizedBox(height: 8),
          ],
        ),
      );
    }

    final detail =
        ref.watch(videoCollectionDetailProvider(workId)).valueOrNull;
    final videoCount = detail?.stats.videoCount ?? 0;
    final publishedCount = detail?.stats.publishedCount ?? 0;
    final subtitle = videoCount == 0
        ? '暂无视频，去生成或上传'
        : '$videoCount 个视频 · 已发布 $publishedCount';

    return Container(
      margin: const EdgeInsets.only(top: 8),
      decoration: BoxDecoration(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(AppRadius.r),
        boxShadow: AppColors.cardShadow,
      ),
      child: InkWell(
        onTap: () =>
            context.push(RoutePath.videoCollectionUrl(workId, title: title)),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
          child: Row(
            children: [
              const Icon(
                Icons.smart_display_outlined,
                size: 18,
                color: AppColors.primary,
              ),
              const SizedBox(width: 8),
              const Text(
                '作品视频',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  color: AppColors.text1,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12,
                    color: AppColors.text3,
                  ),
                ),
              ),
              const Icon(
                Icons.chevron_right,
                size: 20,
                color: AppColors.text3,
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _playPublishedVideo(BuildContext context, VideoCollectionVideo video) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: AppColors.card,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (_) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                video.title.isEmpty ? '未命名视频' : video.title,
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  color: AppColors.text1,
                ),
              ),
              const SizedBox(height: 12),
              ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: InlineVideoPlayer(url: video.videoUrl),
              ),
              if (video.summary.isNotEmpty) ...[
                const SizedBox(height: 10),
                Text(
                  video.summary,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12,
                    height: 1.6,
                    color: AppColors.text2,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// 作品详情底部固定栏（开启/继续试读 / 发起询盘）。
///
/// 固定在页面底部，始终可见。试读与询盘对所有书城作品开放：
/// 能在书城刷到或搜到的作品均已审核上架，可直接发起询盘，不再区分是否开启交易。
/// 试读按钮文案随本地阅读进度切换：未读过=「开启试读」进第一章，
/// 读过=「继续试读」+小字展示最后读到的章节，点击续读；从阅读页返回后自动刷新。
class _TradeBottomBar extends ConsumerStatefulWidget {
  const _TradeBottomBar({required this.workId});

  final int workId;

  @override
  ConsumerState<_TradeBottomBar> createState() => _TradeBottomBarState();
}

class _TradeBottomBarState extends ConsumerState<_TradeBottomBar> {
  /// 本地阅读进度；null 表示未读过（或尚未加载完）。
  ReadProgress? _progress;

  /// 监听「本页重新露出」：阅读页章末跳章用 pushReplacement，
  /// 原 push 的 Future 被替换后永不完成，await 后的刷新不可靠；
  /// 改听 secondaryAnimation——上方页面推入/退出的动画结束都会触发，
  /// 借此重读进度，覆盖 pop、replace 后返回、手势返回等全部退出路径。
  ModalRoute? _route;
  Animation<double>? _secondary;

  @override
  void initState() {
    super.initState();
    _loadProgress();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (!identical(route, _route)) {
      _secondary?.removeStatusListener(_onSecondaryStatus);
      _route = route;
      _secondary = route?.secondaryAnimation;
      _secondary?.addStatusListener(_onSecondaryStatus);
    }
  }

  void _onSecondaryStatus(AnimationStatus status) {
    // completed=上方页面完全退出/ dismissed=上方页面完全盖住，两个时刻都重读一次进度；
    // 读到相同值时 setState 不致重绘差异，多刷无害。
    if (status == AnimationStatus.completed ||
        status == AnimationStatus.dismissed) {
      _loadProgress();
    }
  }

  @override
  void dispose() {
    _secondary?.removeStatusListener(_onSecondaryStatus);
    super.dispose();
  }

  Future<void> _loadProgress() async {
    final saved = await ReadingProgressStore.load(widget.workId);
    if (!mounted) return;
    setState(() => _progress = saved);
  }

  @override
  Widget build(BuildContext context) {
    final work = ref.watch(workDetailProvider(widget.workId)).valueOrNull;
    final progress = _progress;
    final currentUserId = ref.watch(
      authControllerProvider.select((state) => state.user?.userId),
    );
    // 交易入口统一口径：书城能看到、且不是自己的作品，就能询盘也能直购。
    // 交易开关与档位配置不再作为门槛；游客 authorId 未知，照常展示，点击时由登录守卫拦截。
    final canTrade = work != null &&
        (currentUserId == null || currentUserId != work.authorId);

    return Container(
      decoration: const BoxDecoration(
        color: AppColors.card,
        border: Border(top: BorderSide(color: AppColors.divider)),
      ),
      padding: EdgeInsets.only(
        left: 16,
        right: 16,
        top: 12,
        bottom: MediaQuery.of(context).padding.bottom + 12,
      ),
      child: Row(
        children: [
          // 试读：主按钮（实心主色）；读过则改「继续试读」并附进度小字
          Expanded(
            flex: 3,
            child: _TradeButton(
              icon: Icons.auto_stories_outlined,
              label: progress == null ? '开启试读' : '继续试读',
              subtitle: progress == null ? null : _progressLine(progress),
              enabled: true,
              primary: true,
              onTap: _onTrialReadTap,
            ),
          ),
          // 询盘与直购同源开放：自己的作品两个都不展示（服务端也会拒询盘）
          if (canTrade) ...[
            const SizedBox(width: 12),
            Expanded(
              flex: 2,
              child: _TradeButton(
                icon: Icons.send_outlined,
                label: '发起询盘',
                enabled: true,
                onTap: () => _onInquiryTap(work),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              flex: 2,
              child: _TradeButton(
                icon: Icons.shopping_bag_outlined,
                label: '立即购买',
                enabled: true,
                onTap: () => _onBuyNowTap(work),
              ),
            ),
          ],
        ],
      ),
    );
  }

  /// 进度小字：优先章节标题，无标题退回「第N章」。
  static String _progressLine(ReadProgress p) {
    final name = p.chapterTitle.isNotEmpty
        ? p.chapterTitle
        : (p.chapterNo > 0 ? '第${p.chapterNo}章' : '');
    return name.isEmpty ? '已读到正文' : '读到了「$name」';
  }

  void _onInquiryTap(BookItem? work) {
    // 书城作品统一开放询盘；仅防详情未加载完时拿不到作品标题的瞬时态
    if (work == null) {
      showAppToast(context, '作品信息加载中，请稍后重试');
      return;
    }
    if (!AuthGuard.isLoggedIn(ref)) {
      AuthGuard.pushProtected(
        context,
        ref,
        target: '${RoutePath.inquiryCreate}?workId=${work.workId}&title=${Uri.encodeComponent(work.title)}',
      );
      return;
    }
    context.push(
      '${RoutePath.inquiryCreate}?workId=${work.workId}&title=${Uri.encodeComponent(work.title)}',
    );
  }

  /// 立即购买：按合作方式所选档标价直购成单，成功后跳订单详情走付款/签署。
  void _onBuyNowTap(BookItem? work) {
    if (work == null) {
      showAppToast(context, '作品信息加载中，请稍后重试');
      return;
    }
    if (!AuthGuard.requireLogin(
      context,
      ref,
      target: RoutePath.workDetailUrl(work.workId),
    )) {
      return;
    }
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.card,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (sheetContext) => _BuyNowSheet(work: work),
    );
  }

  /// 试读入口：优先续读本地记录的上次章节，无记录则进第一章可读章节。
  ///
  /// 与「发起询盘」不同，试读面向所有身份（含游客），故不做登录前置。
  Future<void> _onTrialReadTap() async {
    // 1) 有本地进度：直接跳上次读到的章节（首次阅读时无记录，落到下一步）。
    final saved = _progress ?? await ReadingProgressStore.load(widget.workId);
    if (saved != null && saved.chapterId > 0) {
      if (!mounted) return;
      await context.push(
        RoutePath.chapterReadUrl(saved.chapterId, title: saved.chapterTitle),
      );
    } else {
      // 2) 首次：定位目录里第一个可读章节（即第一章）作为试读起点。
      try {
        final payload =
            await ref.read(chapterListProvider(widget.workId).future);
        final int idx =
            payload.chapters.indexWhere((chapter) => chapter.readable);
        if (!mounted) return;
        if (idx < 0) {
          showAppToast(context, '本作品暂未开启试读');
          return;
        }
        final first = payload.chapters[idx];
        await context.push(
          RoutePath.chapterReadUrl(first.chapterId, title: first.chapterTitle),
        );
      } catch (_) {
        if (!mounted) return;
        showAppToast(context, '试读加载失败，请稍后重试');
      }
    }
    // 从阅读页返回：重拉进度，按钮文案与小字切到「继续试读」态。
    _loadProgress();
  }
}

/// 交易域操作按钮。
///
/// [primary] 为 true 时作为主按钮（实心主色、加粗加高）；否则为次要按钮
/// （浅底描边），用于「发起询盘」这类次级操作，形成视觉主次。
/// 直购弹层：按作者配置的三档授权标价选择合作方式并下单。
class _BuyNowSheet extends ConsumerStatefulWidget {
  const _BuyNowSheet({required this.work});

  final BookItem work;

  @override
  ConsumerState<_BuyNowSheet> createState() => _BuyNowSheetState();
}

class _BuyNowSheetState extends ConsumerState<_BuyNowSheet> {
  String _licenseType = LicenseType.nonExclusive;
  bool _submitting = false;

  /// 作者配置的授权档位（名称/key/价格）；未配置时回退内置三档。
  List<LicensePrice> _types = const <LicensePrice>[];

  static const List<LicensePrice> _defaultTypes = [
    LicensePrice(licenseKey: LicenseType.nonExclusive, licenseName: '非独家授权', price: 0, sort: 1),
    LicensePrice(licenseKey: LicenseType.exclusive, licenseName: '独家授权', price: 0, sort: 2),
    LicensePrice(licenseKey: LicenseType.adaptation, licenseName: '改编授权', price: 0, sort: 3),
  ];

  @override
  void initState() {
    super.initState();
    final configured = widget.work.effectiveLicensePrices;
    _types = configured.isEmpty ? _defaultTypes : configured;
    _licenseType = _types.first.licenseKey;
  }

  @override
  Widget build(BuildContext context) {
    final work = widget.work;
    // 确权状态与后端同源：未登记版权的作品按作者单一标价直售，合作方式由服务端忽略，
    // 因此不再展示档位选择器，避免让用户选一个不影响成交的选项。
    final copyrighted = ref.watch(copyrightStatusProvider(work.workId)).valueOrNull ?? true;
    final price = copyrighted ? work.priceForLicenseType(_licenseType) : work.price;
    return Padding(
      padding: EdgeInsets.only(
        left: 16,
        right: 16,
        top: 20,
        bottom: MediaQuery.of(context).padding.bottom + 16,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            '按标价购买',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: AppColors.text1),
          ),
          const SizedBox(height: 4),
          Text(
            copyrighted
                ? '选择合作方式，按作者标价为 ${work.title.isEmpty ? '该作品' : work.title} 直接下单'
                : '该作品尚未登记版权，按作者标价直接下单，无需选择合作方式',
            style: const TextStyle(fontSize: 12, color: AppColors.text3),
          ),
          const SizedBox(height: 8),
          if (copyrighted)
            ..._types.map((tier) => RadioListTile<String>(
                  title: Text(tier.licenseName),
                  value: tier.licenseKey,
                  groupValue: _licenseType,
                  onChanged: _submitting
                      ? null
                      : (v) => setState(() => _licenseType = v ?? _licenseType),
                  contentPadding: EdgeInsets.zero,
                  activeColor: AppColors.primary,
                  secondary: priceLabelFor(tier.licenseKey),
                ))
          else
            _fixedPriceRow(work.price),
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: _submitting ? null : _submit,
              child: _submitting
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                    )
                  : Text(
                      (price ?? work.price) > 0
                          ? '立即购买 ¥${BookItem.formatYuan(price ?? work.price)}'
                          : '立即购买',
                    ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _fixedPriceRow(double price) => Row(
        children: [
          const Text('作者标价', style: TextStyle(fontSize: 14, color: AppColors.text1)),
          const Spacer(),
          Text(
            price > 0 ? '¥${BookItem.formatYuan(price)}' : '议价',
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: price > 0 ? AppColors.warning : AppColors.text3,
            ),
          ),
        ],
      );

  Widget priceLabelFor(String licenseType) {
    final p = widget.work.priceForLicenseType(licenseType);
    return Text(
      p == null ? '议价' : '¥${BookItem.formatYuan(p)}',
      style: TextStyle(
        fontSize: 14,
        fontWeight: FontWeight.w600,
        color: p == null ? AppColors.text3 : AppColors.warning,
      ),
    );
  }

  Future<void> _submit() async {
    final copyrighted =
        ref.read(copyrightStatusProvider(widget.work.workId)).valueOrNull ?? true;
    setState(() => _submitting = true);
    try {
      final data = await ref
          .read(tradeRepositoryProvider)
          .createDirectOrder(widget.work.workId, copyrighted ? _licenseType : '');
      if (!mounted) return;
      Navigator.of(context).pop();
      showAppToast(context, '下单成功');
      context.push('${RoutePath.orderDetail}?id=${data['orderId']}');
    } catch (e) {
      if (!mounted) return;
      setState(() => _submitting = false);
      showAppToast(context, e is ApiException ? e.message : '下单失败，请稍后重试');
    }
  }
}

class _TradeButton extends StatelessWidget {
  const _TradeButton({
    required this.icon,
    required this.label,
    required this.enabled,
    required this.onTap,
    this.primary = false,
    this.subtitle,
  });

  final IconData icon;
  final String label;
  final bool enabled;
  final VoidCallback onTap;
  final bool primary;

  /// 可选小字副标题（如「读到了「第三章」」），显示在主文字下方一行。
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    final Color bgColor;
    final Color textColor;
    final Color? borderColor;
    if (!enabled) {
      bgColor = Colors.grey.shade300;
      textColor = Colors.grey.shade600;
      borderColor = null;
    } else if (primary) {
      bgColor = AppColors.primary;
      textColor = Colors.white;
      borderColor = null;
    } else {
      bgColor = AppColors.primaryTint;
      // 浅色底上的次要按钮：文字用正文黑，主色只保留在描边上。
      textColor = AppColors.text1;
      borderColor = AppColors.primary;
    }
    // 不在按钮上拼「（未开启）」后缀：窄按钮容不下 8 字会溢出成花条（详情页加载期间
    // 作品未就绪时尤其明显）；禁用态由置灰表达，点击时另有 toast 提示。

    return Material(
      color: bgColor,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.rSmall),
        side: borderColor == null ? BorderSide.none : BorderSide(color: borderColor),
      ),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppRadius.rSmall),
        child: Padding(
          // 带副标题时压缩上下留白，让小字占用原 padding 空间，
          // 按钮总高度与无小字时基本一致，不撑高底栏、不致两按钮高低不齐。
          padding: EdgeInsets.symmetric(
            vertical: subtitle != null ? 6 : (primary ? 14 : 11),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(icon, size: 18, color: textColor),
                  const SizedBox(width: 6),
                  Flexible(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        label,
                        style: TextStyle(
                          fontSize: 14,
                          color: textColor,
                          fontWeight: primary
                              ? FontWeight.w600
                              : FontWeight.w400,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              if (subtitle != null)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(
                    subtitle!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 10,
                      color: textColor.withOpacity(0.8),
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

/// 数据栏大数字压缩：≥1 万折算为「x.xw」（整数不带小数，如 1w；
/// 1234567 → 123.5w），与番茄/七猫式数据栏口径一致，避免长数字撑破等宽格子。
String _compactCount(int n) {
  if (n < 10000) return '$n';
  final w = n / 10000.0;
  final text = w == w.roundToDouble()
      ? w.toStringAsFixed(0)
      : w.toStringAsFixed(1);
  return '${text}w';
}

class _Stat extends StatelessWidget {
  const _Stat({required this.label, required this.value, this.icon});

  final String label;
  final String value;

  /// 数值前的语义图标（如评分格的金色星标）；为空则不显示。
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final Color valueColor = icon != null ? AppColors.warning : AppColors.text1;
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 8),
        decoration: BoxDecoration(
          color: AppColors.primaryTint,
          borderRadius: BorderRadius.circular(AppRadius.rSmall),
        ),
        child: Column(
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (icon != null) ...[
                  Icon(icon, size: 13, color: valueColor),
                  const SizedBox(width: 2),
                ],
                Text(
                  value,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: valueColor,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 2),
            Text(label, style: const TextStyle(fontSize: 11, color: AppColors.text3)),
          ],
        ),
      ),
    );
  }
}

/// 长文本区块（简介）；标签随简介一起展示。
class _Block extends StatelessWidget {
  const _Block({
    required this.title,
    required this.content,
    this.tags = const <TagItem>[],
  });

  final String title;
  final String content;
  final List<TagItem> tags;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(top: 8),
      decoration: BoxDecoration(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(AppRadius.r),
        boxShadow: AppColors.cardShadow,
      ),
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: const TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w600,
              color: AppColors.text1,
            ),
          ),
          const SizedBox(height: 10),
          if (content.isNotEmpty)
            Text(
              content,
              style: const TextStyle(fontSize: 13, height: 1.6, color: AppColors.text2),
            ),
          if (tags.isNotEmpty) ...[
            if (content.isNotEmpty) const SizedBox(height: 12),
            WorkTagChips(
              tags: tags,
              onTagTap: (tag) => context.push(RoutePath.workListUrl(
                    tagId: tag.tagId,
                    title: tag.tagName,
                  )),
            ),
          ],
        ],
      ),
    );
  }
}

class _InfoBlock extends StatelessWidget {
  const _InfoBlock({required this.work});

  final BookItem work;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(top: 8),
      decoration: BoxDecoration(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(AppRadius.r),
        boxShadow: AppColors.cardShadow,
      ),
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            '作品信息',
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w600,
              color: AppColors.text1,
            ),
          ),
          const SizedBox(height: 12),
          // 作者已上移到头部作者行（可点击进个人主页），信息区不再重复。
          _InfoRow(label: '字数', value: '${work.wordCount}'),
          _InfoRow(label: '集数', value: '${work.episodeCount}'),
          // 版权登记状态：registered/unregistered 由后端按版权证书与申请推导；
          // 状态未知（老数据未下发该字段）时不显示这一行，避免误报「未登记」。
          if (work.copyrightRegistrationLabel != null)
            _InfoRow(
              label: '版权登记状态',
              value: work.copyrightRegistrationLabel!,
              valueColor: work.hasCopyright ? AppColors.primary : AppColors.text3,
            ),
          _InfoRow(
            label: '试读',
            value: work.previewEnabled
                ? '已开启，共 ${work.previewEpisodes} 集'
                : (work.freeChapterCount > 0
                    ? '已开启，共 ${work.freeChapterCount} 章可免费阅读'
                    : '未开启'),
          ),
          _InfoRow(label: '上架时间', value: work.createTime ?? '—'),
        ],
      ),
    );
  }
}

/// 「标签 - 值」信息行（信息区通用）。
class _InfoRow extends StatelessWidget {
  const _InfoRow({required this.label, required this.value, this.valueColor});

  final String label;
  final String value;

  /// 值文字颜色；为空时使用正文色。用于版权等需要强调的状态。
  final Color? valueColor;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 96,
            child: Text(label, style: const TextStyle(fontSize: 13, color: AppColors.text3)),
          ),
          Expanded(
            child: Text(
              value.isEmpty ? '—' : value,
              style: TextStyle(
                fontSize: 13,
                color: valueColor ?? AppColors.text1,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 人物介绍：影视演职员表式的横向角色卡。
///
/// 一屏约 2.2 张卡（viewportFraction 0.42），右侧露出下一张提示可滑；
/// 滑动时卡片逐张吸附并高亮描边，底部指示点跟随；点卡片看人物详情。
/// 数据只含已设置头像的启用角色，为空时整块不渲染（调用方已判断）。
class _CharacterSection extends StatefulWidget {
  const _CharacterSection({required this.characters});

  final List<BookCharacter> characters;

  @override
  State<_CharacterSection> createState() => _CharacterSectionState();
}

class _CharacterSectionState extends State<_CharacterSection> {
  late final PageController _controller =
      PageController(viewportFraction: 0.42);

  int _index = 0;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _showDetail(BookCharacter character) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (_) => _CharacterDetailSheet(character: character),
    );
  }

  @override
  Widget build(BuildContext context) {
    final characters = widget.characters;
    return Container(
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 10),
      decoration: BoxDecoration(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(AppRadius.r),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Text(
                '人物介绍',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  color: AppColors.text1,
                ),
              ),
              const Spacer(),
              Text(
                '${characters.length} 位',
                style: const TextStyle(fontSize: 12, color: AppColors.text3),
              ),
            ],
          ),
          const SizedBox(height: 10),
          SizedBox(
            height: 176,
            child: PageView.builder(
              controller: _controller,
              padEnds: false,
              onPageChanged: (value) => setState(() => _index = value),
              itemCount: characters.length,
              itemBuilder: (context, index) => _CharacterCard(
                character: characters[index],
                focused: index == _index,
                onTap: () => _showDetail(characters[index]),
              ),
            ),
          ),
          if (characters.length > 1) ...[
            const SizedBox(height: 8),
            Center(
              // 人物多时指示点会挤出卡片宽度（每个点至少 4px + 4px 间距），
              // 超过 8 位改用「第 n / m 位」文本，始终单行且不抖动。
              child: characters.length <= 8
                  ? Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        for (int i = 0; i < characters.length; i++)
                          AnimatedContainer(
                            duration: const Duration(milliseconds: 160),
                            margin: const EdgeInsets.only(right: 4),
                            width: i == _index ? 12 : 4,
                            height: 4,
                            decoration: BoxDecoration(
                              color: i == _index
                                  ? AppColors.primary
                                  : AppColors.divider,
                              borderRadius: BorderRadius.circular(2),
                            ),
                          ),
                      ],
                    )
                  : Text(
                      '第 ${_index + 1} / ${characters.length} 位',
                      style: const TextStyle(
                        fontSize: 12,
                        color: AppColors.text3,
                      ),
                    ),
            ),
          ],
        ],
      ),
    );
  }
}

/// 单个角色卡：头像 / 立绘 + 姓名 + 身份。
class _CharacterCard extends StatelessWidget {
  const _CharacterCard({
    required this.character,
    required this.focused,
    required this.onTap,
  });

  final BookCharacter character;
  final bool focused;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final placeholder = Container(
      color: AppColors.fill,
      alignment: Alignment.center,
      child: Text(
        character.name.isEmpty ? '?' : character.name.substring(0, 1),
        style: const TextStyle(
          fontSize: 28,
          fontWeight: FontWeight.w600,
          color: AppColors.text3,
        ),
      ),
    );
    return GestureDetector(
      onTap: onTap,
      child: Container(
        margin: const EdgeInsets.only(right: 8),
        decoration: BoxDecoration(
          color: AppColors.fill,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: focused ? AppColors.primary : Colors.transparent,
            width: 1.5,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: SizedBox(
                width: double.infinity,
                child: character.avatarUrl.isEmpty
                    ? placeholder
                    : Image.network(
                        character.avatarUrl,
                        fit: BoxFit.cover,
                        cacheWidth: (MediaQuery.sizeOf(context).width *
                                0.4 *
                                MediaQuery.devicePixelRatioOf(context))
                            .round()
                            .clamp(64, 1024)
                            .toInt(),
                        errorBuilder: (_, __, ___) => placeholder,
                      ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(6, 6, 6, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.center,
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    width: double.infinity,
                    child: Text(
                      character.name,
                      textAlign: TextAlign.center,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: AppColors.text1,
                      ),
                    ),
                  ),
                  if (character.roleLabel.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    SizedBox(
                      width: double.infinity,
                      child: Text(
                        character.roleLabel,
                        textAlign: TextAlign.center,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12,
                          color: AppColors.text3,
                        ),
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

/// 人物详情弹层：点角色卡后展示更大的角色形象与身份。
class _CharacterDetailSheet extends StatelessWidget {
  const _CharacterDetailSheet({required this.character});

  final BookCharacter character;

  @override
  Widget build(BuildContext context) {
    final placeholder = Container(
      width: 112,
      height: 112,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: AppColors.fill,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Text(
        character.name.isEmpty ? '?' : character.name.substring(0, 1),
        style: const TextStyle(
          fontSize: 36,
          fontWeight: FontWeight.w600,
          color: AppColors.text3,
        ),
      ),
    );
    // 简介按「| / ｜」拆成段落：台账整理的描述本身是「外貌 / 性格 / 动机」等分句，
    // 整段铺开会糊成一团，这里一句一行并抬高行距。
    // AI 台账导出的是全角「｜」（如「外卖员｜沉默寡言｜…」），半角竖线也一并兼容。
    final introSegments = character.intro
        .split(RegExp(r'[|｜]'))
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    final introParagraphs =
        introSegments.isEmpty ? const <String>['暂无人物介绍'] : introSegments;
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.8,
      ),
      child: Container(
        decoration: const BoxDecoration(
          color: AppColors.card,
          borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
        ),
        child: SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (character.avatarUrl.isEmpty)
                  placeholder
                else
                  ClipRRect(
                    borderRadius: BorderRadius.circular(14),
                    child: Image.network(
                      character.avatarUrl,
                      width: 112,
                      height: 112,
                      fit: BoxFit.cover,
                      cacheWidth: (112 * MediaQuery.devicePixelRatioOf(context))
                          .round()
                          .clamp(1, 1024)
                          .toInt(),
                      errorBuilder: (_, __, ___) => placeholder,
                    ),
                  ),
                const SizedBox(height: 12),
                Text(
                  character.name,
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w600,
                    color: AppColors.text1,
                  ),
                ),
                if (character.roleLabel.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    character.roleLabel,
                    style: const TextStyle(fontSize: 13, color: AppColors.text3),
                  ),
                ],
                const SizedBox(height: 16),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: AppColors.primaryTint,
                    borderRadius: BorderRadius.circular(AppRadius.rSmall),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      for (int i = 0; i < introParagraphs.length; i++) ...[
                        if (i > 0) const SizedBox(height: 10),
                        Text(
                          introParagraphs[i],
                          style: const TextStyle(
                            fontSize: 13,
                            color: AppColors.text2,
                            height: 1.7,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 8),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
