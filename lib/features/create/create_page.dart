import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/network/api_exception.dart';
import '../../core/providers/auth_providers.dart';
import '../../core/router/auth_guard.dart';
import '../../core/router/route_paths.dart';
import '../../core/theme/app_colors.dart';
import '../../shared/widgets/common_views.dart';
import '../bookstore/widgets/bookstore_widgets.dart';
import 'data/author_work_models.dart';
import 'data/author_work_providers.dart';
import 'widgets/create_start_sheet.dart';

/// 创作入口（底部导航「创作」tab）。
///
/// 采用写作 App 书架范式：状态筛选 Tab + **三列网格**作品卡（封面 + 标题 + 状态），
/// 三列使同屏作品数更多，封面按海报 3:4 原比例展示，作品多时上下滑动浏览。
/// 右上角「新建」进入创建表单；点卡片进入作品工作台（章节 / 设置 / 发布）。
///
/// 数据走 A 套 /users/me/works（写作链路），状态由服务端按最新审核记录派生。
class CreatePage extends ConsumerStatefulWidget {
  const CreatePage({super.key});

  @override
  ConsumerState<CreatePage> createState() => _CreatePageState();
}

class _CreatePageState extends ConsumerState<CreatePage> {
  /// 状态筛选项（value 与 A 套 status 入参一致；all 表示不过滤）。
  static const List<({String value, String label})> _filters = [
    (value: 'all', label: '全部'),
    (value: 'draft', label: '草稿'),
    (value: 'published', label: '审核通过'),
    (value: 'reviewing', label: '审核中'),
    (value: 'revision', label: '待修改'),
    (value: 'rejected', label: '已驳回'),
  ];

  /// 网格列数（三列，同屏作品数更多）。
  static const int _columns = 3;
  static const int _pageSize = 12;

  String _status = 'all';
  int _pages = 1;

  /// 新建入口：AI 创作走 v3 资料流程，创作分镜需要先选作品，自己编辑走新建作品表单。
  Future<void> _showStartChoice(BuildContext context) async {
    final choice = await showCreateChoice(context);
    if (!context.mounted || choice == null) return;
    switch (choice) {
      case 'ai':
        context.push(RoutePath.aiCreate);
      case 'storyboard':
        // 分镜必须挂到已有作品的一个章节上（后端分镜目录按作品 + 章节存储），
        // 因此先让作者挑一部作品，再进入 AI 分镜页（与底部导航「创作」共用）。
        await pickWorkForStoryboard(context);
      default:
        context.push(RoutePath.workUpload);
    }
  }

  @override
  Widget build(BuildContext context) {
    // /create 根被有意排除在路由登录守卫外（避免拦截底部导航创作 tab），但本页数据来自
    // 需登录的 /users/me/works。此处做页面级兜底：未登录不监听列表 Provider、不发请求，
    // 页内引导登录；会话恢复中（unknown）按守卫契约视为可能已登录，先加载态等待，
    // 不误弹「登录已失效」。
    final auth = ref.watch(authControllerProvider);
    final authStatus = auth.status;
    final canCreate = auth.user?.authorCapability == true;
    final loggedIn = authStatus == AuthStatus.authenticated;
    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        title: const Text('我的作品'),
        actions: [
          // 新建入口仅对已开通创作能力的用户展示：先选 AI 创作或自己编辑。
          if (loggedIn && canCreate)
            TextButton.icon(
              onPressed: () => _showStartChoice(context),
              icon: const Icon(Icons.add, size: 20),
              label: const Text('新建'),
            ),
        ],
      ),
      body: Stack(
        children: [
          switch (authStatus) {
            // 会话恢复中：不请求、不引导，等 /auth/me 定论。
            AuthStatus.unknown => const LoadingView(message: '加载中'),
            // 游客：页内登录引导，不离开创作 tab；登录成功由 RouteIntent 回跳本页。
            AuthStatus.unauthenticated => _LoginPrompt(
                onLogin: () => AuthGuard.requireLogin(context, ref,
                    target: RoutePath.create),
              ),
            // 未开通或被关闭能力：阻断创作并引导申请。
            AuthStatus.authenticated when !canCreate => Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text('请先申请开通创作者能力'),
                    const SizedBox(height: 16),
                    FilledButton(
                      onPressed: () => context.push(RoutePath.creatorApply),
                      child: const Text('去申请'),
                    ),
                  ],
                ),
              ),
            AuthStatus.authenticated => Column(
                children: [
                  _FilterBar(
                    filters: _filters,
                    selected: _status,
                    onChanged: (value) {
                      if (value == _status) return;
                      setState(() {
                        _status = value;
                        _pages = 1;
                      });
                    },
                  ),
                  Expanded(
                    child: ref
                        .watch(myWorksPageProvider(
                            (status: _status, page: 1, pageSize: _pageSize)))
                        .when(
                          loading: () => const LoadingView(message: '加载中'),
                          error: (error, _) => ErrorView(
                            message: error is ApiException
                                ? error.message
                                : '加载失败，请稍后重试',
                            onRetry: () => ref.invalidate(myWorksPageProvider((
                              status: _status,
                              page: 1,
                              pageSize: _pageSize
                            ))),
                          ),
                          data: (page) => _buildGrid(page.list, page.total),
                        ),
                  ),
                ],
              ),
          },
        ],
      ),
    );
  }

  Widget _buildGrid(List<AuthorWorkItem> firstPage, int total) {
    if (firstPage.isEmpty) {
      return const _EmptyWorks();
    }
    final works = {for (final work in firstPage) work.workId: work};
    var loading = false;
    var failed = false;
    var hasMore = works.length < total;
    for (var page = 2; page <= _pages && hasMore; page++) {
      final next = ref.watch(myWorksPageProvider(
          (status: _status, page: page, pageSize: _pageSize)));
      loading = next.isLoading;
      failed = next.hasError;
      final rows = next.valueOrNull?.list;
      if (rows == null) break;
      for (final work in rows) {
        works[work.workId] = work;
      }
      hasMore = rows.isNotEmpty && works.length < total;
    }
    final cards = works.values.toList();
    void loadMore() {
      if (loading || !hasMore) return;
      if (failed) {
        ref.invalidate(myWorksPageProvider(
            (status: _status, page: _pages, pageSize: _pageSize)));
      } else {
        setState(() => _pages++);
        loading = true;
      }
    }

    return RefreshIndicator(
      onRefresh: () async {
        setState(() => _pages = 1);
        await WidgetsBinding.instance.endOfFrame;
        if (!mounted) return;
        ref.invalidate(myWorksPageProvider);
        await ref.read(
            myWorksPageProvider((status: _status, page: 1, pageSize: _pageSize))
                .future);
      },
      child: LayoutBuilder(
        builder: (context, constraints) {
          // 列宽由可用宽度均分：去掉网格左右内边距（12*2）与列间距（8*(列数-1)）。
          final itemWidth =
              (constraints.maxWidth - 24 - 8 * (_columns - 1)) / _columns;
          // 封面按海报原始比例（3:4）定高，避免 BoxFit.cover 裁掉海报上下内容。
          final itemHeight = itemWidth / _kCoverAspect + _kCardTextHeight;
          return NotificationListener<ScrollUpdateNotification>(
            onNotification: (notification) {
              if (!failed && notification.metrics.extentAfter < 160) loadMore();
              return false;
            },
            child: CustomScrollView(
              key: ValueKey(_status),
              physics: const AlwaysScrollableScrollPhysics(),
              slivers: [
                SliverPadding(
                  padding: const EdgeInsets.all(12),
                  sliver: SliverGrid.builder(
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: _columns,
                      crossAxisSpacing: 8,
                      mainAxisSpacing: 10,
                      mainAxisExtent: itemHeight,
                    ),
                    itemCount: cards.length,
                    itemBuilder: (context, index) {
                      final work = cards[index];
                      return _WorkCard(
                        work: work,
                        onTap: () => context.push(RoutePath.workWorkspaceUrl(
                          workId: work.workId,
                          title: work.title,
                        )),
                      );
                    },
                  ),
                ),
                if (hasMore)
                  SliverToBoxAdapter(
                    child: Center(
                      child: loading
                          ? const Padding(
                              padding: EdgeInsets.all(12),
                              child: CircularProgressIndicator(),
                            )
                          : TextButton(
                              onPressed: loadMore,
                              child: Text(failed ? '加载失败，点击重试' : '加载更多'),
                            ),
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// 状态筛选条（横向可滚动标签）。
class _FilterBar extends StatelessWidget {
  const _FilterBar({
    required this.filters,
    required this.selected,
    required this.onChanged,
  });

  final List<({String value, String label})> filters;
  final String selected;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            for (final filter in filters)
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: ChoiceChip(
                  label: Text(filter.label),
                  selected: selected == filter.value,
                  onSelected: (_) => onChanged(filter.value),
                  labelStyle: TextStyle(
                    fontSize: 13,
                    color: selected == filter.value
                        ? AppColors.text1
                        : AppColors.text2,
                  ),
                  selectedColor: AppColors.primaryTint,
                  backgroundColor: AppColors.card,
                  side: BorderSide(
                    color: selected == filter.value
                        ? AppColors.primary
                        : AppColors.divider,
                  ),
                  showCheckmark: false,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// 封面下方文字区预留高度（标题行 + 状态行 + 内边距）。
const double _kCardTextHeight = 56;

/// 封面宽高比：与上传海报的 3:4 原图一致，避免 BoxFit.cover 裁掉上下内容。
const double _kCoverAspect = 3 / 4;

/// 网格作品卡：封面上，标题与「状态角标」在下。
class _WorkCard extends StatelessWidget {
  const _WorkCard({
    required this.work,
    required this.onTap,
  });

  final AuthorWorkItem work;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final title = work.title.isEmpty ? '未命名作品' : work.title;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppRadius.r),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: AppColors.card,
          borderRadius: BorderRadius.circular(AppRadius.r),
          boxShadow: AppColors.cardShadow,
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(AppRadius.r),
          child: LayoutBuilder(
            builder: (context, constraints) {
              // 卡片高度固定，封面吃掉文字区之外的全部高度，不写死尺寸也不溢出。
              final coverHeight = (constraints.maxHeight - _kCardTextHeight)
                  .clamp(48.0, constraints.maxHeight);
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // 封面铺满卡片宽度，圆角交给外层 ClipRRect，避免出现双层圆角。
                  WorkCover(
                    url: work.cover ?? '',
                    title: title,
                    width: constraints.maxWidth,
                    height: coverHeight,
                    radius: 0,
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(8, 8, 8, 6),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: AppColors.text1,
                          ),
                        ),
                        const SizedBox(height: 4),
                        // 标签墙体系下作品不再有分类，此处只展示审核派生状态角标。
                        _StatusBadge(
                            status: work.status, shelfStatus: work.shelfStatus),
                      ],
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

/// 状态角标（审核派生状态）：不同状态用语义色区分，便于一眼掌握作品进度。
class _StatusBadge extends StatelessWidget {
  const _StatusBadge({required this.status, this.shelfStatus = ''});

  final String status;
  final String shelfStatus;

  @override
  Widget build(BuildContext context) {
    final onShelf = status == 'published' && shelfStatus == 'on_shelf';
    final label = status == 'published'
        ? (onShelf ? '已上架' : '审核通过，待上架')
        : workStatusLabel(status);
    final color = switch (status) {
      'published' => onShelf ? AppColors.success : AppColors.warning,
      'reviewing' => AppColors.warning,
      'revision' => AppColors.warning,
      'rejected' => AppColors.danger,
      _ => AppColors.text3,
    };
    return Align(
      alignment: Alignment.centerLeft,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
        decoration: BoxDecoration(
          color: color.withOpacity(0.12),
          borderRadius: BorderRadius.circular(4),
        ),
        child: Text(
          label,
          style: TextStyle(fontSize: 10, color: color),
        ),
      ),
    );
  }
}

/// 空态：尚无作品时引导新建。
///
/// 新建主入口统一保留在 AppBar「新建」（空态 / 有作品态一致，有作品时唯一入口就在
/// AppBar）；此处不再重复放置右下角 FAB，避免同一页面出现两个新建入口。
class _EmptyWorks extends StatelessWidget {
  const _EmptyWorks();

  @override
  Widget build(BuildContext context) {
    return const EmptyView(
      message: '还没有作品，点击右上角「新建」开始创作',
      icon: Icons.menu_book_outlined,
    );
  }
}

/// 游客态页内登录引导。
///
/// /create 根被有意排除在路由登录守卫外（见 [ProtectedRoutes] 注释），以保留底部导航
/// 创作 tab 可进入；但本页数据来自需登录的 /users/me/works，故游客不再直接发请求，
/// 而是在此引导登录。点击走统一守卫 [AuthGuard.requireLogin]，回跳意图指向本页，
/// 登录成功后由 resolvePostLoginTarget 以 go 切回创作分支并刷新列表。
class _LoginPrompt extends StatelessWidget {
  const _LoginPrompt({required this.onLogin});

  final VoidCallback onLogin;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.person_outline, size: 56, color: AppColors.text3),
          const SizedBox(height: 12),
          const Text('登录后查看我的作品', style: TextStyle(color: AppColors.text3)),
          const SizedBox(height: 16),
          FilledButton(
            onPressed: onLogin,
            child: const Text('去登录'),
          ),
        ],
      ),
    );
  }
}
