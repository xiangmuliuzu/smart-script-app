import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/constants/demand_genre.dart';
import '../../../core/constants/demand_task_type.dart';
import '../../../core/router/route_paths.dart';
import '../../../core/services/native_file_picker.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/utils/app_time.dart';
import '../../../core/widgets/app_toast.dart';
import '../data/demand_providers.dart';
import '../data/trade_models.dart';

/// 发布/编辑任务页面（[demandId] 非空时为编辑模式）。
///
/// 买方填表后任务落 `pending_review`，由平台运营审核：
/// 通过才进任务广场曝光（open），不通过给书面审核意见（rejected），
/// 需求方改完再提交即重新排队送审。逐轮验收、延时审批、关闭征集均由平台运营端操作，
/// 本页不提供任何验收类动作。
///
/// 金额口径：预算输入与展示按元，下发后端要**分**；
/// 轮次金额下发的是**元**（后端把元换算入账），两处不要写反。
class DemandPostPage extends ConsumerStatefulWidget {
  const DemandPostPage({super.key, this.demandId});

  /// 编辑模式下的任务 ID；为 null 时为新建发布。
  final int? demandId;

  @override
  ConsumerState<DemandPostPage> createState() => _DemandPostPageState();
}

class _DemandPostPageState extends ConsumerState<DemandPostPage> {
  final _formKey = GlobalKey<FormState>();
  final _titleCtrl = TextEditingController();
  final _budgetCtrl = TextEditingController();
  final _requirementCtrl = TextEditingController();
  final _tagsCtrl = TextEditingController();
  final _contactCtrl = TextEditingController();
  final _episodesCtrl = TextEditingController();
  // 最后一轮验收（固定存在）：集数=总集数、金额=剩余均自动计算不可改，仅小时时限可填写
  final _lastHoursCtrl = TextEditingController();
  int? _genreId;
  DateTime? _deadline;
  bool _submitting = false;
  bool _loading = false;

  /// 任务类型（sys_demand.task_type），决定交付口径与是否需要源剧本
  String _taskType = DemandTaskType.script;
  bool get _isStoryboard => DemandTaskType.isStoryboard(_taskType);

  // 源剧本（仅 storyboard 需要）：本人作品 / 上传文件，至少提供一种
  int? _sourceWorkId;
  String _sourceScriptUrl = '';
  String _sourceScriptName = '';
  List<DeliverableWork> _sourceWorks = const [];
  bool _loadingSourceWorks = false;
  bool _uploadingScript = false;

  /// 编辑模式拉到的原任务：审核未通过时要在表单顶部回显审核意见。
  DemandTask? _editingTask;

  bool get _isEdit => widget.demandId != null;

  int? get _totalEpisodes => int.tryParse(_episodesCtrl.text.trim());

  /// 总集数填好后最后一轮验收卡片直接出现，无需先添加中间轮次。
  bool get _hasValidTotalEpisodes => (_totalEpisodes ?? 0) > 0;

  @override
  void initState() {
    super.initState();
    // 预算/总集数变化动态刷新最后一轮的剩余金额展示与显隐
    _budgetCtrl.addListener(_onAmountsChanged);
    _episodesCtrl.addListener(_onAmountsChanged);
    if (_isEdit) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _loadForEdit());
    }
  }

  void _onAmountsChanged() {
    if (mounted) setState(() {});
  }

  /// 源剧本候选（本人作品，含已上架）只在选中「提供剧本做分镜」后才拉，避免白跑一次接口。
  Future<void> _loadSourceWorks() async {
    if (_sourceWorks.isNotEmpty || _loadingSourceWorks) return;
    setState(() => _loadingSourceWorks = true);
    try {
      final works = await ref.read(demandRepositoryProvider).sourceWorks();
      if (mounted) setState(() => _sourceWorks = works);
    } catch (e) {
      if (mounted) showAppToast(context, '源剧本作品列表加载失败：$e');
    } finally {
      if (mounted) setState(() => _loadingSourceWorks = false);
    }
  }

  void _onTaskTypeChanged(String value) {
    setState(() => _taskType = value);
    if (DemandTaskType.isStoryboard(value)) _loadSourceWorks();
  }

  /// 选择并上传源剧本文件（txt/doc/docx/pdf），成功后回填 url + 原始文件名。
  Future<void> _pickSourceScript() async {
    try {
      final picked = await NativeFilePicker.pickDocument();
      if (picked == null) return;
      setState(() => _uploadingScript = true);
      final result = await ref.read(demandRepositoryProvider).uploadSourceScript(
            bytes: picked.bytes,
            fileName: picked.filename,
          );
      if (!mounted) return;
      setState(() {
        _sourceScriptUrl = result['url'] as String? ?? '';
        _sourceScriptName = (result['fileName'] as String?)?.isNotEmpty == true
            ? result['fileName'] as String
            : picked.filename;
      });
    } catch (e) {
      if (mounted) showAppToast(context, '源剧本上传失败：$e');
    } finally {
      if (mounted) setState(() => _uploadingScript = false);
    }
  }

  void _clearSourceScript() {
    setState(() {
      _sourceScriptUrl = '';
      _sourceScriptName = '';
    });
  }

  /// 编辑模式：拉取任务详情与验收轮次回填表单。
  Future<void> _loadForEdit() async {
    setState(() => _loading = true);
    try {
      final repo = ref.read(demandRepositoryProvider);
      final id = widget.demandId!;
      final task = await repo.demandDetail(id);
      final stages = await repo.demandStages(id);
      if (!mounted) return;
      setState(() {
        _editingTask = task;
        _titleCtrl.text = task.title ?? '';
        _budgetCtrl.text = task.budget == null
            ? ''
            : (task.budget! / 100).toStringAsFixed(task.budget! % 100 == 0 ? 0 : 2);
        _requirementCtrl.text = task.requirement ?? '';
        _tagsCtrl.text = task.tags ?? '';
        _contactCtrl.text = task.contactInfo ?? '';
        _genreId = task.genreId;
        _deadline = task.deadline;
        _taskType = DemandTaskType.normalize(task.taskType);
        _sourceWorkId = task.sourceWorkId;
        _sourceScriptUrl = task.sourceScriptUrl ?? '';
        _sourceScriptName = task.sourceScriptName ?? '';
        _episodesCtrl.text = (task.totalEpisodes != null && task.totalEpisodes! > 0)
            ? '${task.totalEpisodes}'
            : '';
        for (final r in _stageRows) {
          r.dispose();
        }
        _stageRows.clear();
        // 末位轮视为固定的最后一轮验收：不进可编辑列表，仅回填其时限
        final editable = stages.isEmpty ? <DemandStage>[] : stages.sublist(0, stages.length - 1);
        if (stages.isNotEmpty) {
          final lastStage = stages.last;
          _lastHoursCtrl.text =
              '${((lastStage.durationDays ?? 0) * 24) + (lastStage.durationHours ?? 0)}';
        } else if ((task.durationHours ?? 0) > 0) {
          // 历史整单任务无轮次数据时，用整单时限回填最后一轮，避免编辑时必须重填
          _lastHoursCtrl.text = '${task.durationHours}';
        }
        for (final s in editable) {
          final row = _StageRow(order: _stageRows.length + 1, onChanged: _onAmountsChanged);
          row.episodeCtrl.text = '${s.episodeTo ?? 0}';
          row.amountCtrl.text = s.amount == null
              ? ''
              : (s.amount! / 100).toStringAsFixed(s.amount! % 100 == 0 ? 0 : 2);
          row.hoursCtrl.text =
              '${((s.durationDays ?? 0) * 24) + (s.durationHours ?? 0)}';
          _stageRows.add(row);
        }
        _loading = false;
      });
      if (_isStoryboard) _loadSourceWorks();
    } catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      showAppToast(context, '加载任务信息失败：$e');
    }
  }

  /// 动态验收轮次行：每行包含 [episodeCtrl, amountCtrl]
  final List<_StageRow> _stageRows = [];

  @override
  void dispose() {
    _titleCtrl.dispose();
    _budgetCtrl.dispose();
    _requirementCtrl.dispose();
    _tagsCtrl.dispose();
    _contactCtrl.dispose();
    _episodesCtrl.dispose();
    _lastHoursCtrl.dispose();
    for (final r in _stageRows) { r.dispose(); }
    super.dispose();
  }

  void _addStageRow() {
    setState(() => _stageRows.add(_StageRow(order: _stageRows.length + 1, onChanged: _onAmountsChanged)));
  }

  void _removeStageRow(int index) {
    final r = _stageRows.removeAt(index);
    r.dispose();
    // 重新编号
    for (var i = 0; i < _stageRows.length; i++) {
      _stageRows[i].order = i + 1;
    }
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(_isEdit ? '编辑任务' : '发布任务'),
        backgroundColor: Colors.white,
        foregroundColor: Colors.black,
        elevation: 0.5,
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _notEditable
              ? _buildNotEditableView()
              : Form(
        key: _formKey,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (_rejectNotice != null) ...[
              _rejectNotice!,
              const SizedBox(height: 16),
            ],
            _buildTaskTypeSection(),
            const SizedBox(height: 16),
            if (_isStoryboard) ...[
              _buildSourceScriptSection(),
              const SizedBox(height: 16),
            ],
            _field('任务标题 *', _titleCtrl, validator: (v) => (v == null || v.trim().isEmpty) ? '请输入标题' : null),
            const SizedBox(height: 12),
            _genreDropdown(),
            const SizedBox(height: 12),
            _field('预算（元）*', _budgetCtrl, keyboardType: TextInputType.number,
                validator: (v) => (v == null || v.trim().isEmpty) ? '请输入预算' : null),
            const SizedBox(height: 12),
            _deadlineField(),
            const SizedBox(height: 12),
            _field('标签（逗号分隔）', _tagsCtrl),
            const SizedBox(height: 12),
            _field('联系方式（仅接单者可见）', _contactCtrl),
            const SizedBox(height: 12),
            _multilineField('需求描述 *', _requirementCtrl,
                hintText: _requirementHint,
                validator: (v) => (v == null || v.trim().isEmpty) ? '请输入需求描述' : null),
            const SizedBox(height: 20),
            // ==================== 验收设置 ====================
            _buildStageSection(),
            const SizedBox(height: 16),
            _buildAuditHint(),
            const SizedBox(height: 24),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                onPressed: _submitting ? null : _submit,
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.primary,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                ),
                child: Text(_submitting
                    ? '提交中...'
                    : (_isEdit ? '保存并重新提交审核' : '提交平台审核')),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ==================== 审核态 ====================

  /// 已审核通过（open 及之后）的任务不允许端上再改，只能看或联系平台。
  bool get _editable =>
      !_isEdit || (_editingTask?.isEditableByPublisher ?? false);

  /// 详情还没回来时先按可编辑渲染（加载遮罩盖住），回来后自动切到只读提示。
  bool get _notEditable => _isEdit && _editingTask != null && !_editable;

  Widget _buildNotEditableView() {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: Colors.orange.withOpacity(0.08),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Text(
            '任务已通过审核（当前状态：${_editingTask?.statusLabel ?? '未知'}），'
            '如需调整请联系平台客服。逐轮验收、延时审批与关闭征集均由平台处理。',
            style: TextStyle(fontSize: 13, height: 1.5, color: Colors.orange.shade800),
          ),
        ),
        const SizedBox(height: 16),
        SizedBox(
          width: double.infinity,
          child: OutlinedButton(
            onPressed: () => context.canPop()
                ? context.pop()
                : context.go(RoutePath.demandDetailUrl(widget.demandId!)),
            child: const Text('返回任务详情'),
          ),
        ),
      ],
    );
  }

  /// 审核未通过时表单顶部的驳回意见（改完提交即重新送审，后端会清空该意见）。
  Widget? get _rejectNotice {
    final task = _editingTask;
    if (task == null || task.status != DemandStatus.rejected) return null;
    final remark = (task.auditRemark ?? '').trim();
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.danger.withOpacity(0.06),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppColors.danger.withOpacity(0.28)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.error_outline, size: 16, color: AppColors.danger),
              SizedBox(width: 6),
              Text('审核未通过',
                  style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: AppColors.danger)),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            remark.isEmpty ? '平台未填写具体意见，请按提示调整后重新提交。' : remark,
            style: const TextStyle(fontSize: 12.5, height: 1.5),
          ),
          const SizedBox(height: 4),
          Text('修改后点「保存并重新提交审核」即重新排队。',
              style: TextStyle(fontSize: 11.5, color: Colors.grey.shade600)),
        ],
      ),
    );
  }

  // ==================== 任务类型 ====================

  /// 需求描述引导文案随类型分化：分镜类要写清镜头规格，剧本+分镜类两者都要写。
  String get _requirementHint {
    switch (_taskType) {
      case DemandTaskType.storyboard:
        return '分镜规格（每集镜头数、分镜表格式、标注粒度、交付格式）、对源剧本的处理要求…';
      case DemandTaskType.scriptStoryboard:
        return '剧本要求 + 分镜规格（每集镜头数、分镜表格式、标注粒度、交付格式）…';
      default:
        return '题材定位、人物小传要求、交付格式、每集字数与时长…';
    }
  }

  /// 轮次口径随类型分化：分镜类按源剧本集数分轮，剧本+分镜类每轮同时核对两者。
  String get _stageNote {
    const base = '可不添加中间轮次，最后一轮验收会自动生成并验收到总集数。';
    switch (_taskType) {
      case DemandTaskType.storyboard:
        return '按源剧本集数分轮交付分镜。$base';
      case DemandTaskType.scriptStoryboard:
        return '每轮验收同时核对剧本作品与分镜（分镜以文件链接或交付说明随本轮提交）。$base';
      default:
        return base;
    }
  }

  Widget _buildTaskTypeSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Row(
          children: [
            Icon(Icons.category_outlined, color: AppColors.primary),
            SizedBox(width: 4),
            Text('任务类型',
                style: TextStyle(
                    fontSize: 16, fontWeight: FontWeight.w600, color: AppColors.text1)),
          ],
        ),
        const SizedBox(height: 4),
        Text('决定创作者每轮交付什么、走哪条审核链路；送审前可改，审核通过后如需调整请联系平台。',
            style: TextStyle(fontSize: 12, color: Colors.grey.shade600, height: 1.4)),
        const SizedBox(height: 10),
        for (final type in DemandTaskType.values) _buildTypeCard(type),
      ],
    );
  }

  Widget _buildTypeCard(String type) {
    final selected = _taskType == type;
    final accent = DemandTaskType.colorOf(type);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: () => _onTaskTypeChanged(type),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: selected ? accent.withOpacity(0.06) : Colors.grey.shade50,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: selected ? accent : Colors.grey.shade200,
              width: selected ? 1.4 : 1,
            ),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                selected ? Icons.radio_button_checked : Icons.radio_button_unchecked,
                size: 18,
                color: selected ? accent : Colors.grey.shade400,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      DemandTaskType.labelOf(type),
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                        color: selected ? accent : AppColors.text1,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      DemandTaskType.deliverHintOf(type),
                      style: const TextStyle(
                          fontSize: 11.5, height: 1.4, color: AppColors.text3),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 源剧本：分镜类任务必填项。本人作品与上传文件至少提供一种，可并存。
  Widget _buildSourceScriptSection() {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: DemandTaskType.colorOf(_taskType).withOpacity(0.05),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: DemandTaskType.colorOf(_taskType).withOpacity(0.3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.description_outlined,
                  size: 16, color: DemandTaskType.colorOf(_taskType)),
              const SizedBox(width: 4),
              Text('源剧本',
                  style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: DemandTaskType.colorOf(_taskType))),
            ],
          ),
          const SizedBox(height: 6),
          Text('选择本人作品或上传剧本文件，至少提供一种；创作者在接单前可查看源剧本评估工作量。',
              style: TextStyle(fontSize: 11.5, height: 1.4, color: Colors.grey.shade600)),
          const SizedBox(height: 10),
          DropdownButtonFormField<int?>(
            value: _sourceWorkId,
            decoration: const InputDecoration(
              labelText: '关联本人作品',
              border: OutlineInputBorder(),
              isDense: true,
            ),
            items: [
              const DropdownMenuItem<int?>(
                  value: null, child: Text('不关联作品（只上传文件）')),
              ..._sourceWorks.map(
                (w) => DropdownMenuItem<int?>(
                  value: w.workId,
                  child: Text(
                    w.status == 'on_shelf' ? '${w.title ?? ''}（已上架）' : (w.title ?? ''),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
            ],
            onChanged: _loadingSourceWorks
                ? null
                : (v) => setState(() => _sourceWorkId = v),
          ),
          if (_loadingSourceWorks) ...[
            const SizedBox(height: 8),
            const Text('作品列表加载中…',
                style: TextStyle(fontSize: 11.5, color: AppColors.text3)),
          ],
          const SizedBox(height: 10),
          Row(
            children: [
              OutlinedButton.icon(
                onPressed: _uploadingScript ? null : _pickSourceScript,
                icon: _uploadingScript
                    ? const SizedBox(
                        width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.upload_file, size: 16),
                label: Text(_uploadingScript
                    ? '上传中…'
                    : (_sourceScriptUrl.isEmpty ? '上传剧本文件' : '重新上传')),
                // 主题 minimumSize 为 Size.fromHeight(44)（最小宽度无限），
                // 在 Row 中会收到无限宽约束导致整个区块布局崩溃，此处覆盖为有限最小宽度。
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppColors.primary,
                  minimumSize: const Size(0, 44),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _sourceScriptName.isEmpty
                    ? Text(_sourceWorkId == null ? '未选作品、未上传文件' : '已选作品，可不上传文件',
                        style: TextStyle(fontSize: 11.5, color: Colors.grey.shade600))
                    : Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: Text(_sourceScriptName,
                                style: const TextStyle(fontSize: 11.5, height: 1.3),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis),
                          ),
                          GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: _clearSourceScript,
                            child: const Padding(
                              padding: EdgeInsets.only(left: 6),
                              child: Text('移除',
                                  style: TextStyle(fontSize: 11.5, color: AppColors.danger)),
                            ),
                          ),
                        ],
                      ),
              ),
            ],
          ),
          Text('支持 txt / doc / docx / pdf，不超过 10MB。',
              style: TextStyle(fontSize: 11, color: Colors.grey.shade500)),
        ],
      ),
    );
  }

  // ==================== 验收设置区块 ====================

  Widget _buildStageSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Icon(Icons.fact_check_outlined, color: AppColors.primary),
            const SizedBox(width: 4),
            const Text('验收设置',
                style: TextStyle(
                    fontSize: 16, fontWeight: FontWeight.w600, color: AppColors.text1)),
            const SizedBox(width: 8),
            Expanded(
              child: Text('（总集数必填，最后一轮验收自动生成）',
                  style: TextStyle(fontSize: 12, color: Colors.grey.shade600)),
            ),
          ],
        ),
        const SizedBox(height: 12),
        _field('总集数 *', _episodesCtrl,
            keyboardType: TextInputType.number,
            validator: (v) => (int.tryParse(v?.trim() ?? '') ?? 0) <= 0 ? '请输入总集数' : null),
        const SizedBox(height: 12),
        // 中间轮次（可选）
        ..._stageRows.asMap().entries.map((entry) => _buildStageRow(entry.key, entry.value)),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          onPressed: _addStageRow,
          icon: const Icon(Icons.add, size: 18),
          label: const Text('添加验收轮次'),
          style: OutlinedButton.styleFrom(foregroundColor: AppColors.text1),
        ),
        const SizedBox(height: 4),
        Text(_stageNote,
            style: TextStyle(fontSize: 12, color: Colors.grey.shade600, height: 1.4)),
        // 固定最后一轮验收：填好总集数后直接出现，集数/金额锁定，仅小时时限可填
        if (_hasValidTotalEpisodes) _buildLastStageCard(),
        // 分配对比
        if (_stageRows.isNotEmpty) ...[
          const SizedBox(height: 8),
          _buildAmountSummary(),
        ],
      ],
    );
  }

  Widget _buildStageRow(int index, _StageRow row) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: Colors.grey.shade50,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: Colors.grey.shade200),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Text('第${row.order}轮',
                    style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                const Spacer(),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.remove_circle_outline, color: Colors.red, size: 20),
                  onPressed: () => _removeStageRow(index),
                ),
              ],
            ),
            Row(
              children: [
                Expanded(
                  child: TextFormField(
                    controller: row.episodeCtrl,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: '截止集数',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextFormField(
                    controller: row.amountCtrl,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: '金额(元)',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            TextFormField(
              controller: row.hoursCtrl,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: '本轮时限（小时）',
                border: OutlineInputBorder(),
                isDense: true,
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 送审说明：取代原来的托管付款提示——发布不再需要先付钱，而是先过平台审核。
  Widget _buildAuditHint() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.primary.withOpacity(0.06),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppColors.primary.withOpacity(0.25)),
      ),
      child: const Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.workspace_premium_outlined, size: 18, color: AppColors.primary),
          SizedBox(width: 8),
          Expanded(
            child: Text(
              '提交后任务先进入平台审核，审核通过才会在任务广场曝光并开放接单；'
              '审核未通过会给出书面意见，可修改后重新提交。'
              '逐轮验收、延时审批与关闭征集均由平台处理，验收通过后按轮结算。',
              style: TextStyle(fontSize: 12.5, height: 1.5),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildAmountSummary() {
    final budgetFen = _yuanTextToFen(_budgetCtrl.text);
    int allocatedFen = 0;
    for (final r in _stageRows) {
      allocatedFen += _yuanTextToFen(r.amountCtrl.text);
    }
    final ok = allocatedFen <= budgetFen;
    final remainFen = budgetFen - allocatedFen;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: ok ? Colors.green.shade50 : Colors.orange.shade50,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Row(
        children: [
          Icon(ok ? Icons.check_circle : Icons.warning_amber, size: 16,
              color: ok ? Colors.green : Colors.orange),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              ok
                  ? '已填写 ¥${(allocatedFen / 100).toStringAsFixed(2)} / 预算 ¥${(budgetFen / 100).toStringAsFixed(2)}（不超过预算即可，剩余将自动作为最后一轮金额）'
                  : '已填写 ¥${(allocatedFen / 100).toStringAsFixed(2)}，超出预算 ¥${(-remainFen / 100).toStringAsFixed(2)}，请调减各轮金额',
              style: TextStyle(
                  fontSize: 12.5,
                  height: 1.4,
                  color: ok ? Colors.green.shade800 : Colors.orange.shade800),
            ),
          ),
        ],
      ),
    );
  }

  /// 最后一轮验收（固定存在）：集数=总集数、金额=预算-已填写之和，均只读动态展示；仅时限可填写。
  Widget _buildLastStageCard() {
    final budgetFen = _yuanTextToFen(_budgetCtrl.text);
    int allocatedFen = 0;
    for (final r in _stageRows) {
      allocatedFen += _yuanTextToFen(r.amountCtrl.text);
    }
    final remainFen = budgetFen - allocatedFen;
    final totalEp = int.tryParse(_episodesCtrl.text.trim());
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: AppColors.primary.withOpacity(0.05),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppColors.primary.withOpacity(0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.lock_outline, size: 15, color: AppColors.primary),
              SizedBox(width: 4),
              Expanded(
                child: Text('最后一轮验收（自动生成，集数与金额不可修改）',
                    style: TextStyle(
                        fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.text1)),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            '截止集数：第 ${totalEp != null && totalEp > 0 ? '$totalEp' : '？'} 集（=总集数） · '
            '金额：¥${((remainFen > 0 ? remainFen : 0) / 100).toStringAsFixed(2)}'
            '（=预算减已填写轮次，为 0 时本轮不另行放款）',
            style: const TextStyle(fontSize: 12.5, height: 1.5),
          ),
          const SizedBox(height: 8),
          TextFormField(
            controller: _lastHoursCtrl,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(
              labelText: '最后一轮验收时限（小时）',
              border: OutlineInputBorder(),
              isDense: true,
            ),
          ),
        ],
      ),
    );
  }

  // ==================== 原有 widget ====================

  Widget _field(String label, TextEditingController ctrl, {TextInputType? keyboardType, String? Function(String?)? validator}) {
    return TextFormField(
      controller: ctrl,
      keyboardType: keyboardType,
      validator: validator,
      decoration: InputDecoration(labelText: label, border: const OutlineInputBorder()),
    );
  }

  Widget _multilineField(String label, TextEditingController ctrl,
      {String? hintText, String? Function(String?)? validator}) {
    return TextFormField(
      controller: ctrl,
      validator: validator,
      maxLines: 5,
      decoration: InputDecoration(
        labelText: label,
        hintText: hintText,
        hintStyle: const TextStyle(fontSize: 12, color: AppColors.text3),
        alignLabelWithHint: true,
        border: const OutlineInputBorder(),
      ),
    );
  }

  Widget _genreDropdown() {
    const genres = DemandGenre.labels;
    return DropdownButtonFormField<int>(
      value: _genreId,
      hint: const Text('选择分类 *'),
      decoration: const InputDecoration(labelText: '分类', border: OutlineInputBorder()),
      items: genres.entries.map((e) => DropdownMenuItem(value: e.key, child: Text(e.value))).toList(),
      onChanged: (v) => setState(() => _genreId = v),
      validator: (v) => v == null ? '请选择分类' : null,
    );
  }

  Widget _deadlineField() {
    return InkWell(
      onTap: () async {
        // 日历锚点统一取北京墙钟的今天，设备时区不参与业务日期口径
        final today = AppTime.nowBeijing();
        final anchor = DateTime(today.year, today.month, today.day);
        final init = _deadline == null
            ? anchor.add(const Duration(days: 30))
            : _wallClock(_deadline!);
        final picked = await showDatePicker(
          context: context,
          // 已存的截止日期按北京墙钟回填；历史单可能已过期，钳到今日常量域内避免断言失败
          initialDate: init.isBefore(anchor) ? anchor : init,
          firstDate: anchor,
          lastDate: anchor.add(const Duration(days: 365)),
        );
        if (picked != null) {
          // 选择器给的是设备墙钟日历日，换算成该日北京零点的时刻再下发，
          // 这样 AppTime.formatDate 回读与后端 yyyy-MM-dd 口径完全一致
          setState(() => _deadline =
              DateTime.utc(picked.year, picked.month, picked.day)
                  .subtract(AppTime.beijingOffset));
        }
      },
      child: InputDecorator(
        decoration: const InputDecoration(labelText: '截止日期 *', border: OutlineInputBorder()),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(_deadline != null ? AppTime.formatDate(_deadline) : '请选择'),
            const Icon(Icons.calendar_today, size: 16, color: Colors.grey),
          ],
        ),
      ),
    );
  }

  /// 把某个时刻的北京墙钟日历日还原成本地 DateTime，供日期选择器展示。
  DateTime _wallClock(DateTime instant) {
    final b = AppTime.beijing(instant);
    return DateTime(b.year, b.month, b.day);
  }

  /// 元字符串 → 分（四舍五入）。表单里的金额一律按元填写，下发前才换算成分。
  static int _yuanTextToFen(String raw) =>
      ((double.tryParse(raw.trim()) ?? 0) * 100).round();

  // ==================== 提交 ====================

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    if (_deadline == null) {
      showAppToast(context, '请选择截止日期');
      return;
    }
    final budgetFen = _yuanTextToFen(_budgetCtrl.text);
    if (budgetFen <= 0) {
      showAppToast(context, '请输入有效预算金额');
      return;
    }
    // 分镜类任务必须先给出源剧本，否则接单者无法评估工作量（后端同口径再校验一次）
    if (_isStoryboard && _sourceWorkId == null && _sourceScriptUrl.isEmpty) {
      showAppToast(context, '请关联源剧本作品或上传剧本文件（至少一种）');
      return;
    }

    // 总集数必填（后端 400「请填写总集数」）；无论是否添加中间轮次，都固定生成最后一轮验收
    final totalEpisodes = int.tryParse(_episodesCtrl.text.trim());
    if (totalEpisodes == null || totalEpisodes <= 0) {
      showAppToast(context, '请填写总集数');
      return;
    }
    int sumAmountFen = 0;
    int prevEp = 0;
    final stagesPayload = <Map<String, dynamic>>[];
    for (var i = 0; i < _stageRows.length; i++) {
      final row = _stageRows[i];
      final ep = int.tryParse(row.episodeCtrl.text.trim()) ?? 0;
      final amtFen = _yuanTextToFen(row.amountCtrl.text);
      final hours = int.tryParse(row.hoursCtrl.text.trim()) ?? 0;
      if (ep <= prevEp) {
        showAppToast(context, '第${i + 1}轮集数必须大于上一轮');
        return;
      }
      if (ep >= totalEpisodes) {
        showAppToast(context, '第${i + 1}轮集数必须小于总集数（最后一轮验收固定验收到总集数）');
        return;
      }
      if (amtFen <= 0) {
        showAppToast(context, '第${i + 1}轮金额必须大于0');
        return;
      }
      if (hours <= 0) {
        showAppToast(context, '第${i + 1}轮验收时限（小时）必须大于0');
        return;
      }
      prevEp = ep;
      sumAmountFen += amtFen;
      // 轮次金额下发的是元，与 budget（分）口径不同，别在这里乘 100
      stagesPayload.add({
        'stageOrder': i + 1,
        'episodeTo': ep,
        'amount': amtFen / 100.0,
        'durationDays': 0,
        'durationHours': hours,
      });
    }
    // 中间轮金额之和允许小于预算（剩余归最后一轮），但不允许超过
    if (sumAmountFen > budgetFen) {
      showAppToast(context, '各轮金额之和不能超过预算');
      return;
    }
    // 固定追加最后一轮验收：集数=总集数、金额=剩余，时限由需求方填写
    final lastHours = int.tryParse(_lastHoursCtrl.text.trim()) ?? 0;
    if (lastHours <= 0) {
      showAppToast(context, '请填写最后一轮验收时限（小时）');
      return;
    }
    stagesPayload.add({
      'stageOrder': _stageRows.length + 1,
      'episodeTo': totalEpisodes,
      'amount': (budgetFen - sumAmountFen) / 100.0,
      'durationDays': 0,
      'durationHours': lastHours,
    });

    setState(() => _submitting = true);
    try {
      final repo = ref.read(demandRepositoryProvider);
      final deadlineStr = AppTime.formatDate(_deadline);
      final tags = _tagsCtrl.text.trim();
      // sys_demand.duration_hours 是首轮时限的镜像列（广场卡片与接单前的整单时限都读它），
      // 不传则服务端落默认时限，需求方填的第 1 轮时限会在整单口径上失真。
      final firstStageHours = stagesPayload.first['durationHours'] as int?;
      final contact = _contactCtrl.text.trim();
      // 源剧本三件套仅分镜类下发；其余类型后端会清空残留字段
      final sourceWorkId = _isStoryboard ? _sourceWorkId : null;
      final sourceScriptUrl =
          _isStoryboard && _sourceScriptUrl.isNotEmpty ? _sourceScriptUrl : null;
      final sourceScriptName =
          _isStoryboard && _sourceScriptName.isNotEmpty ? _sourceScriptName : null;
      if (_isEdit) {
        final wasRejected = _editingTask?.status == DemandStatus.rejected;
        await repo.updateDemand(
          demandId: widget.demandId!,
          title: _titleCtrl.text.trim(),
          genreId: _genreId,
          budget: budgetFen,
          deadline: deadlineStr,
          requirement: _requirementCtrl.text.trim(),
          contactInfo: contact.isEmpty ? null : contact,
          tags: tags,
          totalEpisodes: totalEpisodes,
          // sys_demand.duration_hours 是首轮时限的镜像列，不传则落服务端默认时限，
          // 广场卡片与接单前的整单时限展示都会失真。
          durationHours: firstStageHours,
          taskType: _taskType,
          sourceWorkId: sourceWorkId,
          sourceScriptUrl: sourceScriptUrl,
          sourceScriptName: sourceScriptName,
          stages: stagesPayload,
        );
        if (mounted) {
          ref.invalidate(demandDetailProvider(widget.demandId!));
          ref.invalidate(demandStagesProvider(widget.demandId!));
          showAppToast(context,
              wasRejected ? '已保存并重新提交审核，等待平台处理' : '已保存，修改内容重新送审');
          context.pop();
        }
      } else {
        final created = await repo.createDemand(
          title: _titleCtrl.text.trim(),
          genreId: _genreId,
          budget: budgetFen,
          deadline: deadlineStr,
          requirement: _requirementCtrl.text.trim(),
          contactInfo: contact.isEmpty ? null : contact,
          tags: tags.isEmpty ? null : tags,
          totalEpisodes: totalEpisodes,
          durationHours: firstStageHours,
          taskType: _taskType,
          sourceWorkId: sourceWorkId,
          sourceScriptUrl: sourceScriptUrl,
          sourceScriptName: sourceScriptName,
          stages: stagesPayload,
        );
        if (mounted) {
          showAppToast(context, '已提交平台审核，审核通过后进入任务广场');
          // 跳详情页：待审核态只有参与方看得到的那份视图
          final id = created.demandId ?? widget.demandId;
          if (id != null) {
            context.pushReplacement(RoutePath.demandDetailUrl(id));
          } else {
            context.pop();
          }
        }
      }
    } catch (e) {
      if (mounted) showAppToast(context, '${_isEdit ? '保存' : '发布'}失败：$e');
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }
}

/// 辅助类：验收轮次行控制器
class _StageRow {
  int order; // display-only 序号
  final VoidCallback? onChanged;
  final TextEditingController episodeCtrl = TextEditingController();
  final TextEditingController amountCtrl = TextEditingController();
  final TextEditingController hoursCtrl = TextEditingController();

  _StageRow({required this.order, this.onChanged}) {
    if (onChanged != null) {
      amountCtrl.addListener(onChanged!);
    }
  }

  void dispose() {
    episodeCtrl.dispose();
    amountCtrl.dispose();
    hoursCtrl.dispose();
  }
}
