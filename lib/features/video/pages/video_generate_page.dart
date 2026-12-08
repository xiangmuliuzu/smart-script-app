import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/app_toast.dart';
import '../../../shared/widgets/common_views.dart';
import '../../bookstore/data/content_providers.dart';
import '../../create/data/author_work_models.dart';
import '../../create/data/author_work_providers.dart';
import '../data/video_models.dart';
import '../data/video_providers.dart';

/// AI 生成视频：选作品 → 选分镜 → 选模型 / 写提示词 → 提交生成。
class VideoGeneratePage extends ConsumerStatefulWidget {
  const VideoGeneratePage({super.key, this.workId, this.storyboardId});

  final int? workId;
  final int? storyboardId;

  @override
  ConsumerState<VideoGeneratePage> createState() => _VideoGeneratePageState();
}

class _VideoGeneratePageState extends ConsumerState<VideoGeneratePage> {
  final _promptController = TextEditingController();
  final _titleController = TextEditingController();

  int? _workId;
  int? _storyboardId;
  String _modelKey = '';
  bool _submitting = false;

  /// storyboard = 用现有分镜创作；prompt = 只写提示词自由创作。
  String _mode = 'storyboard';

  static const _worksQuery = (status: 'all', page: 1, pageSize: 50);

  @override
  void initState() {
    super.initState();
    _workId = (widget.workId ?? 0) > 0 ? widget.workId : null;
    _storyboardId =
        (widget.storyboardId ?? 0) > 0 ? widget.storyboardId : null;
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
                onRetry: () =>
                    ref.invalidate(myWorksPageProvider(_worksQuery)),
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
            const SizedBox(height: 18),
            const _SectionTitle(index: 3, title: '生成模型'),
            _buildModels(modelsAsync),
            const SizedBox(height: 18),
            const _SectionTitle(index: 4, title: '视频标题（可选）'),
            _buildTitleInput(hint: '默认使用分镜所属章节标题'),
            const SizedBox(height: 14),
            const _SectionTitle(index: 5, title: '补充提示词（可选）'),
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
                onTap: () => setState(
                  () => _storyboardId = (item['storyboardId'] as num).toInt(),
                ),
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
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : const Text('开始生成'),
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
                        fontWeight: selected ? FontWeight.w700 : FontWeight.w400,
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
    setState(() => _submitting = true);
    try {
      final models = ref.read(videoModelsProvider).valueOrNull;
      final model = models == null || models.isEmpty
          ? null
          : _effectiveModel(models);
      final videoId = await ref.read(videoRepositoryProvider).createFromStoryboard(
            storyboardId: storyboardId,
            model: model,
            prompt: _promptController.text,
            title: _titleController.text,
          );
      if (!mounted) return;
      ref.invalidate(videoStatsProvider);
      ref.invalidate(videoListProvider);
      ref.invalidate(videoCollectionsProvider);
      ref.invalidate(videoCollectionDetailProvider(workId));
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

  Future<void> _submitPrompt() async {
    final prompt = _promptController.text.trim();
    if (prompt.isEmpty) {
      showAppToast(context, '请输入创作提示词');
      return;
    }
    setState(() => _submitting = true);
    try {
      final models = ref.read(videoModelsProvider).valueOrNull;
      final model = models == null || models.isEmpty
          ? null
          : _effectiveModel(models);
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
          color: selected
              ? AppColors.primary.withOpacity(0.08)
              : AppColors.card,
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
