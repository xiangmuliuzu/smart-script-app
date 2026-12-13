import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/router/route_paths.dart';
import '../../../core/services/native_image_picker.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/app_toast.dart';
import '../../../shared/widgets/common_views.dart';
import '../../ai/ai_quota_dialog.dart';
import '../../bookstore/widgets/bookstore_widgets.dart';
import '../../welfare/data/welfare_providers.dart';
import '../data/author_work_models.dart';
import '../data/author_work_providers.dart';
import '../data/blueprint_providers.dart';
import '../data/chapter_meta_models.dart';
import '../data/create_providers.dart';
import '../data/work_gen_job_models.dart';
import '../widgets/work_chapter_tab.dart';
import '../widgets/work_publish_tab.dart';
import '../widgets/work_settings_tab.dart';
import '../widgets/work_storyboard_tab.dart';

/// 作品工作台（v3）。
///
/// - 顶部作品卡：封面 + 标题 + 状态 + 字数 / 章节数，并提供「作品资料」「设置」入口；
/// - 章节 Tab：按章展示进度（概要已定 / 待定概要 / 已写 X 字），点章进入创作页；
///   新建章节统一走底部「＋ 新建章节」：优先让 AI 依据作品资料生成本章概要后落库
///   （显式递增 chapterNo），积分不足或 AI 失败时降级为空白章节，不阻断手工写作；
/// - 保留「分镜 / 设置 / 发布（含版本管理）」等原有能力。
///
/// 单一数据源：A 套 `GET /users/me/works/{workId}` + `chapter-meta`；
/// 章节资料在章节页维护，工作台只读取展示状态。
class WorkWorkspacePage extends ConsumerStatefulWidget {
  const WorkWorkspacePage({super.key, required this.workId, this.title});

  final int workId;

  /// 列表页透传的标题，用于详情加载完成前的 AppBar 占位。
  final String? title;

  @override
  ConsumerState<WorkWorkspacePage> createState() => _WorkWorkspacePageState();
}

class _WorkWorkspacePageState extends ConsumerState<WorkWorkspacePage>
    with TickerProviderStateMixin {
  late final TabController _tabController;
  bool _creatingChapter = false;
  WorkGenJob? _genJob;
  Timer? _genJobTimer;
  int _lastJobDone = -1;
  bool _jobDismissed = false;
  bool _backfillingMeta = false;
  int _backfillDone = 0;
  int _backfillTotal = 0;
  bool _coverBusy = false;
  String _coverBusyLabel = '';

  /// 封面体积上限（与后端 multipart 10MB 限制留出余量）。
  static const int _coverMaxBytes = 5 * 1024 * 1024;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 4, vsync: this);
    unawaited(_loadGenJob());
  }

  @override
  void dispose() {
    _genJobTimer?.cancel();
    _tabController.dispose();
    super.dispose();
  }

  /// 读取最近一条批量生成任务：资料确认后一键生成会在这里显示后台进度。
  Future<void> _loadGenJob() async {
    try {
      final job =
          await ref.read(authorWorkRepositoryProvider).latestGenJob(widget.workId);
      if (!mounted) return;
      final doneChanged = job != null && job.doneCount != _lastJobDone;
      if (doneChanged) {
        _lastJobDone = job.doneCount;
        ref.invalidate(authorWorkCatalogProvider(widget.workId));
        ref.invalidate(workChapterMetaProvider(widget.workId));
        // 后台队列每推一集都扣积分：同步刷新福利中心/创作页的积分缓存，
        // 否则生成完毕返回上一页看到的仍是旧余额（要重启 App 才更新）。
        ref.invalidate(welfareAssetProvider);
        ref.invalidate(pointsBalanceProvider);
      }
      setState(() => _genJob = job);
      if (job != null && job.isActive) {
        _scheduleGenJobPoll();
      } else {
        _genJobTimer?.cancel();
        _genJobTimer = null;
      }
    } catch (_) {
      // 进度读取失败不影响工作台主流程，下一轮定时器会重试。
    }
  }

  void _scheduleGenJobPoll() {
    if (_genJobTimer != null) return;
    _genJobTimer = Timer.periodic(const Duration(seconds: 3), (_) {
      _loadGenJob();
    });
  }

  /// 「＋ 新建章节」：优先 AI 起草本章概要；AI 不可用（积分不足 / 失败）时
  /// 降级为空白章节，保证无积分作者也能继续手工写作；显式传递增 chapterNo。
  Future<void> _newChapter(AuthorWorkDetail detail) async {
    if (_creatingChapter) return;
    if (!detail.work.editable) {
      showAppToast(context, '作品审核中或没有编辑权限，暂不能新建章节');
      return;
    }
    var nextNo = 1;
    for (final chapter in detail.chapters) {
      if (chapter.chapterNo >= nextNo) nextNo = chapter.chapterNo + 1;
    }
    final quota = ref.read(welfareAssetProvider).valueOrNull;
    // 积分不足：先说明再降级建空白章（不弹「去赚积分」拦路弹窗，避免封死建章）。
    final noQuota = quota != null && quota.points.balance == 0;
    if (noQuota) {
      showAppToast(context, '积分不足，本次新建空白章节，可稍后用 AI 起草概要');
    }
    setState(() => _creatingChapter = true);
    final repo = ref.read(blueprintRepositoryProvider);
    ChapterDraftResult? draft;
    if (!noQuota) {
      try {
        draft = await repo.draftChapter(
          workId: widget.workId,
          chapterNo: nextNo,
        );
      } on ApiException catch (e) {
        if (!mounted) return;
        if (isQuotaInsufficientError(e)) {
          showAppToast(context, '积分不足，本次新建空白章节，可稍后用 AI 起草概要');
        } else {
          showAppToast(context, 'AI 生成失败，将新建空白章节。${e.message}');
        }
      } catch (_) {
        if (mounted) showAppToast(context, 'AI 生成失败，将新建空白章节');
      }
    }
    if (!mounted) return;
    final title = draft?.title.trim().isNotEmpty == true
        ? draft!.title.trim()
        : '第 $nextNo 章';
    final summary = draft?.summary ?? '';
    try {
      final chapterId = await ref.read(authorWorkRepositoryProvider).addChapter(
            widget.workId,
            chapterNo: nextNo,
            chapterTitle: title.length > 100 ? title.substring(0, 100) : title,
            summary: summary,
          );
      if (draft != null && !draft.meta.isEmpty) {
        try {
          await repo.saveChapterMeta(widget.workId, nextNo, draft.meta);
        } catch (_) {
          // 本章资料保存失败不影响章节本身，可在章节页「AI 整理」重试。
        }
      }
      ref.invalidate(authorWorkCatalogProvider(widget.workId));
      ref.invalidate(workChapterMetaProvider(widget.workId));
      ref.invalidate(welfareAssetProvider);
      if (!mounted) return;
      showAppToast(context, draft?.hasDraft == true
          ? '第 $nextNo 章概要已生成，可继续创作'
          : '已新建第 $nextNo 章，可手动填写概要');
      await context.push(RoutePath.chapterWriteUrl(
        workId: widget.workId,
        chapterId: chapterId,
      ));
    } on ApiException catch (e) {
      if (mounted) showAppToast(context, '新建章节失败：${e.message}');
    } catch (_) {
      if (mounted) showAppToast(context, '新建章节失败，请稍后重试');
    } finally {
      if (mounted) setState(() => _creatingChapter = false);
    }
  }

  /// 一键生成只落了正文、没写本章资料的章节（旧后端或单集整理失败时会出现）。
  ///
  /// 判定必须同时满足「有正文」和「人物/物品/关系全空」，避免把刚建的空章算进来。
  List<AuthorChapterItem> _missingMetaChapters(
    AuthorWorkDetail detail,
    ChapterMetaTable metas,
  ) {
    return detail.chapters
        .where((chapter) =>
            (chapter.wordCount > 0 || chapter.content.trim().isNotEmpty) &&
            metas.of(chapter.chapterNo).isEmpty)
        .toList(growable: false);
  }

  /// 逐集补写本章资料：调用后端既有 `AI 整理` 接口，不重写正文。
  ///
  /// 旧部署版本的一键生成不会自动整理人物/物品/关系；这里让作者显式确认后补齐，
  /// 避免直接把「资料为空」留给读者看到。中途积分不足或失败时保留已补齐的章节。
  Future<void> _backfillMeta(List<AuthorChapterItem> missing) async {
    if (_backfillingMeta || missing.isEmpty) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('补齐本章资料'),
        content: Text(
          '将按正文逐集整理 ${missing.length} 集的出场人物、物品与关系，'
          '每集约消耗一次 AI 额度。是否继续？',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('开始补齐'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    final repo = ref.read(blueprintRepositoryProvider);
    var success = 0;
    var failure = '';
    setState(() {
      _backfillingMeta = true;
      _backfillDone = 0;
      _backfillTotal = missing.length;
    });
    for (final chapter in missing) {
      try {
        await repo.organizeChapterMeta(
          workId: widget.workId,
          chapterNo: chapter.chapterNo,
          instruction: '只整理本章实际出场的人物、物品与关系，不要新增作品名单外的人物或道具。',
        );
        success++;
      } on ApiException catch (e) {
        failure = isQuotaInsufficientError(e)
            ? '积分不足，已停止补齐'
            : '第 ${chapter.chapterNo} 章整理失败：${e.message}';
        break;
      } catch (_) {
        failure = '第 ${chapter.chapterNo} 章整理失败，请稍后重试';
        break;
      } finally {
        if (mounted) {
          setState(() => _backfillDone = success);
        }
      }
    }
    if (!mounted) return;
    ref.invalidate(workChapterMetaProvider(widget.workId));
    ref.invalidate(welfareAssetProvider);
    setState(() => _backfillingMeta = false);
    if (failure.isEmpty) {
      showAppToast(context, '已补齐 $success 集本章资料');
    } else {
      showAppToast(context, '已补齐 $success/${missing.length} 集：$failure');
    }
  }

  @override
  Widget build(BuildContext context) {
    // 预先订阅一次积分：新建章节时要即时判断「积分不足 → 降级空白章」，
    // 只在点击时 ref.read 会拿到首次的 loading 态。
    ref.watch(welfareAssetProvider);
    final detailAsync = ref.watch(authorWorkCatalogProvider(widget.workId));
    final metas = ref.watch(workChapterMetaProvider(widget.workId)).valueOrNull ??
        ChapterMetaTable.empty;
    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        title: Text(detailAsync.valueOrNull?.work.title.isNotEmpty == true
            ? detailAsync.value!.work.title
            : (widget.title?.isNotEmpty == true ? widget.title! : '作品工作台')),
        actions: [
          TextButton.icon(
            onPressed: () {
              final title = detailAsync.valueOrNull?.work.title ??
                  widget.title ??
                  '';
              context.push(RoutePath.workVersionsUrl(
                widget.workId,
                title: title,
              ));
            },
            style: TextButton.styleFrom(
              foregroundColor: AppColors.text1,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              visualDensity: VisualDensity.compact,
            ),
            icon: const Icon(Icons.history_outlined, size: 18),
            label: const Text(
              '版本管理',
              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
            ),
          ),
        ],
      ),
      body: detailAsync.when(
        loading: () => const LoadingView(message: '加载中'),
        error: (error, _) => ErrorView(
          message: error is ApiException ? error.message : '加载失败，请稍后重试',
          onRetry: () => ref.invalidate(authorWorkCatalogProvider(widget.workId)),
        ),
        data: (detail) => _buildBody(detail, metas),
      ),
    );
  }

  /// 点击顶部封面：弹出更换封面菜单（本地选图 / AI 生成封面），完成后直接保存生效。
  Future<void> _openCoverActions(AuthorWorkDetail detail) async {
    if (_coverBusy) return;
    final work = detail.work;
    if (!work.editable) {
      showAppToast(context, '作品审核中，暂不可修改封面');
      return;
    }
    final action = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: AppColors.card,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (ctx) => SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: AppColors.divider,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              const SizedBox(height: 14),
              const Text(
                '更换作品封面',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  color: AppColors.text1,
                ),
              ),
              const SizedBox(height: 14),
              _CoverActionTile(
                icon: Icons.photo_library_outlined,
                title: '从相册选择封面',
                subtitle: '支持本地图片，大小不超过 5MB',
                onTap: () => Navigator.of(ctx).pop('pick'),
              ),
              const SizedBox(height: 10),
              _CoverActionTile(
                icon: Icons.auto_awesome,
                title: 'AI 生成封面',
                subtitle: '根据书名、简介与画风生成 · 消耗 50 积分',
                onTap: () => Navigator.of(ctx).pop('ai'),
              ),
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: TextButton(
                  onPressed: () => Navigator.of(ctx).pop(),
                  style: TextButton.styleFrom(
                    minimumSize: const Size.fromHeight(44),
                    backgroundColor: AppColors.fill,
                    foregroundColor: AppColors.text2,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  child: const Text('取消'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (!mounted || action == null) return;
    if (action == 'pick') {
      await _pickAndSaveCover(work);
    } else if (action == 'ai') {
      await _generateAndSaveCover(work);
    }
  }

  Future<void> _pickAndSaveCover(AuthorWorkItem work) async {
    if (_coverBusy) return;
    setState(() {
      _coverBusy = true;
      _coverBusyLabel = '上传中';
    });
    try {
      final picked = await NativeImagePicker.pickImage();
      if (picked == null) return;
      if (picked.sizeInBytes > _coverMaxBytes) {
        if (mounted) showAppToast(context, '封面不能超过 5MB');
        return;
      }
      final url = await ref.read(createRepositoryProvider).uploadCoverBytes(
            bytes: picked.bytes,
            filename: picked.filename,
          );
      await ref.read(authorWorkRepositoryProvider).updateWorkBase(
            work.workId,
            title: work.title,
            cover: url,
          );
      ref.invalidate(authorWorkDetailProvider(work.workId));
      ref.invalidate(authorWorkCatalogProvider(work.workId));
      ref.invalidate(myWorksPageProvider);
      if (mounted) showAppToast(context, '封面已更新');
    } on NativeImageException catch (e) {
      if (mounted) showAppToast(context, e.message);
    } on ApiException catch (e) {
      if (mounted) showAppToast(context, e.message);
    } catch (_) {
      if (mounted) showAppToast(context, '封面上传失败，请稍后重试');
    } finally {
      if (mounted) {
        setState(() {
          _coverBusy = false;
          _coverBusyLabel = '';
        });
      }
    }
  }

  Future<void> _generateAndSaveCover(AuthorWorkItem work) async {
    if (_coverBusy) return;
    setState(() {
      _coverBusy = true;
      _coverBusyLabel = '生成中';
    });
    try {
      var artStyle = '';
      try {
        final blueprint = await ref
            .read(blueprintRepositoryProvider)
            .loadBlueprint(work.workId, work: work);
        artStyle = blueprint.storyCore.narrativeStyle;
      } catch (_) {
        // 没有资料会话或读取失败不阻塞封面生成，只是少了叙事风格。
      }
      final url = await ref.read(blueprintImageServiceProvider).generateCover(
            title: work.title,
            summary: work.summary ?? '',
            style: artStyle,
          );
      await ref.read(authorWorkRepositoryProvider).updateWorkBase(
            work.workId,
            title: work.title,
            cover: url,
          );
      ref.invalidate(authorWorkDetailProvider(work.workId));
      ref.invalidate(authorWorkCatalogProvider(work.workId));
      ref.invalidate(myWorksPageProvider);
      ref.invalidate(welfareAssetProvider);
      ref.invalidate(pointsBalanceProvider);
      if (mounted) showAppToast(context, 'AI 封面已生成并更新');
    } on ApiException catch (e) {
      if (mounted) showAppToast(context, e.message);
    } catch (_) {
      if (mounted) showAppToast(context, '封面生成失败，请稍后重试');
    } finally {
      if (mounted) {
        setState(() {
          _coverBusy = false;
          _coverBusyLabel = '';
        });
      }
    }
  }

  Widget _buildBody(AuthorWorkDetail detail, ChapterMetaTable metas) {
    return Column(
      children: [
        _WorkHeader(
          work: detail.work,
          shelfStatus: detail.shelfStatus,
          chapterCount: detail.chapters.length,
          coverBusy: _coverBusy,
          coverBusyLabel: _coverBusyLabel,
          onEditCover: () => _openCoverActions(detail),
          onOpenBlueprint: () => context.push(RoutePath.aiBlueprintUrl(
            workId: widget.workId,
            title: detail.work.title,
            fromWorkspace: true,
          )),
          onOpenSettings: () => _tabController.animateTo(2),
        ),
        if (!_jobDismissed && _genJob != null && (_genJob!.isActive || _genJob!.isPaused))
          _WorkGenJobBanner(
            job: _genJob!,
            onDismiss: () => setState(() => _jobDismissed = true),
          ),
        if (_genJob?.isSucceeded == true)
          Builder(builder: (context) {
            final missing = _missingMetaChapters(detail, metas);
            if (missing.isEmpty) return const SizedBox.shrink();
            return _MissingMetaBanner(
              count: missing.length,
              busy: _backfillingMeta,
              done: _backfillDone,
              total: _backfillTotal,
              onRepair: () => _backfillMeta(missing),
            );
          }),
        Material(
          color: AppColors.card,
          child: TabBar(
            controller: _tabController,
            labelColor: AppColors.text1,
            unselectedLabelColor: AppColors.text2,
            indicatorColor: AppColors.primary,
            indicatorSize: TabBarIndicatorSize.label,
            tabs: const [
              Tab(text: '章节'),
              Tab(text: '分镜'),
              Tab(text: '设置'),
              Tab(text: '发布'),
            ],
          ),
        ),
        Expanded(
          child: TabBarView(
            controller: _tabController,
            children: [
              _ChaptersPanel(
                workId: widget.workId,
                detail: detail,
                metas: metas,
                creating: _creatingChapter,
                onNewChapter: () => _newChapter(detail),
              ),
              WorkStoryboardTab(
                workId: widget.workId,
                editable: detail.work.editable,
                hasChapters: detail.chapters.isNotEmpty,
              ),
              WorkSettingsTab(detail: detail),
              WorkPublishTab(workId: widget.workId, detail: detail),
            ],
          ),
        ),
      ],
    );
  }
}

/// 一键生成后「本章资料」为空的修复入口。
///
/// 只负责提示和触发补写，不自动扣积分；作者点「补齐」并二次确认后才逐集调用 AI。
class _MissingMetaBanner extends StatelessWidget {
  const _MissingMetaBanner({
    required this.count,
    required this.busy,
    required this.done,
    required this.total,
    required this.onRepair,
  });

  final int count;
  final bool busy;
  final int done;
  final int total;
  final VoidCallback onRepair;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 10, 12, 2),
      padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
      decoration: BoxDecoration(
        color: const Color(0xFFFFF7E8),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFFF0D9A8)),
      ),
      child: Row(
        children: [
          const Icon(Icons.auto_awesome, size: 18, color: Color(0xFFB7791F)),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  busy
                      ? '正在补齐本章资料 $done/$total'
                      : '$count 集缺少本章资料',
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: Color(0xFF8A5A12),
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  busy
                      ? '按正文逐集整理人物、物品与关系，请勿离开'
                      : '一键生成只落了正文，出场人物 / 物品 / 关系还没写入',
                  style: const TextStyle(fontSize: 11, color: Color(0xFF8A5A12)),
                ),
              ],
            ),
          ),
          TextButton(
            onPressed: busy ? null : onRepair,
            child: Text(busy ? '补齐中…' : '补齐'),
          ),
        ],
      ),
    );
  }
}

/// 章节面板：章节列表 + 唯一的「＋ 新建章节」入口 + 底部说明。
///
/// 新建章节只保留底部整宽按钮这一个入口（取消右下角 FAB，避免与底部按钮重复、
/// 遮住最后一条章节）。按钮固定在面板底部，空目录时同样可见。
class _ChaptersPanel extends StatefulWidget {
  const _ChaptersPanel({
    required this.workId,
    required this.detail,
    required this.metas,
    required this.creating,
    required this.onNewChapter,
  });

  final int workId;
  final AuthorWorkDetail detail;
  final ChapterMetaTable metas;
  final bool creating;
  final VoidCallback onNewChapter;

  @override
  State<_ChaptersPanel> createState() => _ChaptersPanelState();
}

class _ChaptersPanelState extends State<_ChaptersPanel>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return Column(
      children: [
        Expanded(
          child: WorkChapterTab(
            workId: widget.workId,
            chapters: widget.detail.chapters,
            editable: widget.detail.work.editable,
            metas: widget.metas,
          ),
        ),
        Container(
          color: AppColors.card,
          padding: EdgeInsets.fromLTRB(
              16, 10, 16, 10 + MediaQuery.of(context).padding.bottom),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (widget.detail.chapters.isNotEmpty)
                const Padding(
                  padding: EdgeInsets.only(bottom: 8),
                  child: Text(
                    '分镜和本章资料跟着章节走，不再和章节平级。',
                    style: TextStyle(fontSize: 11.5, color: AppColors.text3),
                  ),
                ),
              if (widget.detail.work.editable)
                FilledButton.icon(
                  onPressed: widget.creating ? null : widget.onNewChapter,
                  icon: const Icon(Icons.add, size: 18),
                  label: Text(widget.creating ? '正在生成…' : '新建章节'),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// 顶部作品卡：封面（点击可更换/AI生成）+ 标题 + 状态徽标 + 字数 / 章节数 + 资料 / 设置入口。
class _WorkHeader extends StatelessWidget {
  const _WorkHeader({
    required this.work,
    required this.shelfStatus,
    required this.chapterCount,
    required this.coverBusy,
    required this.coverBusyLabel,
    required this.onEditCover,
    required this.onOpenBlueprint,
    required this.onOpenSettings,
  });

  final AuthorWorkItem work;
  final String? shelfStatus;
  final int chapterCount;
  final bool coverBusy;
  final String coverBusyLabel;
  final VoidCallback onEditCover;
  final VoidCallback onOpenBlueprint;
  final VoidCallback onOpenSettings;

  @override
  Widget build(BuildContext context) {
    final meta = <String>[
      '${work.wordCount} 字',
      '$chapterCount 章',
      if (work.updateTime != null && work.updateTime!.isNotEmpty)
        '更新于 ${_shortDate(work.updateTime!)}',
    ].join(' · ');
    return Container(
      color: AppColors.card,
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          GestureDetector(
            onTap: (work.editable && !coverBusy) ? onEditCover : null,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: SizedBox(
                width: 86,
                height: 120,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    WorkCover(
                        url: work.cover ?? '',
                        title: work.title,
                        width: 86,
                        height: 120),
                    if (coverBusy)
                      Container(
                        color: const Color(0x99000000),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            const SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            ),
                            if (coverBusyLabel.isNotEmpty) ...[
                              const SizedBox(height: 6),
                              Text(
                                coverBusyLabel,
                                style: const TextStyle(
                                  fontSize: 11,
                                  color: Colors.white,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ],
                          ],
                        ),
                      )
                    else if (work.editable)
                      Positioned(
                        left: 0,
                        right: 0,
                        bottom: 0,
                        child: Container(
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          decoration: const BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [
                                Color(0x00000000),
                                Color(0xB3000000),
                              ],
                            ),
                          ),
                          child: const Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(Icons.camera_alt_outlined,
                                  size: 11, color: Colors.white),
                              SizedBox(width: 3),
                              Text(
                                '更换封面',
                                style: TextStyle(
                                  fontSize: 10.5,
                                  color: Colors.white,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        work.title.isEmpty ? '未命名作品' : work.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w700,
                          color: AppColors.text1,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    _StatusBadge(
                        status: work.status,
                        shelfStatus: shelfStatus ?? work.shelfStatus),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  meta,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12, color: AppColors.text3),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    _HeaderButton(
                        label: '作品资料', onTap: onOpenBlueprint),
                    const SizedBox(width: 8),
                    _HeaderButton(label: '设置', onTap: onOpenSettings),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  static String _shortDate(String raw) {
    final text = raw.trim();
    if (text.length >= 16) return text.substring(5, 16);
    return text;
  }
}

class _WorkGenJobBanner extends StatelessWidget {
  const _WorkGenJobBanner({required this.job, required this.onDismiss});

  final WorkGenJob job;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final paused = job.isPaused;
    final queued = job.status == 'queued';
    final percent = (job.ratio * 100).floor();
    final statusText = paused
        ? (job.lastError.isEmpty ? '生成已暂停，可继续生成' : job.lastError)
        : queued
            ? '已提交，正在准备创作台账…'
            : job.currentNo > 0
                ? '正在写第 ${job.currentNo} 集'
                : 'AI 正在逐集生成，关掉页面也会在后台继续';
    final sub = paused
        ? '${job.doneCount}/${job.total} 集完成'
        : '${job.doneCount}/${job.total} 集完成 · 后台逐集生成，可离开此页';
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 0, 12, 8),
      padding: const EdgeInsets.fromLTRB(12, 10, 6, 10),
      decoration: BoxDecoration(
        color: AppColors.warning.withOpacity(0.08),
        borderRadius: BorderRadius.circular(AppRadius.rSmall),
        border: Border.all(color: AppColors.warning.withOpacity(0.25)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.auto_awesome, size: 18, color: AppColors.warning),
              const SizedBox(width: 8),
              const Text(
                'AI 批量生成',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: AppColors.text1,
                ),
              ),
              const SizedBox(width: 8),
              Text(
                '${job.doneCount}/${job.total} 集',
                style: const TextStyle(fontSize: 11, color: AppColors.text3),
              ),
              const Spacer(),
              Text(
                '$percent%',
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: AppColors.warning,
                ),
              ),
              IconButton(
                onPressed: onDismiss,
                icon: const Icon(Icons.close, size: 16, color: AppColors.text3),
                visualDensity: VisualDensity.compact,
                tooltip: '收起进度（后台继续生成）',
              ),
            ],
          ),
          const SizedBox(height: 4),
          ClipRRect(
            borderRadius: BorderRadius.circular(3),
            child: LinearProgressIndicator(
              value: job.ratio,
              minHeight: 6,
              backgroundColor: AppColors.fill,
              valueColor:
                  const AlwaysStoppedAnimation<Color>(AppColors.warning),
            ),
          ),
          const SizedBox(height: 5),
          Text(
            '$statusText${job.currentNo > 0 && job.currentTitle.isNotEmpty ? '《${job.currentTitle}》' : ''}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 11, color: AppColors.text2),
          ),
          const SizedBox(height: 2),
          Text(
            sub,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 11, color: AppColors.text3),
          ),
        ],
      ),
    );
  }
}

class _HeaderButton extends StatelessWidget {
  const _HeaderButton({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        height: 30,
        padding: const EdgeInsets.symmetric(horizontal: 14),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(AppRadius.rSmall),
          border: Border.all(color: AppColors.divider),
        ),
        child: Text(label,
            style: const TextStyle(fontSize: 12.5, color: AppColors.text2)),
      ),
    );
  }
}

class _StatusBadge extends StatelessWidget {
  const _StatusBadge({required this.status, this.shelfStatus = ''});

  final String status;
  final String shelfStatus;

  @override
  Widget build(BuildContext context) {
    final onShelf = status == 'published' && shelfStatus == 'on_shelf';
    final label =
        status == 'published' ? (onShelf ? '已上架' : '审核通过，待上架') : workStatusLabel(status);
    final color = switch (status) {
      'draft' => AppColors.text3,
      'reviewing' => AppColors.warning,
      'published' => onShelf ? AppColors.success : AppColors.warning,
      'revision' || 'rejected' => AppColors.danger,
      _ => AppColors.text3,
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        label,
        style: const TextStyle(fontSize: 11, color: Colors.white),
      ),
    );
  }
}

/// 底部更换封面操作项卡片。
class _CoverActionTile extends StatelessWidget {
  const _CoverActionTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppColors.fill,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
          child: Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: AppColors.card,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(icon, size: 20, color: AppColors.primary),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w600,
                        color: AppColors.text1,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: const TextStyle(
                        fontSize: 12,
                        color: AppColors.text3,
                      ),
                    ),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right, size: 18, color: AppColors.text3),
            ],
          ),
        ),
      ),
    );
  }
}
