import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/app_toast.dart';
import '../../../shared/widgets/common_views.dart';
import '../../bookstore/data/content_providers.dart';
import '../../create/data/author_work_models.dart';
import '../../create/data/author_work_providers.dart';
import '../../create/data/chapter_ai_prompt.dart';
import '../../create/data/work_character_models.dart';
import '../data/video_models.dart';
import '../data/video_providers.dart';
import '../data/video_style_templates.dart';

/// AI 生成视频：选作品 → 选分镜 → 选模型 / 写提示词 → 提交生成。
class VideoGeneratePage extends ConsumerStatefulWidget {
  const VideoGeneratePage({super.key, this.workId, this.storyboardId, this.shotNo});

  final int? workId;
  final int? storyboardId;
  final int? shotNo;

  @override
  ConsumerState<VideoGeneratePage> createState() => _VideoGeneratePageState();
}

class _VideoGeneratePageState extends ConsumerState<VideoGeneratePage> {
  final _promptController = TextEditingController();
  final _titleController = TextEditingController();

  int? _workId;
  int? _storyboardId;

  /// 已勾选的镜头号（可多选；为空 = 整段分镜生成一条视频）。
  Set<int> _selectedShots = {};
  String _modelKey = '';
  bool _submitting = false;
  String _submitProgress = '';

  /// storyboard = 用现有分镜创作；prompt = 只写提示词自由创作。
  String _mode = 'storyboard';

  /// null 表示默认带上作品里的全部人物；用户取消勾选后记录具体名单。
  Set<int>? _characterIds;

  static const _worksQuery = (status: 'all', page: 1, pageSize: 50);

  @override
  void initState() {
    super.initState();
    _workId = (widget.workId ?? 0) > 0 ? widget.workId : null;
    _storyboardId = (widget.storyboardId ?? 0) > 0 ? widget.storyboardId : null;
    _selectedShots = (widget.shotNo ?? 0) > 0 ? {widget.shotNo!} : {};
    _promptController.addListener(_onPromptChanged);
  }

  void _onPromptChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _promptController.dispose();
    _titleController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final worksAsync = ref.watch(myWorksPageProvider(_worksQuery));
    final modelsAsync = ref.watch(videoModelsProvider);
    ref.watch(videoStyleTemplatesProvider);
    final promptMode = _mode == 'prompt';

    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(title: const Text('AI 生成视频')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        children: [
          _ModeSwitch(mode: _mode, onChanged: _switchMode),
          const SizedBox(height: 18),
          if (promptMode) ...[
            const _SectionTitle(index: 1, title: '创作提示词'),
            _buildStyleTemplates(maxLength: 700),
            const SizedBox(height: 10),
            _InputCard(
              child: TextField(
                controller: _promptController,
                maxLines: 5,
                maxLength: 700,
                style: const TextStyle(
                  fontSize: 13,
                  height: 1.6,
                  color: AppColors.text1,
                ),
                decoration: const InputDecoration(
                  isDense: true,
                  border: InputBorder.none,
                  hintText: '描述画面、人物、动作与镜头；不关联剧本、分镜与人物资产',
                  hintStyle: TextStyle(fontSize: 13, color: AppColors.text3),
                  counterText: '',
                ),
              ),
            ),
            const SizedBox(height: 14),
            const _SectionTitle(index: 2, title: '视频标题（可选）'),
            _buildTitleInput(hint: '留空则使用「AI 创作视频」'),
            const SizedBox(height: 18),
            const _SectionTitle(index: 3, title: '生成模型'),
            _buildModels(modelsAsync),
          ] else ...[
            const _SectionTitle(index: 1, title: '选择作品'),
            worksAsync.when(
              skipLoadingOnRefresh: true,
              loading: () => const Padding(
                padding: EdgeInsets.symmetric(vertical: 18),
                child: LoadingView(message: '加载作品…'),
              ),
              error: (error, _) => _InlineRetry(
                message: error is ApiException ? error.message : '加载作品失败',
                onRetry: () => ref.invalidate(myWorksPageProvider(_worksQuery)),
              ),
              data: (page) {
                final works = page.list;
                if (works.isEmpty) {
                  return const _InlineHint('还没有可用的作品，先创建作品和分镜');
                }
                final selected = _selectedWork(works);
                return _PickerTile(
                  icon: Icons.menu_book_outlined,
                  label: selected?.title ?? '请选择作品',
                  muted: selected == null,
                  onTap: () => _pickWork(works),
                );
              },
            ),
            const SizedBox(height: 18),
            const _SectionTitle(index: 2, title: '选择分镜'),
            _buildStoryboards(),
            _buildShotPicker(),
            const SizedBox(height: 18),
            const _SectionTitle(index: 3, title: '出镜人物'),
            _buildCharacters(),
            const SizedBox(height: 18),
            const _SectionTitle(index: 4, title: '生成模型'),
            _buildModels(modelsAsync),
            const SizedBox(height: 18),
            const _SectionTitle(index: 5, title: '视频标题（可选）'),
            _buildTitleInput(hint: '默认使用分镜所属章节标题'),
            const SizedBox(height: 14),
            const _SectionTitle(index: 6, title: '补充提示词（可选）'),
            _buildStyleTemplates(maxLength: 500),
            const SizedBox(height: 10),
            _InputCard(
              child: TextField(
                controller: _promptController,
                maxLines: 4,
                maxLength: 500,
                style: const TextStyle(
                  fontSize: 13,
                  height: 1.6,
                  color: AppColors.text1,
                ),
                decoration: const InputDecoration(
                  isDense: true,
                  border: InputBorder.none,
                  hintText: '描述画面风格、镜头运动、氛围等，帮助生成更贴近预期',
                  hintStyle: TextStyle(fontSize: 13, color: AppColors.text3),
                  counterText: '',
                ),
              ),
            ),
          ],
        ],
      ),
      bottomNavigationBar: _buildSubmitBar(),
    );
  }

  List<VideoStyleTemplate> _styleItems() =>
      ref.read(videoStyleTemplatesProvider).valueOrNull ?? videoStyleTemplates;

  Widget _buildStyleTemplates({required int maxLength}) {
    final current = _promptController.text.trim();
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final item in _styleItems())
          GestureDetector(
            onTap: () => _applyStyleTemplate(item, maxLength),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
              decoration: BoxDecoration(
                color: current.contains(item.prompt)
                    ? AppColors.primary.withOpacity(0.08)
                    : AppColors.card,
                borderRadius: BorderRadius.circular(9),
                border: Border.all(
                  color: current.contains(item.prompt)
                      ? AppColors.primary
                      : AppColors.divider,
                  width: current.contains(item.prompt) ? 1.4 : 1,
                ),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    item.name,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: current.contains(item.prompt)
                          ? AppColors.primary
                          : AppColors.text1,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    item.summary,
                    style: const TextStyle(
                      fontSize: 10,
                      color: AppColors.text3,
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  /// 点选模板写入提示词框：空稿或只套过模板时直接替换，否则追加在前面。
  void _applyStyleTemplate(VideoStyleTemplate item, int maxLength) {
    final current = _promptController.text.trim();
    final known = <VideoStyleTemplate>[
      ..._styleItems(),
      ...videoStyleTemplates,
    ];
    final onlyStyle =
        current.isEmpty || known.any((row) => row.prompt == current);
    String next;
    if (onlyStyle) {
      next = item.prompt;
    } else if (current.contains(item.prompt)) {
      next = current;
    } else {
      next = '${item.prompt}\n$current';
    }
    if (next.length > maxLength) next = next.substring(0, maxLength);
    _promptController.value = TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: next.length),
    );
  }

  Widget _buildCharacters() {
    final workId = _workId;
    if (workId == null) {
      return const _InlineHint('先选择作品，再挑选出镜人物');
    }
    final async = ref.watch(workCharactersProvider(workId));
    return async.when(
      skipLoadingOnRefresh: true,
      loading: () => const _InlineHint('加载人物…'),
      error: (_, __) => const _InlineHint('人物形象加载失败，本次生成只沿用分镜内容'),
      data: (characters) {
        if (characters.isEmpty) {
          return const _InlineHint('这部作品还没有人物形象，去作品资料里设置后再来');
        }
        final selected = _selectedCharacterIds(characters);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final character in characters)
                  _CharacterChip(
                    character: character,
                    selected: selected.contains(character.characterId),
                    onTap: () => _toggleCharacter(character, characters),
                  ),
              ],
            ),
            const SizedBox(height: 6),
            Row(
              children: [
                TextButton(
                  onPressed: () => setState(() {
                    _characterIds = selected.length == characters.length
                        ? <int>{}
                        : characters
                            .map((character) => character.characterId)
                            .toSet();
                  }),
                  style: TextButton.styleFrom(
                    minimumSize: Size.zero,
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  child: Text(
                    selected.length == characters.length ? '取消全选' : '全选',
                    style: const TextStyle(
                      fontSize: 12,
                      color: AppColors.primary,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text(
                    '选中的人物会以「出镜人物」写进生成提示词',
                    style: TextStyle(fontSize: 10.5, color: AppColors.text3),
                  ),
                ),
              ],
            ),
          ],
        );
      },
    );
  }

  Set<int> _selectedCharacterIds(List<WorkCharacter> characters) =>
      _characterIds ??
      characters.map((character) => character.characterId).toSet();

  void _toggleCharacter(
    WorkCharacter character,
    List<WorkCharacter> characters,
  ) {
    final next = _selectedCharacterIds(characters).toSet();
    if (!next.remove(character.characterId)) {
      next.add(character.characterId);
    }
    setState(() => _characterIds = next);
  }

  Widget _buildTitleInput({required String hint}) {
    return _InputCard(
      child: TextField(
        controller: _titleController,
        maxLength: 50,
        style: const TextStyle(fontSize: 13, color: AppColors.text1),
        decoration: InputDecoration(
          isDense: true,
          border: InputBorder.none,
          hintText: hint,
          hintStyle: const TextStyle(fontSize: 13, color: AppColors.text3),
          counterText: '',
        ),
      ),
    );
  }

  Widget _buildModels(AsyncValue<List<VideoModelOption>> modelsAsync) {
    return modelsAsync.when(
      skipLoadingOnRefresh: true,
      loading: () => const _InlineHint('加载可用模型…'),
      error: (_, __) => const _InlineHint('模型列表加载失败，将使用默认模型'),
      data: (models) {
        if (models.isEmpty) {
          return const _InlineHint('暂无可用模型，将使用平台默认模型生成');
        }
        final effective = _effectiveModel(models);
        return Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final model in models)
              GestureDetector(
                onTap: () => setState(() => _modelKey = model.modelKey),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: effective == model.modelKey
                        ? AppColors.primary
                        : AppColors.card,
                    borderRadius: BorderRadius.circular(9),
                    border: Border.all(
                      color: effective == model.modelKey
                          ? AppColors.primary
                          : AppColors.divider,
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        model.displayName,
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: effective == model.modelKey
                              ? Colors.white
                              : AppColors.text1,
                        ),
                      ),
                      if (model.durationSeconds > 0)
                        Text(
                          '约 ${model.durationSeconds}s',
                          style: TextStyle(
                            fontSize: 10,
                            color: effective == model.modelKey
                                ? Colors.white60
                                : AppColors.text3,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  void _switchMode(String mode) {
    if (mode == _mode) return;
    setState(() => _mode = mode);
  }

  Widget _buildStoryboards() {
    final workId = _workId;
    if (workId == null) {
      return const _InlineHint('先选择作品，再挑选要生成视频的分镜');
    }
    final async = ref.watch(workStoryboardsProvider(workId));
    return async.when(
      skipLoadingOnRefresh: true,
      loading: () => const Padding(
        padding: EdgeInsets.symmetric(vertical: 18),
        child: LoadingView(message: '加载分镜…'),
      ),
      error: (error, _) => _InlineRetry(
        message: error is ApiException ? error.message : '加载分镜失败',
        onRetry: () => ref.invalidate(workStoryboardsProvider(workId)),
      ),
      data: (items) {
        final storyboards = items
            .where((item) => (item['storyboardId'] as num?) != null)
            .toList();
        if (storyboards.isEmpty) {
          return const _InlineHint('这个作品还没有分镜，先在作品里创建分镜');
        }
        return Column(
          children: [
            for (final item in storyboards)
              _StoryboardOption(
                data: item,
                selected:
                    _storyboardId == (item['storyboardId'] as num).toInt(),
                onTap: () => setState(() {
                  _storyboardId = (item['storyboardId'] as num).toInt();
                  _selectedShots = {};
                }),
              ),
          ],
        );
      },
    );
  }

  /// 生成镜头多选：勾选多个镜头时每镜生成一条视频；不勾选 = 整段分镜一条。
  /// 镜头内容经 storyboardReadProvider（含正文）按分镜拉取后按镜号切分。
  Widget _buildShotPicker() {
    final workId = _workId;
    final storyboardId = _storyboardId;
    if (workId == null || storyboardId == null) {
      return const SizedBox.shrink();
    }
    final async = ref.watch(
      storyboardReadProvider((workId: workId, storyboardId: storyboardId)),
    );
    return async.when(
      skipLoadingOnRefresh: true,
      loading: () => const Padding(
        padding: EdgeInsets.symmetric(vertical: 10),
        child: LoadingView(message: '加载镜头…'),
      ),
      error: (_, __) => const SizedBox.shrink(),
      data: (items) {
        Map<String, dynamic>? board;
        for (final item in items) {
          if ((item['storyboardId'] as num?)?.toInt() == storyboardId) {
            board = item;
            break;
          }
        }
        final shots = parseStoryboardShotBodies('${board?['content'] ?? ''}');
        if (shots.isEmpty) return const SizedBox.shrink();
        final allSelected = _selectedShots.length == shots.length;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: Text(
                    _selectedShots.isEmpty
                        ? '生成镜头（不选 = 整段分镜一条视频）'
                        : '已选 ${_selectedShots.length} 个镜头 · 每镜生成一条视频',
                    style: const TextStyle(fontSize: 12, color: AppColors.text3),
                  ),
                ),
                TextButton(
                  onPressed: _submitting
                      ? null
                      : () => setState(() {
                            _selectedShots = allSelected
                                ? {}
                                : {for (var i = 1; i <= shots.length; i++) i};
                          }),
                  style: TextButton.styleFrom(
                    minimumSize: const Size(0, 32),
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    textStyle: const TextStyle(fontSize: 12),
                  ),
                  child: Text(allSelected ? '清空选择' : '全选所有镜头'),
                ),
              ],
            ),
            for (var i = 0; i < shots.length; i++)
              _ShotPickRow(
                no: i + 1,
                text: shots[i],
                checked: _selectedShots.contains(i + 1),
                onChanged: _submitting
                    ? null
                    : (value) => setState(() {
                          if (value == true) {
                            _selectedShots.add(i + 1);
                          } else {
                            _selectedShots.remove(i + 1);
                          }
                        }),
              ),
          ],
        );
      },
    );
  }

  Widget _buildSubmitBar() {
    final canSubmit = !_submitting &&
        (_mode == 'prompt'
            ? _promptController.text.trim().isNotEmpty
            : _workId != null && _storyboardId != null);
    return Container(
      decoration: const BoxDecoration(
        color: AppColors.card,
        boxShadow: [
          BoxShadow(
            color: Color(0x14000000),
            offset: Offset(0, -2),
            blurRadius: 12,
          ),
        ],
      ),
      child: SafeArea(
        top: false,
        minimum: const EdgeInsets.fromLTRB(16, 10, 16, 10),
        child: SizedBox(
          width: double.infinity,
          height: 44,
          child: FilledButton(
            onPressed: canSubmit ? _submit : null,
            style: FilledButton.styleFrom(
              shape: const StadiumBorder(),
              textStyle: const TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w700,
              ),
            ),
            child: _submitting
                ? Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      ),
                      if (_submitProgress.isNotEmpty) ...[
                        const SizedBox(width: 10),
                        Text(_submitProgress),
                      ],
                    ],
                  )
                : Text(_mode == 'storyboard' && _selectedShots.length > 1
                    ? '开始生成（${_selectedShots.length} 条）'
                    : '开始生成'),
          ),
        ),
      ),
    );
  }

  AuthorWorkItem? _selectedWork(List<AuthorWorkItem> works) {
    final id = _workId;
    if (id == null) return null;
    for (final work in works) {
      if (work.workId == id) return work;
    }
    return null;
  }

  String? _effectiveModel(List<VideoModelOption> models) {
    if (_modelKey.isNotEmpty) return _modelKey;
    final preferred = models.where((m) => m.isDefault).firstOrNull;
    return (preferred ?? models.first).modelKey;
  }

  Future<void> _pickWork(List<AuthorWorkItem> works) async {
    final picked = await showModalBottomSheet<AuthorWorkItem>(
      context: context,
      backgroundColor: AppColors.card,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 16, 16, 8),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  '选择作品',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: AppColors.text1,
                  ),
                ),
              ),
            ),
            Flexible(
              child: ListView.builder(
                shrinkWrap: true,
                itemCount: works.length,
                itemBuilder: (context, index) {
                  final work = works[index];
                  final selected = work.workId == _workId;
                  return ListTile(
                    dense: true,
                    title: Text(
                      work.title.isEmpty ? '未命名作品' : work.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight:
                            selected ? FontWeight.w700 : FontWeight.w400,
                        color: AppColors.text1,
                      ),
                    ),
                    subtitle: Text(
                      '${work.wordCount} 字',
                      style: const TextStyle(
                        fontSize: 11,
                        color: AppColors.text3,
                      ),
                    ),
                    trailing: selected
                        ? const Icon(
                            Icons.check,
                            size: 18,
                            color: AppColors.primary,
                          )
                        : null,
                    onTap: () => Navigator.of(sheetContext).pop(work),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
    if (picked == null) return;
    setState(() {
      if (_workId != picked.workId) {
        _storyboardId = null;
        _selectedShots = {};
        _characterIds = null;
        _titleController.clear();
      }
      _workId = picked.workId;
    });
  }

  Future<void> _submit() async {
    if (_mode == 'prompt') return _submitPrompt();
    final workId = _workId;
    final storyboardId = _storyboardId;
    if (workId == null || storyboardId == null) return;
    final myWorks =
        ref.read(myWorksPageProvider(_worksQuery)).valueOrNull?.list;
    if (myWorks == null || !myWorks.any((work) => work.workId == workId)) {
      showAppToast(context, '只能为自己的作品生成视频');
      return;
    }
    setState(() {
      _submitting = true;
      _submitProgress = '';
    });
    try {
      final models = ref.read(videoModelsProvider).valueOrNull;
      final model =
          models == null || models.isEmpty ? null : _effectiveModel(models);
      final characters = ref.read(workCharactersProvider(workId)).valueOrNull;
      final characterIds = characters == null
          ? null
          : (_characterIds ??
                  characters.map((character) => character.characterId).toSet())
              .toList();
      // 勾选多个镜头时逐镜生成（每镜一条）；空标题由后端按章节+镜头号兜底命名。
      final targets = _selectedShots.isEmpty
          ? <int?>[null]
          : (_selectedShots.toList()..sort());
      final baseTitle = _titleController.text.trim();
      var created = 0;
      int? firstVideoId;
      final failedShots = <int>[];
      String? lastError;
      for (var i = 0; i < targets.length; i++) {
        final no = targets[i];
        if (targets.length > 1 && mounted) {
          setState(() => _submitProgress = '生成中（$i/${targets.length}）…');
        }
        try {
          final videoId =
              await ref.read(videoRepositoryProvider).createFromStoryboard(
                    storyboardId: storyboardId,
                    shotNo: no,
                    model: model,
                    prompt: _promptController.text,
                    title: targets.length > 1 && no != null && baseTitle.isNotEmpty
                        ? '$baseTitle·镜头$no'
                        : baseTitle,
                    characterIds: characterIds,
                  );
          created += 1;
          firstVideoId ??= videoId;
        } on ApiException catch (e) {
          if (no != null) failedShots.add(no);
          lastError = e.message;
        } catch (_) {
          if (no != null) failedShots.add(no);
          lastError = '创建生成任务失败，请稍后重试';
        }
      }
      if (!mounted) return;
      ref.invalidate(videoStatsProvider);
      ref.invalidate(videoListProvider);
      ref.invalidate(videoCollectionsProvider);
      ref.invalidate(videoCollectionDetailProvider(workId));
      if (created == 0) {
        showAppToast(context, lastError ?? '创建生成任务失败，请稍后重试');
      } else if (failedShots.isNotEmpty) {
        // 部分成功：停留本页只保留失败镜头勾选，直接重试不会重复生成已成功的镜头。
        setState(() => _selectedShots = failedShots.toSet());
        showAppToast(
          context,
          '已生成 $created 条，${failedShots.length} 个镜头失败'
          '${lastError != null ? '（$lastError）' : ''}，可直接重新提交',
        );
      } else {
        showAppToast(
          context,
          targets.length > 1 ? '已创建 $created 个生成任务' : '已创建生成任务',
        );
        Navigator.of(context).pop(firstVideoId);
      }
    } finally {
      if (mounted) {
        setState(() {
          _submitting = false;
          _submitProgress = '';
        });
      }
    }
  }

  Future<void> _submitPrompt() async {
    final prompt = _promptController.text.trim();
    if (prompt.isEmpty) {
      showAppToast(context, '请输入创作提示词');
      return;
    }
    setState(() => _submitting = true);
    try {
      final models = ref.read(videoModelsProvider).valueOrNull;
      final model =
          models == null || models.isEmpty ? null : _effectiveModel(models);
      final videoId = await ref.read(videoRepositoryProvider).createFromPrompt(
            prompt: prompt,
            model: model,
            title: _titleController.text,
          );
      if (!mounted) return;
      ref.invalidate(videoStatsProvider);
      ref.invalidate(videoListProvider);
      ref.invalidate(videoCollectionsProvider);
      showAppToast(context, '已创建生成任务');
      Navigator.of(context).pop(videoId);
    } on ApiException catch (e) {
      if (mounted) showAppToast(context, e.message);
    } catch (_) {
      if (mounted) showAppToast(context, '创建生成任务失败，请稍后重试');
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }
}

/// 生成镜头勾选行：镜头号 + 一行镜头内容预览。
class _ShotPickRow extends StatelessWidget {
  const _ShotPickRow({
    required this.no,
    required this.text,
    required this.checked,
    required this.onChanged,
  });

  final int no;
  final String text;
  final bool checked;
  final ValueChanged<bool?>? onChanged;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        color: AppColors.card,
        border: Border(bottom: BorderSide(color: AppColors.divider, width: 0.5)),
      ),
      child: CheckboxListTile(
        dense: true,
        controlAffinity: ListTileControlAffinity.leading,
        contentPadding: const EdgeInsets.symmetric(horizontal: 4),
        value: checked,
        onChanged: onChanged,
        title: Text(
          '镜头 $no',
          style: const TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: AppColors.text1,
          ),
        ),
        subtitle: Text(
          text.replaceAll('\n', ' '),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 11.5, color: AppColors.text3),
        ),
      ),
    );
  }
}

class _ModeSwitch extends StatelessWidget {
  const _ModeSwitch({required this.mode, required this.onChanged});

  final String mode;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: _ModeChip(
            title: '现有分镜创作',
            note: '选剧本与分镜，沿用分镜生成',
            selected: mode == 'storyboard',
            onTap: () => onChanged('storyboard'),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: _ModeChip(
            title: '自己创作',
            note: '不关联剧本与分镜，只写提示词',
            selected: mode == 'prompt',
            onTap: () => onChanged('prompt'),
          ),
        ),
      ],
    );
  }
}

class _ModeChip extends StatelessWidget {
  const _ModeChip({
    required this.title,
    required this.note,
    required this.selected,
    required this.onTap,
  });

  final String title;
  final String note;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
        decoration: BoxDecoration(
          color:
              selected ? AppColors.primary.withOpacity(0.08) : AppColors.card,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: selected ? AppColors.primary : AppColors.divider,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  selected
                      ? Icons.radio_button_checked
                      : Icons.radio_button_off,
                  size: 15,
                  color: selected ? AppColors.primary : AppColors.text3,
                ),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    title,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: selected ? AppColors.primary : AppColors.text1,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              note,
              style: const TextStyle(
                fontSize: 11,
                height: 1.4,
                color: AppColors.text3,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle({required this.index, required this.title});

  final int index;
  final String title;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: [
          Container(
            width: 18,
            height: 18,
            alignment: Alignment.center,
            decoration: const BoxDecoration(
              color: AppColors.primary,
              shape: BoxShape.circle,
            ),
            child: Text(
              '$index',
              style: const TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w700,
                color: Colors.white,
              ),
            ),
          ),
          const SizedBox(width: 7),
          Text(
            title,
            style: const TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w600,
              color: AppColors.text1,
            ),
          ),
        ],
      ),
    );
  }
}

class _PickerTile extends StatelessWidget {
  const _PickerTile({
    required this.icon,
    required this.label,
    required this.muted,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool muted;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
        decoration: BoxDecoration(
          color: AppColors.card,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: AppColors.divider),
        ),
        child: Row(
          children: [
            Icon(icon, size: 18, color: AppColors.text3),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13,
                  color: muted ? AppColors.text3 : AppColors.text1,
                ),
              ),
            ),
            const Icon(
              Icons.keyboard_arrow_down,
              size: 18,
              color: AppColors.text3,
            ),
          ],
        ),
      ),
    );
  }
}

class _StoryboardOption extends StatelessWidget {
  const _StoryboardOption({
    required this.data,
    required this.selected,
    required this.onTap,
  });

  final Map<String, dynamic> data;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final chapterTitle = (data['chapterTitle'] ?? '').toString();
    final content = (data['content'] ?? '').toString();
    final wordCount = (data['wordCount'] as num?)?.toInt() ?? 0;
    return GestureDetector(
      onTap: onTap,
      child: Container(
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: AppColors.card,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: selected ? AppColors.primary : AppColors.divider,
            width: selected ? 1.4 : 1,
          ),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              selected
                  ? Icons.radio_button_checked
                  : Icons.radio_button_unchecked,
              size: 17,
              color: selected ? AppColors.primary : AppColors.text3,
            ),
            const SizedBox(width: 9),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (chapterTitle.isNotEmpty)
                    Text(
                      chapterTitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: AppColors.text1,
                      ),
                    ),
                  const SizedBox(height: 3),
                  Text(
                    content.isEmpty ? '（分镜内容为空）' : content,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 11.5,
                      height: 1.5,
                      color: AppColors.text2,
                    ),
                  ),
                  if (wordCount > 0) ...[
                    const SizedBox(height: 4),
                    Text(
                      '$wordCount 字',
                      style: const TextStyle(
                        fontSize: 10,
                        color: AppColors.text3,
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

class _CharacterChip extends StatelessWidget {
  const _CharacterChip({
    required this.character,
    required this.selected,
    required this.onTap,
  });

  final WorkCharacter character;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final placeholder = Container(
      width: 34,
      height: 34,
      alignment: Alignment.center,
      decoration: const BoxDecoration(
        color: AppColors.primaryTint,
        shape: BoxShape.circle,
      ),
      child: Text(
        character.name.isEmpty ? '?' : character.name.substring(0, 1),
        style: const TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w600,
          color: AppColors.primary,
        ),
      ),
    );
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.fromLTRB(8, 6, 10, 6),
        decoration: BoxDecoration(
          color:
              selected ? AppColors.primary.withOpacity(0.08) : AppColors.card,
          borderRadius: BorderRadius.circular(22),
          border: Border.all(
            color: selected ? AppColors.primary : AppColors.divider,
            width: selected ? 1.4 : 1,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            ClipOval(
              child: character.hasAvatar
                  ? Image.network(
                      character.avatarUrl,
                      width: 34,
                      height: 34,
                      fit: BoxFit.cover,
                      errorBuilder: (_, __, ___) => placeholder,
                    )
                  : placeholder,
            ),
            const SizedBox(width: 7),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 120),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    character.name.isEmpty ? '未命名人物' : character.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: selected ? AppColors.primary : AppColors.text1,
                    ),
                  ),
                  if (character.roleLabel.isNotEmpty)
                    Text(
                      character.roleLabel,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 10,
                        color: AppColors.text3,
                      ),
                    ),
                ],
              ),
            ),
            if (selected) ...[
              const SizedBox(width: 5),
              const Icon(
                Icons.check_circle,
                size: 14,
                color: AppColors.primary,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _InputCard extends StatelessWidget {
  const _InputCard({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
      decoration: BoxDecoration(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppColors.divider),
      ),
      child: child,
    );
  }
}

class _InlineHint extends StatelessWidget {
  const _InlineHint(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      decoration: BoxDecoration(
        color: AppColors.fill,
        borderRadius: BorderRadius.circular(9),
      ),
      child: Text(
        text,
        style: const TextStyle(fontSize: 12, color: AppColors.text3),
      ),
    );
  }
}

class _InlineRetry extends StatelessWidget {
  const _InlineRetry({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: Text(
            message,
            style: const TextStyle(fontSize: 12, color: AppColors.danger),
          ),
        ),
        TextButton(
          onPressed: onRetry,
          child: const Text(
            '重试',
            style: TextStyle(fontSize: 12, color: AppColors.primary),
          ),
        ),
      ],
    );
  }
}
