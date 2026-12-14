import 'package:flutter/material.dart';
import '../../../core/theme/app_colors.dart';
import '../../ai/widgets/ai_model_selector.dart';
import '../../ai/widgets/ai_skill_selector.dart';

/// 作品设定页（AI 创作第一步）：三页轮播，可左右滑切换。
///
/// 第 1 页 · 作品（书名 / 故事灵感）、第 2 页 · 题材与集数（下拉单选 + 可自由输入 /
/// 计划集数）、第 3 页 · 创作要求（你的要求 + 模型 + 可展开的「高级参数：导演 Skill」）。
/// 宿主通过 [pageController] / [onPageChanged] 感知页码以渲染上一步/下一步按钮组。
///
/// 计划集数是「全季结束集数」，由作者在 1–50 内填写；单集时长仍按 2 分钟兜底。
/// 分集大纲不在资料阶段生成（每章写作时现生成）。
class BlueprintSetupForm extends StatefulWidget {
  const BlueprintSetupForm({
    super.key,
    required this.titleController,
    required this.ideaController,
    required this.requirementController,
    required this.episodeController,
    required this.selectedGenre,
    required this.onGenreChanged,
    required this.selectedModel,
    required this.onModelChanged,
    required this.selectedSkillId,
    required this.onSkillChanged,
    this.pageController,
    this.onPageChanged,
    this.enabled = true,
  });

  final TextEditingController titleController;
  final TextEditingController ideaController;
  final TextEditingController requirementController;
  final TextEditingController episodeController;
  /// 题材单选（与 PC v3 `AiCreate.vue` 一致：下拉选择 + 可自定义输入）。
  final String selectedGenre;
  final ValueChanged<String> onGenreChanged;
  final String? selectedModel;
  final ValueChanged<String?> onModelChanged;
  final int? selectedSkillId;
  final ValueChanged<int?> onSkillChanged;

  /// 三页轮播控制器；不传则表单内部创建。表单需处于有界高度内（如 Expanded）。
  final PageController? pageController;

  /// 翻页回调（滑到哪页报哪页），宿主据此切换底部按钮组。
  final ValueChanged<int>? onPageChanged;
  final bool enabled;

  /// 题材选项（与 PC v3 `AiCreate.vue` 的 genres 一致，由后端按自由文本接收）。
  static const List<String> genres = <String>[
    '都市悬疑',
    '都市情感',
    '玄幻冒险',
    '古装权谋',
    '科幻未来',
    '青春校园',
  ];

  /// 自定义题材字数上限（与 PC 端一致）。
  static const int genreMaxLength = 20;

  /// 灵感最少字数（与 PC v3 校验一致）。
  static const int ideaMinLength = 10;
  static const int ideaMaxLength = 2000;
  static const int requirementMaxLength = 1000;

  @override
  State<BlueprintSetupForm> createState() => _BlueprintSetupFormState();
}

class _BlueprintSetupFormState extends State<BlueprintSetupForm> {
  bool _advancedOpen = false;

  late final PageController _pageCtrl;
  late final bool _ownsPageCtrl;

  /// 题材单选（与 PC 端 el-select 一致）：预置题材下拉选择，或切到输入态自定义。
  final TextEditingController _genreCtrl = TextEditingController();
  bool _editingGenre = false;
  static const String _customValue = '__custom__';

  /// 下拉项：预置题材 +（自定义值不在其中时）当前自定义题材，保证 value 必在 items 内。
  List<String> get _genreOptions {
    final current = widget.selectedGenre.trim();
    if (current.isEmpty || BlueprintSetupForm.genres.contains(current)) {
      return BlueprintSetupForm.genres;
    }
    return <String>[...BlueprintSetupForm.genres, current];
  }

  String? get _genreValue {
    final current = widget.selectedGenre.trim();
    return current.isEmpty ? null : current;
  }

  /// 计划集数：只允许下拉选择 1–50，空值或越界一律回落到 12。
  int get _episodeValue {
    final parsed = int.tryParse(widget.episodeController.text.trim());
    if (parsed == null || parsed < 1 || parsed > 50) return 12;
    return parsed;
  }

  @override
  void initState() {
    super.initState();
    _ownsPageCtrl = widget.pageController == null;
    _pageCtrl = widget.pageController ?? PageController();
    _genreCtrl.text = widget.selectedGenre.trim();
  }

  @override
  void didUpdateWidget(covariant BlueprintSetupForm oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_editingGenre && _genreCtrl.text != widget.selectedGenre.trim()) {
      _genreCtrl.text = widget.selectedGenre.trim();
    }
  }

  @override
  void dispose() {
    _genreCtrl.dispose();
    if (_ownsPageCtrl) _pageCtrl.dispose();
    super.dispose();
  }

  /// 下拉选中：预置题材直接回填；「＋ 自定义题材」切到输入态（不把占位值写进选择值）。
  void _onGenrePicked(String? value) {
    if (value == null) return;
    if (value != _customValue) {
      widget.onGenreChanged(value);
      return;
    }
    final current = widget.selectedGenre.trim();
    setState(() {
      _editingGenre = true;
      _genreCtrl.text =
          BlueprintSetupForm.genres.contains(current) ? '' : current;
      _genreCtrl.selection =
          TextSelection.collapsed(offset: _genreCtrl.text.length);
    });
  }

  /// 结束自定义输入：留空则回退到原选择，避免出现空题材。
  void _closeGenreInput() {
    final text = _genreCtrl.text.trim();
    widget.onGenreChanged(text.isEmpty ? '' : text);
    setState(() => _editingGenre = false);
    FocusScope.of(context).unfocus();
  }

  @override
  Widget build(BuildContext context) {
    return PageView(
      controller: _pageCtrl,
      onPageChanged: widget.onPageChanged,
      children: [
        _worksPage(),
        _genreEpisodePage(),
        _requirementPage(),
      ],
    );
  }

  Widget _worksPage() {
    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 24),
      children: [
        const _SectionLabel('1 · 作品'),
        _SetupCard(
          child: Column(
            children: [
              _SetupField(
                label: '书名',
                child: TextField(
                  controller: widget.titleController,
                  enabled: widget.enabled,
                  maxLength: 100,
                  textInputAction: TextInputAction.next,
                  decoration: const InputDecoration(
                    hintText: '例如：深夜频率',
                    counterText: '',
                  ),
                ),
              ),
              _SetupField(
                label: '故事灵感',
                last: true,
                child: TextField(
                  controller: widget.ideaController,
                  enabled: widget.enabled,
                  maxLines: 4,
                  minLines: 3,
                  maxLength: BlueprintSetupForm.ideaMaxLength,
                  decoration: const InputDecoration(
                    hintText: '一句话讲清人物、冲突与悬念，例如：一位深夜电台主播在听众留言里听到了十年前的自己。',
                    counterText: '',
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _genreEpisodePage() {
    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 24),
      children: [
        const _SectionLabel('2 · 题材'),
        _SetupCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_editingGenre)
                TextField(
                  controller: _genreCtrl,
                  autofocus: true,
                  enabled: widget.enabled,
                  maxLength: BlueprintSetupForm.genreMaxLength,
                  textInputAction: TextInputAction.done,
                  onChanged: (text) => widget.onGenreChanged(text.trim()),
                  onSubmitted: (_) => _closeGenreInput(),
                  decoration: InputDecoration(
                    hintText: '输入自定义题材，最多 20 字',
                    counterText: '',
                    isDense: true,
                    suffixIcon: TextButton(
                      onPressed: _closeGenreInput,
                      child: const Text('完成'),
                    ),
                  ),
                )
              else
                DropdownButtonFormField<String>(
                  value: _genreValue,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    hintText: '选择常用题材，或直接输入自定义题材',
                    isDense: true,
                  ),
                  items: <DropdownMenuItem<String>>[
                    for (final genre in _genreOptions)
                      DropdownMenuItem<String>(
                        value: genre,
                        child: Text(genre, overflow: TextOverflow.ellipsis),
                      ),
                    const DropdownMenuItem<String>(
                      value: _customValue,
                      child: Text('＋ 自定义题材'),
                    ),
                  ],
                  onChanged: widget.enabled ? _onGenrePicked : null,
                ),
              const SizedBox(height: 8),
              const Text(
                '可下拉选择，也可自行输入（最多 20 字）',
                style: TextStyle(fontSize: 11.5, color: AppColors.text3),
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),
        _SetupCard(
          child: _SetupField(
            label: '计划集数',
            last: true,
            child: Row(
              children: [
                SizedBox(
                  width: 88,
                  child: DropdownButtonFormField<int>(
                    key: ValueKey<int>(_episodeValue),
                    value: _episodeValue,
                    isExpanded: true,
                    isDense: true,
                    decoration: const InputDecoration(
                      counterText: '',
                      isDense: true,
                      contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    ),
                    items: [
                      for (var i = 1; i <= 50; i++)
                        DropdownMenuItem<int>(value: i, child: Text('$i')),
                    ],
                    onChanged: widget.enabled
                        ? (value) {
                            if (value == null) return;
                            widget.episodeController.text = '$value';
                            setState(() {});
                          }
                        : null,
                  ),
                ),
                const SizedBox(width: 10),
                const Expanded(
                  child: Text(
                    '集（1–50），全季结束集数；不是本次生成数量。',
                    style: TextStyle(fontSize: 11.5, color: AppColors.text3),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _requirementPage() {
    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 24),
      children: [
        const _SectionLabel('3 · 创作要求'),
        _SetupCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _SetupField(
                label: '你的要求',
                child: TextField(
                  controller: widget.requirementController,
                  enabled: widget.enabled,
                  maxLines: 3,
                  minLines: 2,
                  maxLength: BlueprintSetupForm.requirementMaxLength,
                  decoration: const InputDecoration(
                    hintText: '第一集就出现异常线索。人物对白自然，结尾保留一个能推动下一集的悬念。',
                    counterText: '',
                  ),
                ),
              ),
              AiModelSelector(
                selectedModel: widget.selectedModel,
                onChanged: widget.onModelChanged,
                enabled: widget.enabled,
              ),
              const SizedBox(height: 12),
              InkWell(
                borderRadius: BorderRadius.circular(AppRadius.rSmall),
                onTap: widget.enabled
                    ? () => setState(() => _advancedOpen = !_advancedOpen)
                    : null,
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Row(
                    children: [
                      Text(
                        _advancedOpen ? '收起高级参数' : '高级参数：导演 Skill',
                        style: const TextStyle(fontSize: 12.5, color: AppColors.text3),
                      ),
                      const SizedBox(width: 4),
                      Icon(
                        _advancedOpen ? Icons.expand_less : Icons.chevron_right,
                        size: 16,
                        color: AppColors.text3,
                      ),
                    ],
                  ),
                ),
              ),
              if (_advancedOpen)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: AiSkillSelector(
                    selectedSkillId: widget.selectedSkillId,
                    onChanged: widget.onSkillChanged,
                    enabled: widget.enabled,
                    skillTypeFilter: 'write',
                  ),
                ),
            ],
          ),
        ),
        const Padding(
          padding: EdgeInsets.fromLTRB(2, 14, 2, 0),
          child: Text(
            '资料只生成作品级内容：故事核心、世界与规则、主要人物、关键物品。资料确认后可一次生成 1–50 集，也可进入工作台逐集创作。',
            style: TextStyle(fontSize: 12, height: 1.7, color: AppColors.text3),
          ),
        ),
      ],
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(2, 0, 2, 8),
      child: Text(
        text,
        style: const TextStyle(
          fontSize: 11,
          letterSpacing: 0.4,
          color: AppColors.text3,
        ),
      ),
    );
  }
}

class _SetupCard extends StatelessWidget {
  const _SetupCard({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(AppRadius.r),
        boxShadow: AppColors.cardShadow,
      ),
      child: child,
    );
  }
}

class _SetupField extends StatelessWidget {
  const _SetupField({required this.label, required this.child, this.last = false});

  final String label;
  final Widget child;
  final bool last;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(bottom: last ? 0 : 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: const TextStyle(
                fontSize: 12.5, color: AppColors.text2),
          ),
          const SizedBox(height: 6),
          child,
        ],
      ),
    );
  }
}
