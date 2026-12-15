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

/// AI 润色页（E 模块）：选择内容与风格，生成润色结果。
///
/// 对接 POST /api/v1/content/ai/polish；生成即落 sys_ai_write_record。
class AiPolishPage extends ConsumerStatefulWidget {
  const AiPolishPage({super.key});

  @override
  ConsumerState<AiPolishPage> createState() => _AiPolishPageState();
}

class _AiPolishPageState extends ConsumerState<AiPolishPage> {
  final _content = TextEditingController();
  final _stylePrompt = TextEditingController();

  /// 预设风格选项（名称 → 风格提示词原文；选中后展示在输入框内可修改，修改只影响本次润色）。
  static const _stylePresets = <String, String>{
    '简洁精炼': '简洁精炼：删繁就简，句子短而有力，删掉重复和拖沓的表达，只保留关键信息和画面。',
    '专业正式': '专业正式：措辞严谨规范，符合正式文体语气，逻辑清晰，少用口语化表达。',
    '文学优美': '文学优美：语言凝练而有画面感，多用具象描写与节奏变化，保持原意不改动情节。',
    '轻松幽默': '轻松幽默：语气轻快自然，可加入适度的俏皮表达，但不改变原意，严肃情节不轻浮化。',
    '情感细腻': '情感细腻：强化人物内心感受与情绪层次，描写细腻克制，避免直白喊话。',
  };
  static const _styles = [
    '简洁精炼',
    '专业正式',
    '文学优美',
    '轻松幽默',
    '情感细腻',
  ];
  String? _selectedStyle;
  int? _skillId;
  String? _model;

  bool _loading = false;
  AiWriteResult? _result;

  /// 流式输出中的实时文本（打字机效果）。
  String _streaming = '';

  @override
  void initState() {
    super.initState();
    _stylePrompt.addListener(_onStylePromptChanged);
  }

  void _onStylePromptChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _content.dispose();
    _stylePrompt.dispose();
    super.dispose();
  }

  void _selectStyle(String style) {
    setState(() {
      if (_selectedStyle == style) {
        _selectedStyle = null;
        _stylePrompt.clear();
      } else {
        _selectedStyle = style;
        _stylePrompt.text = _stylePresets[style] ?? style;
      }
    });
  }

  Future<void> _generate() async {
    if (_content.text.trim().isEmpty) {
      showAppToast(context, '请先填写或粘贴需要润色的内容');
      return;
    }
    setState(() {
      _loading = true;
      _result = null;
      _streaming = '';
    });
    try {
      final container = ProviderScope.containerOf(context, listen: false);
      final result = await ref.read(aiRepositoryProvider).polishStream(
            content: _content.text.trim(),
            style: _selectedStyle,
            stylePrompt: _selectedStyle == null ? null : _stylePrompt.text,
            skillId: _skillId,
            model: _model,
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
        showAppToast(context, '未生成润色结果，请重试');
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

  void _copy() {
    final text = _result?.content ?? '';
    if (text.isEmpty) return;
    Clipboard.setData(ClipboardData(text: text));
    showAppToast(context, '润色结果已复制');
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        title: const Text('AI 润色'),
        backgroundColor: Colors.white,
        elevation: 0.5,
      ),
      body: ListView(
        padding: const EdgeInsets.all(12),
        children: [
          _InputCard(
            content: _content,
            styles: _styles,
            selectedStyle: _selectedStyle,
            loading: _loading,
            selectedSkillId: _skillId,
            onSkillChanged: (value) => setState(() => _skillId = value),
            selectedModel: _model,
            onModelChanged: (value) => setState(() => _model = value),
            onSelectStyle: _selectStyle,
            stylePrompt: _stylePrompt,
            stylePromptEdited: _selectedStyle != null &&
                _stylePrompt.text !=
                    (_stylePresets[_selectedStyle] ?? _selectedStyle),
            onRestoreStylePrompt: () => setState(
                () => _stylePrompt.text =
                    _stylePresets[_selectedStyle] ?? _selectedStyle ?? ''),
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
              if (loading) const SizedBox(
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

class _InputCard extends StatelessWidget {
  const _InputCard({
    required this.content,
    required this.styles,
    required this.selectedStyle,
    required this.loading,
    required this.selectedSkillId,
    required this.onSkillChanged,
    required this.selectedModel,
    required this.onModelChanged,
    required this.onSelectStyle,
    this.stylePrompt,
    this.stylePromptEdited = false,
    this.onRestoreStylePrompt,
    required this.onGenerate,
  });

  final TextEditingController content;
  final List<String> styles;
  final String? selectedStyle;
  final bool loading;
  final int? selectedSkillId;
  final ValueChanged<int?> onSkillChanged;
  final String? selectedModel;
  final ValueChanged<String?> onModelChanged;
  final ValueChanged<String> onSelectStyle;

  /// 选中风格的提示词（预设原文，可修改后生成，只影响本次润色）。
  final TextEditingController? stylePrompt;
  final bool stylePromptEdited;
  final VoidCallback? onRestoreStylePrompt;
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
          const _Label(text: '待润色内容', required: true),
          const SizedBox(height: 8),
          TextField(
            controller: content,
            maxLines: 7,
            decoration: _inputDecoration('粘贴需要润色的正文、对话或旁白'),
          ),
          const SizedBox(height: 16),
          AiSkillSelector(
            selectedSkillId: selectedSkillId,
            onChanged: onSkillChanged,
            enabled: !loading,
            skillTypeFilter: 'write',
          ),
          const SizedBox(height: 16),
          AiModelSelector(
            selectedModel: selectedModel,
            onChanged: onModelChanged,
            enabled: !loading,
          ),
          const SizedBox(height: 16),
          const _Label(text: '选择风格'),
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
          if (selectedStyle != null && stylePrompt != null) ...[
            const SizedBox(height: 12),
            const _Label(text: '风格提示词（可修改，只影响本次润色）'),
            const SizedBox(height: 8),
            TextField(
              controller: stylePrompt,
              maxLines: 4,
              readOnly: loading,
              decoration: _inputDecoration('该风格的提示词原文，可直接修改'),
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
                  child: const Text('恢复预设原文'),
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
                  : const Text('开始润色',
                      style: TextStyle(
                          fontSize: 16, fontWeight: FontWeight.w600)),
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
      borderRadius: BorderRadius.circular(20),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          color: selected ? AppColors.primary : AppColors.fill,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: selected ? AppColors.primary : AppColors.divider,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 13,
            color: selected ? Colors.white : AppColors.text2,
          ),
        ),
      ),
    );
  }
}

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
          const Text('润色结果',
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
            child: SelectableText(
              result.content.isEmpty ? '暂无内容' : result.content,
              style: const TextStyle(
                  fontSize: 14, height: 1.6, color: AppColors.text2),
            ),
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: result.content.isEmpty ? null : onCopy,
            icon: const Icon(Icons.copy, size: 18),
            label: const Text('复制润色结果'),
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
      contentPadding:
          const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(AppRadius.rSmall),
        borderSide: BorderSide.none,
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(AppRadius.rSmall),
        borderSide: const BorderSide(color: AppColors.primary),
      ),
    );
