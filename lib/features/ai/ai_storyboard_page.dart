import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_exception.dart';
import '../welfare/data/welfare_providers.dart';
import 'ai_quota_dialog.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/app_toast.dart';
import 'data/ai_models.dart';
import 'data/ai_providers.dart';
import 'widgets/ai_model_selector.dart';
import 'widgets/ai_skill_selector.dart';
import '../create/data/author_work_models.dart';
import '../create/data/author_work_providers.dart';
import '../create/widgets/author_work_picker.dart';
import '../bookstore/data/content_providers.dart';
import '../bookstore/pages/work_storyboard_page.dart';
import '../../shared/widgets/common_views.dart';

/// AI 分镜页（E 模块）：把剧本拆成可直接出售的分镜脚本。
///
/// 对接 POST /api/v1/content/ai/storyboard（流式 /storyboard/stream）；
/// 生成即落 sys_ai_request(capability='storyboard') + sys_ai_write_record。
/// 输入「剧本文本」+ 可选「分镜风格」+ 可选「导演(skill)」。
class AiStoryboardPage extends ConsumerStatefulWidget {
  const AiStoryboardPage({super.key, this.workId, this.chapterId});

  final int? workId;
  final int? chapterId;

  @override
  ConsumerState<AiStoryboardPage> createState() => _AiStoryboardPageState();
}

class _AiStoryboardPageState extends ConsumerState<AiStoryboardPage> {
  final _script = TextEditingController();
  final _stylePrompt = TextEditingController();

  /// 内置回落风格名（管理端模板列表拉取失败/为空时使用，按名称传后端）。
  static const _fallbackStyles = ['电影感', '短剧竖屏', '动漫风'];

  /// 管理端分镜风格模板（GET storyboard-styles）；为空时回落内置风格名。
  List<StoryboardStyleTemplate> _styleTemplates = const [];
  String? _selectedStyle;
  int? _skillId;
  String? _model;
  int? _selectedWorkId;
  String? _selectedChapterTitle;
  bool _prefilled = false;
  bool _chapterLoading = false;
  int _chapterRequest = 0;

  bool _loading = false;
  AiWriteResult? _result;

  /// 流式输出中的实时文本（打字机效果）。
  String _streaming = '';

  @override
  void initState() {
    super.initState();
    _selectedWorkId = widget.workId;
    _loadStyleTemplates();
    _stylePrompt.addListener(_onStylePromptChanged);
  }

  void _onStylePromptChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _loadStyleTemplates() async {
    try {
      final rows =
          await ref.read(aiRepositoryProvider).listStoryboardStyles();
      if (!mounted || rows.isEmpty) return;
      setState(() => _styleTemplates = rows);
    } catch (_) {
      // 拉取失败回落内置风格名，不打断生成。
    }
  }

  StoryboardStyleTemplate? get _selectedTemplate {
    final name = _selectedStyle;
    if (name == null) return null;
    for (final item in _styleTemplates) {
      if (item.name == name) return item;
    }
    return null;
  }

  void _selectStyle(String label) {
    setState(() {
      if (_selectedStyle == label) {
        _selectedStyle = null;
        _stylePrompt.clear();
      } else {
        _selectedStyle = label;
        StoryboardStyleTemplate? template;
        for (final item in _styleTemplates) {
          if (item.name == label) template = item;
        }
        _stylePrompt.text = template?.content ?? '';
      }
    });
  }

  Future<void> _selectChapter(AuthorChapterItem? chapter) async {
    final run = ++_chapterRequest;
    final workId = _selectedWorkId;
    setState(() {
      _selectedChapterTitle = chapter?.chapterTitle.trim();
      _chapterLoading = chapter != null && workId != null;
      _script.clear();
    });
    if (chapter == null || workId == null) return;
    try {
      final detail = await ref.read(authorWorkRepositoryProvider).getChapter(workId, chapter.chapterId);
      if (!mounted || run != _chapterRequest) return;
      final text = _chapterText(detail.content);
      _script.value = TextEditingValue(text: text, selection: TextSelection.collapsed(offset: text.length));
    } catch (_) {
      if (mounted && run == _chapterRequest) showAppToast(context, '章节正文加载失败，可重新选择章节');
    } finally {
      if (mounted && run == _chapterRequest) setState(() => _chapterLoading = false);
    }
  }

  @override
  void dispose() {
    _script.dispose();
    _stylePrompt.dispose();
    super.dispose();
  }

  Future<void> _generate() async {
    if (_loading || _chapterLoading) return;
    if (_script.text.trim().isEmpty) {
      showAppToast(context, '请先填写或粘贴剧本文本');
      return;
    }
    if (_selectedWorkId != null &&
        (_selectedChapterTitle == null || _selectedChapterTitle!.isEmpty)) {
      showAppToast(context, '请选择该作品已有的章节目录标题');
      return;
    }
    final targetWorkId = _selectedWorkId;
    final targetTitle = _selectedChapterTitle;
    if (targetWorkId != null) {
      final detail =
          ref.read(authorWorkCatalogProvider(targetWorkId)).valueOrNull;
      if (detail == null || !detail.work.editable) {
        showAppToast(context, '作品暂不可编辑，请刷新作品状态后重试');
        return;
      }
      final matches = detail.chapters
          .where((chapter) => chapter.chapterTitle.trim() == targetTitle);
      if (matches.length != 1) {
        showAppToast(context,
            matches.isEmpty ? '该章节已变更，请重新选择' : '作品内存在同名章节，请先修改标题再创作分镜');
        return;
      }
    }
    setState(() {
      _loading = true;
      _result = null;
      _streaming = '';
    });
    try {
      final container = ProviderScope.containerOf(context, listen: false);
      final result = await ref.read(aiRepositoryProvider).storyboardStream(
            script: _script.text.trim(),
            style: _selectedStyle,
            stylePrompt: _selectedTemplate == null ? null : _stylePrompt.text,
            skillId: _skillId,
            model: _model,
            workId: targetWorkId,
            chapterTitle: targetTitle,
            onDelta: (delta) {
              if (!mounted) return;
              setState(() => _streaming += delta);
            },
          );
      // 扣减已发生。用全局 container 失效缓存：即使用户在 AI 返回前已返回上一页
      // （页面已 dispose），AI 创作页/福利中心仍在监听，返回后即显示最新次数。
      container.invalidate(aiBalanceProvider);
      container.invalidate(welfareAssetProvider);
      if (!mounted) return;
      setState(() {
        _streaming = '';
        _result = result;
      });
      if (result.content.isEmpty) {
        showAppToast(context, '未生成分镜，请重试');
      } else if (targetWorkId != null) {
        try {
          await ref.read(aiRepositoryProvider).saveStoryboard(
                workId: targetWorkId,
                title: targetTitle!,
                content: result.content,
              );
          container.invalidate(workStoryboardsProvider(targetWorkId));
          container.invalidate(workStoryboardSummaryProvider(targetWorkId));
          if (mounted) showAppToast(context, '分镜已保存到作品分镜目录');
        } on ApiException catch (e) {
          if (mounted) {
            showAppToast(context, '已保留在 AI 记录中，作品目录保存失败：${e.message}');
          }
        } catch (_) {
          if (mounted) showAppToast(context, '已保留在 AI 记录中，作品目录暂时无法保存');
        }
      }
    } on ApiException catch (e) {
      if (!mounted) return;
      if (isQuotaInsufficientError(e)) {
        showAiQuotaInsufficientDialog(context, message: e.message);
      } else {
        showAppToast(context, e.message);
      }
    } catch (e) {
      if (!mounted) return;
      showAppToast(context, '操作失败，请稍后重试');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  /// 将章节编辑器可能返回的富文本转换成 AI 可读的纯文本。
  /// 章节内容仍保留在作品中，这里只处理送入 AI 的临时输入，不改原章节。
  String _chapterText(String raw) {
    if (raw.trim().isEmpty) return '';
    return raw
        .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n')
        .replaceAll(RegExp(r'</p\s*>', caseSensitive: false), '\n')
        .replaceAll(RegExp(r'<[^>]+>'), '')
        .replaceAll('&nbsp;', ' ')
        .replaceAll('&amp;', '&')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .trim();
  }

  void _copy() {
    final text = _result?.content ?? '';
    if (text.isEmpty) return;
    Clipboard.setData(ClipboardData(text: text));
    showAppToast(context, '分镜已复制，可提交出售或粘贴到编辑器');
  }

  @override
  Widget build(BuildContext context) {
    final boundWorkId = widget.workId;
    final workAsync = _selectedWorkId == null
        ? null
        : ref.watch(authorWorkCatalogProvider(_selectedWorkId!));
    final selectedDetail = workAsync?.valueOrNull;
    final chapters = selectedDetail?.chapters ?? const <AuthorChapterItem>[];
    if (!_prefilled && widget.chapterId != null && selectedDetail != null) {
      _prefilled = true;
      for (final chapter in chapters) {
        if (chapter.chapterId == widget.chapterId) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _selectChapter(chapter);
          });
          break;
        }
      }
    }
    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        title: const Text('AI 分镜'),
        backgroundColor: Colors.white,
        elevation: 0.5,
      ),
      body: boundWorkId != null && selectedDetail == null
          ? (workAsync?.hasError == true
              ? ErrorView(
                  message: '作品信息加载失败，请重试',
                  onRetry: () =>
                      ref.invalidate(authorWorkCatalogProvider(boundWorkId)),
                )
              : const LoadingView(message: '正在读取作品章节'))
          : boundWorkId != null && selectedDetail?.work.editable == false
              ? const EmptyView(message: '作品审核期间暂不能生成分镜')
              : ListView(
                  padding: const EdgeInsets.all(12),
                  children: [
                    _InputCard(
                      script: _script,
                      styles: _styleTemplates.isEmpty
                          ? _fallbackStyles
                          : [for (final t in _styleTemplates) t.name],
                      selectedStyle: _selectedStyle,
                      stylePrompt: _stylePrompt,
                      showStylePrompt: _selectedTemplate != null,
                      stylePromptEdited: _selectedTemplate != null &&
                          _stylePrompt.text != _selectedTemplate!.content,
                      onRestoreStylePrompt: () => setState(
                          () => _stylePrompt.text =
                              _selectedTemplate?.content ?? ''),
                      loading: _loading || _chapterLoading,
                      lockWork: boundWorkId != null,
                      selectedSkillId: _skillId,
                      onSkillChanged: (value) =>
                          setState(() => _skillId = value),
                      selectedModel: _model,
                      onModelChanged: (value) => setState(() => _model = value),
                      workTitle: selectedDetail?.work.title,
                      selectedWorkId: _selectedWorkId,
                      onWorkChanged: (value) => setState(() {
                        ++_chapterRequest;
                        _chapterLoading = false;
                        _selectedWorkId = value;
                        _selectedChapterTitle = null;
                        _script.clear();
                      }),
                      chapters: chapters,
                      selectedChapterTitle: _selectedChapterTitle,
                      onChapterChanged: (value) {
                        AuthorChapterItem? chapter;
                        for (final item in chapters) {
                          if (item.chapterTitle.trim() == value) {
                            chapter = item;
                            break;
                          }
                        }
                        _selectChapter(chapter);
                      },
                      onSelectStyle: _selectStyle,
                      onGenerate: _generate,
                    ),
                    const SizedBox(height: 12),
                    if (_streaming.isNotEmpty)
                      _StreamingCard(text: _streaming, loading: _loading)
                    else if (_result != null)
                      _ResultCard(result: _result!, onCopy: _copy),
                    const SizedBox(height: 24),
                  ],
                ),
    );
  }
}

/// 流式输出中的实时文本卡（打字机效果）。
class _StreamingCard extends StatelessWidget {
  const _StreamingCard({required this.text, required this.loading});

  final String text;
  final bool loading;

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
            children: [
              if (loading)
                const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              const SizedBox(width: 8),
              Text(loading ? 'AI 生成中…' : '生成已中断，已保留内容',
                  style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: AppColors.text1)),
            ],
          ),
          const SizedBox(height: 12),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: AppColors.fill,
              borderRadius: BorderRadius.circular(AppRadius.rSmall),
            ),
            child: SelectableText(
              text.isEmpty ? '正在接收内容…' : text,
              style: const TextStyle(
                  fontSize: 14, height: 1.6, color: AppColors.text2),
            ),
          ),
        ],
      ),
    );
  }
}

/// 输入表单卡。
class _InputCard extends StatelessWidget {
  const _InputCard({
    required this.script,
    required this.styles,
    required this.selectedStyle,
    this.stylePrompt,
    this.showStylePrompt = false,
    this.stylePromptEdited = false,
    this.onRestoreStylePrompt,
    required this.loading,
    required this.lockWork,
    required this.selectedSkillId,
    required this.onSkillChanged,
    required this.selectedModel,
    required this.onModelChanged,
    required this.workTitle,
    required this.selectedWorkId,
    required this.onWorkChanged,
    required this.chapters,
    required this.selectedChapterTitle,
    required this.onChapterChanged,
    required this.onSelectStyle,
    required this.onGenerate,
  });

  final TextEditingController script;
  final List<String> styles;
  final String? selectedStyle;

  /// 选中风格模板的提示词原文（可修改，只影响本次生成）；为空时不展示。
  final TextEditingController? stylePrompt;
  final bool showStylePrompt;
  final bool stylePromptEdited;
  final VoidCallback? onRestoreStylePrompt;
  final bool loading;
  final bool lockWork;
  final int? selectedSkillId;
  final ValueChanged<int?> onSkillChanged;
  final String? selectedModel;
  final ValueChanged<String?> onModelChanged;
  final String? workTitle;
  final int? selectedWorkId;
  final ValueChanged<int?> onWorkChanged;
  final List<AuthorChapterItem> chapters;
  final String? selectedChapterTitle;
  final ValueChanged<String?> onChapterChanged;
  final ValueChanged<String> onSelectStyle;
  final VoidCallback onGenerate;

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
          _Label(
            text: selectedChapterTitle == null ? '剧本文本' : '剧本文本（已从章节带入，可编辑）',
            required: true,
          ),
          const SizedBox(height: 8),
          TextField(
            controller: script,
            maxLines: 8,
            readOnly: loading,
            decoration: _inputDecoration(selectedChapterTitle == null
                ? '选择作品和章节后自动带入正文，也可直接填写'
                : '已带入《$selectedChapterTitle》的章节正文'),
          ),
          const SizedBox(height: 16),
          const _Label(text: '保存到作品分镜目录'),
          Row(children: [
            Expanded(child: OutlinedButton(
              onPressed: loading || lockWork ? null : () async {
                final work = await showAuthorWorkPicker(context, status: 'draft,published,revision,rejected');
                if (context.mounted && work != null) onWorkChanged(work.workId);
              },
              child: Text(workTitle ?? '选择作品（选填）', maxLines: 1, overflow: TextOverflow.ellipsis),
            )),
            if (!lockWork && selectedWorkId != null)
              IconButton(tooltip: '仅保留在 AI 使用记录', onPressed: loading ? null : () => onWorkChanged(null), icon: const Icon(Icons.clear)),
          ]),
          const SizedBox(height: 16),
          if (selectedWorkId != null)
            DropdownButtonFormField<String>(
              value: chapters.any((chapter) =>
                      chapter.chapterTitle.trim() == selectedChapterTitle)
                  ? selectedChapterTitle
                  : null,
              decoration: _inputDecoration('选择章节目录标题')
                  .copyWith(labelText: '分镜标题（关联章节）'),
              hint: const Text('请选择已有章节目录标题'),
              items: chapters
                  .map((chapter) => chapter.chapterTitle.trim())
                  .where((title) => title.isNotEmpty)
                  .toSet()
                  .map((title) {
                return DropdownMenuItem<String>(
                  value: title,
                  child: Text(title, overflow: TextOverflow.ellipsis),
                );
              }).toList(),
              onChanged: loading || chapters.isEmpty ? null : onChapterChanged,
            ),
          if (selectedWorkId != null) const SizedBox(height: 16),
          AiSkillSelector(
            selectedSkillId: selectedSkillId,
            onChanged: onSkillChanged,
            enabled: !loading,
            skillTypeFilter: 'storyboard',
          ),
          const SizedBox(height: 16),
          AiModelSelector(
            selectedModel: selectedModel,
            onChanged: onModelChanged,
            enabled: !loading,
          ),
          const SizedBox(height: 16),
          const _Label(text: '分镜风格'),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final style in styles)
                _StyleChip(
                  label: style,
                  selected: selectedStyle == style,
                  onTap: () => onSelectStyle(style),
                ),
            ],
          ),
          if (showStylePrompt && stylePrompt != null) ...[
            const SizedBox(height: 12),
            const _Label(text: '风格提示词（可修改，只影响本次生成）'),
            const SizedBox(height: 8),
            TextField(
              controller: stylePrompt,
              maxLines: 5,
              readOnly: loading,
              decoration: _inputDecoration('模板提示词原文，可直接修改'),
            ),
            if (stylePromptEdited)
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: loading ? null : onRestoreStylePrompt,
                  style: TextButton.styleFrom(
                    minimumSize: const Size(0, 32),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    textStyle: const TextStyle(fontSize: 12),
                  ),
                  child: const Text('恢复模板原文'),
                ),
              ),
          ],
          const SizedBox(height: 20),
          SizedBox(
            width: double.infinity,
            height: 46,
            child: ElevatedButton(
              onPressed: loading ? null : onGenerate,
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.primary,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(AppRadius.rSmall),
                ),
              ),
              child: loading
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(
                          color: Colors.white, strokeWidth: 2),
                    )
                  : const Text('生成分镜',
                      style:
                          TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
            ),
          ),
        ],
      ),
    );
  }
}

/// 结果展示卡。
class _ResultCard extends StatelessWidget {
  const _ResultCard({required this.result, required this.onCopy});

  final AiWriteResult result;
  final VoidCallback onCopy;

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
          const Text('生成的分镜脚本',
              style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  color: AppColors.text1)),
          const SizedBox(height: 12),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: AppColors.fill,
              borderRadius: BorderRadius.circular(AppRadius.rSmall),
            ),
            child: StoryboardShotList(
              content: result.content.isEmpty ? '暂无内容' : result.content,
              textStyle: const TextStyle(fontSize: 14, height: 1.6),
            ),
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: result.content.isEmpty ? null : onCopy,
            icon: const Icon(Icons.copy_all, size: 18),
            label: const Text('复制分镜（可直接出售）'),
            style: OutlinedButton.styleFrom(
              foregroundColor: AppColors.text1,
              side: const BorderSide(color: AppColors.primary),
              minimumSize: const Size.fromHeight(42),
            ),
          ),
        ],
      ),
    );
  }
}

class _StyleChip extends StatelessWidget {
  const _StyleChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          color: selected ? AppColors.primary : AppColors.fill,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Text(label,
            style: TextStyle(
                fontSize: 13,
                color: selected ? Colors.white : AppColors.text2,
                fontWeight: selected ? FontWeight.w600 : FontWeight.normal)),
      ),
    );
  }
}

class _Label extends StatelessWidget {
  const _Label({required this.text, this.required = false});

  final String text;
  final bool required;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Text(text,
            style: const TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: AppColors.text1)),
        if (required)
          const Text(' *',
              style: TextStyle(color: AppColors.danger, fontSize: 14)),
      ],
    );
  }
}

InputDecoration _inputDecoration(String hint) => InputDecoration(
      hintText: hint,
      hintStyle: const TextStyle(color: AppColors.text3, fontSize: 13),
      filled: true,
      fillColor: AppColors.fill,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(AppRadius.rSmall),
        borderSide: BorderSide.none,
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(AppRadius.rSmall),
        borderSide: const BorderSide(color: AppColors.primary),
      ),
    );
