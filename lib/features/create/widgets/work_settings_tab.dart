import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/router/route_paths.dart';
import '../../../core/theme/app_colors.dart';
import '../../bookstore/data/bookstore_models.dart';
import '../../bookstore/data/content_providers.dart';
import '../data/author_work_models.dart';
import '../data/author_work_providers.dart';
import 'work_delete_dialog.dart';

/// 工作台 Tab2：作品设置。
///
/// 标题 / 简介 / 标签 / 授权定价走 A 套 `PUT /users/me/works/{workId}`（updateWorkBase），
/// 其中标签为全量覆盖（主分类 1 + 主题 2 + 角色 2 + 情节 2，最多 7 个）；标签墙体系下作品不再设置分类。
/// 确权作品可自定义授权档位（名称/价格/增删，最低价同步为 price）；未确权作品只能设单一 price。
/// 封面修改已集成到工作台顶部封面，点击即可相册选图或 AI 生成并立即生效。
/// 编辑闸门：仅审核中锁定，其余状态（含审核通过）均可保存；审核通过作品改动后需重新提交审核。
class WorkSettingsTab extends ConsumerStatefulWidget {
  const WorkSettingsTab({super.key, required this.detail});

  final AuthorWorkDetail detail;

  @override
  ConsumerState<WorkSettingsTab> createState() => _WorkSettingsTabState();
}

/// 作品标签数量上限（主分类 1 + 主题 2 + 角色 2 + 情节 2 = 最多 7 个，后端同样按 400 拒绝超限）。
const int _kMaxWorkTags = 7;

class _WorkSettingsTabState extends ConsumerState<WorkSettingsTab>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  late final TextEditingController _titleCtrl;
  late final TextEditingController _summaryCtrl;

  /// 授权定价档位（名称 + 价格），作者可改名、增删。
  late final List<_TierDraft> _tiers;

  /// 打开页面时的档位快照；与当前一致 = 作者未改动定价。
  late final String _initialTiers;

  /// 未确权作品的单一售价（后端只允许 updateWorkBase 的 price 字段）。
  late final TextEditingController _singlePriceCtrl;
  late final String _initialSinglePrice;

  /// 多授权方式定价仅确权作品可用（后端 requireRegisteredCopyright）。
  bool get _registered =>
      widget.detail.work.copyrightRegistrationStatus == 'registered';
  bool _saving = false;
  bool _deleting = false;

  /// 已选标签ID（全量覆盖提交，仅变化时下发）。
  late final Set<int> _tagIds;
  int? _pendingChannelId;

  static const int _titleMax = 100;

  @override
  void initState() {
    super.initState();
    final work = widget.detail.work;
    _titleCtrl = TextEditingController(text: work.title);
    _summaryCtrl = TextEditingController(text: work.summary ?? '');
    // 旧数据无三档价时以单一价预填第一档，其余档位留空待作者补充。
    // 整数价不带小数尾巴（1999.0 应显示为 1999），与网页端价格输入保持一致。
    String tierText(double? v) {
      if (v == null || v <= 0) return '';
      return v == v.roundToDouble() ? v.toInt().toString() : v.toString();
    }
    final workTiers = work.effectiveLicensePrices;
    _tiers = workTiers.isEmpty
        ? [
            _TierDraft(
              licenseKey: 'non_exclusive',
              name: '非独家授权',
              price: tierText(work.price),
            ),
          ]
        : workTiers
            .map((tier) => _TierDraft(
                  licenseKey: tier.licenseKey,
                  name: tier.licenseName,
                  price: tierText(tier.price),
                ))
            .toList();
    _initialTiers = _tiersSignature();
    _singlePriceCtrl = TextEditingController(text: tierText(work.price));
    _initialSinglePrice = _singlePriceCtrl.text.trim();
    _pendingChannelId = work.channelId;
    _tagIds = widget.detail.tags.map((tag) => tag.tagId).toSet();
  }

  @override
  void dispose() {
    _titleCtrl.dispose();
    _summaryCtrl.dispose();
    for (final tier in _tiers) {
      tier.dispose();
    }
    _singlePriceCtrl.dispose();
    super.dispose();
  }

  /// 档位快照：key + 名称 + 价格，用于判断作者是否改动。
  String _tiersSignature() => _tiers
      .map((t) =>
          '${t.licenseKey ?? ''}|${t.nameCtrl.text.trim()}|${t.priceCtrl.text.trim()}')
      .join(';;');

  /// 解析并校验授权定价；返回 null 表示通过，否则为提示文案。
  ///
  /// 与后端 updateWorkLicensePrices 同口径：至少一档、名称 1-20 字且不重复、
  /// 价格非负、最多两位小数、上限 9999999999.99、最多 10 档。
  String? _validateTiers() {
    if (_tiers.isEmpty) return '请至少添加一种授权方式';
    if (_tiers.length > 10) return '授权方式最多添加 10 种';
    final names = <String>{};
    for (final tier in _tiers) {
      final name = tier.nameCtrl.text.trim();
      if (name.isEmpty) return '请填写授权方式名称';
      if (name.length > 20) return '授权方式名称「$name」超过 20 个字符';
      if (!names.add(name)) return '授权方式名称不能重复：$name';
      final text = tier.priceCtrl.text.trim();
      if (text.isEmpty) return '请填写「$name」的价格';
      final value = double.tryParse(text);
      if (value == null ||
          value < 0 ||
          value > 9999999999.99 ||
          !RegExp(r'^\d{1,10}(\.\d{1,2})?$').hasMatch(text)) {
        return '「$name」价格须为 0 到 9999999999.99，最多两位小数';
      }
    }
    return null;
  }

  /// 组装提交给后端的档位列表；未带 key 的新档位由后端生成。
  List<Map<String, dynamic>> _tierPayload() => _tiers
      .map((tier) => <String, dynamic>{
            if (tier.licenseKey != null) 'licenseKey': tier.licenseKey,
            'licenseName': tier.nameCtrl.text.trim(),
            'price': double.parse(tier.priceCtrl.text.trim()),
          })
      .toList();

  void _addTier() {
    if (_tiers.length >= 10) {
      _toast('授权方式最多添加 10 种');
      return;
    }
    setState(() {
      _tiers.add(_TierDraft(name: '', price: ''));
    });
  }

  void _removeTier(_TierDraft tier) {
    if (_tiers.length <= 1) {
      _toast('至少保留一种授权方式');
      return;
    }
    setState(() {
      _tiers.remove(tier);
      tier.dispose();
    });
  }

  Future<void> _save() async {
    final title = _titleCtrl.text.trim();
    if (title.isEmpty) {
      _toast('请输入作品标题');
      return;
    }
    if (title.length > _titleMax) {
      _toast('标题不能超过 $_titleMax 个字符');
      return;
    }
    // 档位快照与初始值完全一致 = 作者未改动定价（未确权作品可直接只存基本信息）；
    // 一旦改动，就按后端口径校验整组档位。
    List<Map<String, dynamic>>? licensePrices;
    double? singlePrice;
    if (_registered) {
      if (_tiersSignature() != _initialTiers) {
        final tierError = _validateTiers();
        if (tierError != null) {
          _toast(tierError);
          return;
        }
        licensePrices = _tierPayload();
      }
    } else {
      final text = _singlePriceCtrl.text.trim();
      if (text != _initialSinglePrice) {
        final value = double.tryParse(text);
        if (text.isEmpty ||
            value == null ||
            value < 0 ||
            value > 9999999999.99 ||
            !RegExp(r'^\d{1,10}(\.\d{1,2})?$').hasMatch(text)) {
          _toast('价格须为 0 到 9999999999.99，最多两位小数');
          return;
        }
        singlePrice = value;
      }
    }

    final workId = widget.detail.work.workId;
    final oldTagIds = widget.detail.tags.map((tag) => tag.tagId).toSet();
    final tagsChanged = _tagIds.length != oldTagIds.length ||
        !_tagIds.every(oldTagIds.contains);

    setState(() => _saving = true);
    try {
      // A 套一次提交基本信息 + 授权定价（仅定价变化时下发；未确权作品下发单一 price）。
      await ref.read(authorWorkRepositoryProvider).updateWorkBase(
            workId,
            title: title,
            summary: _summaryCtrl.text.trim(),
            tagIds: tagsChanged ? _tagIds.toList() : null,
            channelId: _pendingChannelId,
            price: singlePrice,
            licensePrices: licensePrices,
          );
      ref.invalidate(authorWorkDetailProvider(workId));
      ref.invalidate(authorWorkCatalogProvider(workId));
      // 失效整个 family，覆盖 all/draft/reviewing/revision/rejected/published（审核通过）。
      ref.invalidate(myWorksPageProvider);
      if (!mounted) return;
      _toast('保存成功');
    } on ApiException catch (e) {
      _toast(e.message);
    } catch (_) {
      _toast('保存失败，请稍后重试');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _deleteWork() async {
    if (_saving || _deleting) return;
    setState(() => _deleting = true);
    final work = widget.detail.work;
    final deleted = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => WorkDeleteDialog(
        workId: work.workId,
        title: work.title.isEmpty ? '未命名作品' : work.title,
      ),
    );
    if (!mounted) return;
    setState(() => _deleting = false);
    if (deleted != true) return;
    ref.invalidate(myWorksPageProvider);
    _toast('作品已删除');
    if (Navigator.of(context).canPop()) {
      Navigator.of(context).pop();
    } else {
      context.go(RoutePath.create);
    }
  }

  /// 打开标签多选弹窗。
  ///
  /// 弹窗内改动的是临时集合，点「确定」才回写；点「取消」/ 下滑关闭视为放弃修改。
  Future<void> _openTagPicker(List<TagItem> tags) async {
    if (tags.isEmpty) {
      _toast('暂无可用标签');
      return;
    }
    final picked = await showModalBottomSheet<_TagPickerResult>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.card,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadius.r)),
      ),
      builder: (_) => _TagPickerSheet(
        tags: tags,
        initial: _tagIds,
        initialChannelId: _pendingChannelId ?? 146,
        maxCount: _kMaxWorkTags,
      ),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _tagIds
        ..clear()
        ..addAll(picked.tagIds);
      _pendingChannelId = picked.channelId;
    });
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  /// 清爽的浅灰圆角输入框样式（覆写全局 OutlineInputBorder，避免白卡套灰框双重边框）。
  InputDecoration _softInputDecoration({
    required String hintText,
    String? prefixText,
    EdgeInsetsGeometry contentPadding =
        const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
  }) {
    final border = OutlineInputBorder(
      borderRadius: BorderRadius.circular(10),
      borderSide: BorderSide.none,
    );
    final focusedBorder = OutlineInputBorder(
      borderRadius: BorderRadius.circular(10),
      borderSide: const BorderSide(color: AppColors.primary, width: 1),
    );
    return InputDecoration(
      hintText: hintText,
      hintStyle: const TextStyle(fontSize: 14, color: AppColors.placeholder),
      prefixText: prefixText,
      prefixStyle: const TextStyle(
        fontSize: 14,
        fontWeight: FontWeight.w600,
        color: AppColors.text1,
      ),
      filled: true,
      fillColor: AppColors.fill,
      isDense: true,
      counterText: '',
      contentPadding: contentPadding,
      border: border,
      enabledBorder: border,
      disabledBorder: border,
      focusedBorder: focusedBorder,
    );
  }

  /// 目标读者分段切换按钮（放入圆角浅灰槽内，选中态墨黑实底 + 白字）。
  Widget _buildChannelBtn(
      String label, int channelId, bool editable, List<TagItem> allTags) {
    final isSelected = _pendingChannelId == channelId;
    return GestureDetector(
      onTap: editable
          ? () => setState(() {
                // 切换频道时清掉不属于该频道的已选标签，避免跨频道标签混存
                if (_pendingChannelId != channelId) {
                  _tagIds.removeWhere((id) {
                    final matched = allTags.where((t) => t.tagId == id);
                    if (matched.isEmpty) return false;
                    final tag = matched.first;
                    return tag.channelId != null && tag.channelId != channelId;
                  });
                }
                _pendingChannelId = channelId;
              })
          : null,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 6),
        decoration: BoxDecoration(
          color: isSelected ? AppColors.primary : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 13,
            fontWeight: isSelected ? FontWeight.w600 : FontWeight.w500,
            color: isSelected ? Colors.white : AppColors.text2,
          ),
        ),
      ),
    );
  }

  Widget _tierRow(_TierDraft tier, bool editable) {
    const labelStyle = TextStyle(fontSize: 13, color: AppColors.text2);
    return Container(
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.fromLTRB(12, 8, 6, 8),
      decoration: BoxDecoration(
        color: AppColors.fill,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        children: [
          Row(
            children: [
              const SizedBox(
                width: 66,
                child: Text('名称', style: labelStyle),
              ),
              Expanded(
                child: TextField(
                  controller: tier.nameCtrl,
                  enabled: editable,
                  maxLength: 20,
                  style: const TextStyle(fontSize: 14, color: AppColors.text1),
                  decoration: const InputDecoration(
                    hintText: '如：短剧改编授权',
                    hintStyle:
                        TextStyle(fontSize: 13.5, color: AppColors.placeholder),
                    filled: false,
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    disabledBorder: InputBorder.none,
                    isDense: true,
                    contentPadding: EdgeInsets.symmetric(vertical: 6),
                    counterText: '',
                  ),
                ),
              ),
              if (editable)
                IconButton(
                  onPressed: () => _removeTier(tier),
                  icon: const Icon(Icons.remove_circle_outline, size: 19),
                  color: AppColors.text3,
                  tooltip: '删除该授权方式',
                  visualDensity: VisualDensity.compact,
                ),
            ],
          ),
          Divider(height: 1, color: AppColors.divider.withOpacity(0.6)),
          Row(
            children: [
              const SizedBox(
                width: 66,
                child: Text('价格（元）', style: labelStyle),
              ),
              Expanded(
                child: TextField(
                  controller: tier.priceCtrl,
                  enabled: editable,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  style: const TextStyle(fontSize: 14, color: AppColors.text1),
                  decoration: const InputDecoration(
                    hintText: '请输入价格',
                    hintStyle:
                        TextStyle(fontSize: 13.5, color: AppColors.placeholder),
                    prefixText: '¥ ',
                    prefixStyle: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: AppColors.text1),
                    filled: false,
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    disabledBorder: InputBorder.none,
                    isDense: true,
                    contentPadding: EdgeInsets.symmetric(vertical: 6),
                  ),
                ),
              ),
              // 与上一行删除按钮等宽，保证两行输入框左右对齐。
              if (editable) const SizedBox(width: 40),
            ],
          ),
        ],
      ),
    );
  }

  Widget _sectionCard({required Widget child, EdgeInsetsGeometry? padding}) {
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.divider.withOpacity(0.55), width: 0.5),
        boxShadow: AppColors.cardShadow,
      ),
      child: child,
    );
  }

  Widget _sectionLabel(String text) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
      child: Text(
        text,
        style: const TextStyle(
          fontSize: 12.5,
          fontWeight: FontWeight.w600,
          color: AppColors.text3,
          letterSpacing: 0.4,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final work = widget.detail.work;
    final editable = work.editable;
    // 标签库全量启用标签（与分类页同一数据源 GET /content/tags）
    final tagsAsync = ref.watch(tagsProvider);
    final allTags = tagsAsync.valueOrNull ?? const <TagItem>[];
    final bottomInset = MediaQuery.of(context).padding.bottom;
    return ListView(
      padding: EdgeInsets.fromLTRB(16, 14, 16, 24 + bottomInset),
      children: [
        if (!editable) ...[
          const _Notice(
            icon: Icons.lock_outline,
            text: '作品正在审核中，暂不可修改；请等待审核完成后再编辑。',
          ),
          const SizedBox(height: 12),
        ],
        _sectionLabel('基础信息'),
        _sectionCard(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Text(
                    '作品名称',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: AppColors.text1,
                    ),
                  ),
                  const Spacer(),
                  ValueListenableBuilder<TextEditingValue>(
                    valueListenable: _titleCtrl,
                    builder: (_, value, __) => Text(
                      '${value.text.length}/$_titleMax',
                      style: const TextStyle(
                        fontSize: 11.5,
                        color: AppColors.text3,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _titleCtrl,
                maxLength: _titleMax,
                enabled: editable,
                style: const TextStyle(fontSize: 14.5, color: AppColors.text1),
                decoration: _softInputDecoration(hintText: '请输入作品名称'),
              ),
              const SizedBox(height: 16),
              const Text(
                '作品简介',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: AppColors.text1,
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _summaryCtrl,
                minLines: 3,
                maxLines: 5,
                enabled: editable,
                style: const TextStyle(
                  fontSize: 14,
                  height: 1.55,
                  color: AppColors.text1,
                ),
                decoration: _softInputDecoration(
                  hintText: '请输入作品简介',
                  contentPadding: const EdgeInsets.all(12),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),
        _sectionLabel('属性与定价'),
        _sectionCard(
          child: Column(
            children: [
              // 目标读者行
              Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                child: Row(
                  children: [
                    const Text(
                      '目标读者',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w500,
                        color: AppColors.text1,
                      ),
                    ),
                    const Spacer(),
                    Container(
                      padding: const EdgeInsets.all(3),
                      decoration: BoxDecoration(
                        color: AppColors.fill,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _buildChannelBtn('男频', 146, editable, allTags),
                          const SizedBox(width: 2),
                          _buildChannelBtn('女频', 147, editable, allTags),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              Divider(
                  height: 1,
                  indent: 16,
                  endIndent: 16,
                  color: AppColors.divider.withOpacity(0.6)),
              // 阅读标签行
              InkWell(
                onTap: editable && allTags.isNotEmpty
                    ? () => _openTagPicker(allTags)
                    : null,
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                  child: Row(
                    children: [
                      const Text(
                        '阅读标签',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w500,
                          color: AppColors.text1,
                        ),
                      ),
                      const SizedBox(width: 16),
                      Expanded(
                        child: tagsAsync.when(
                          loading: () => const Text('加载中…',
                              textAlign: TextAlign.right,
                              style: TextStyle(
                                  color: AppColors.text3, fontSize: 13)),
                          error: (_, __) => const Text('标签加载失败',
                              textAlign: TextAlign.right,
                              style: TextStyle(
                                  color: AppColors.text3, fontSize: 13)),
                          data: (tags) {
                            final selectedTags = tags
                                .where((t) => _tagIds.contains(t.tagId))
                                .toList();
                            return Row(
                              mainAxisAlignment: MainAxisAlignment.end,
                              children: [
                                Flexible(
                                  child: Text(
                                    selectedTags.isEmpty
                                        ? '请选择阅读标签'
                                        : selectedTags
                                            .map((t) => t.tagName)
                                            .join('、'),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    textAlign: TextAlign.right,
                                    style: TextStyle(
                                        color: selectedTags.isEmpty
                                            ? AppColors.text3
                                            : AppColors.text2,
                                        fontSize: 13.5),
                                  ),
                                ),
                                const SizedBox(width: 4),
                                const Icon(Icons.chevron_right,
                                    size: 18, color: AppColors.text3),
                              ],
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              Divider(
                  height: 1,
                  indent: 16,
                  endIndent: 16,
                  color: AppColors.divider.withOpacity(0.6)),
              // 角色头像入口：二级页内即选即存，不占用本页「保存」
              InkWell(
                onTap: editable
                    ? () => context.push(RoutePath.workCharactersUrl(
                          widget.detail.work.workId,
                          title: widget.detail.work.title,
                        ))
                    : null,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                      horizontal: 16, vertical: 14),
                  child: Row(
                    children: [
                      const Text(
                        '角色头像',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w500,
                          color: AppColors.text1,
                        ),
                      ),
                      const Spacer(),
                      Builder(builder: (context) {
                        final list = ref
                            .watch(workCharactersProvider(
                                widget.detail.work.workId))
                            .valueOrNull;
                        final total = list?.length ?? 0;
                        final done =
                            list?.where((c) => c.hasAvatar).length ?? 0;
                        return Text(
                          list == null ? '去设置' : '已设置 $done/$total 个',
                          style: const TextStyle(
                              fontSize: 13.5, color: AppColors.text2),
                        );
                      }),
                      const SizedBox(width: 4),
                      const Icon(Icons.chevron_right,
                          size: 18, color: AppColors.text3),
                    ],
                  ),
                ),
              ),
              Divider(
                  height: 1,
                  indent: 16,
                  endIndent: 16,
                  color: AppColors.divider.withOpacity(0.6)),
              // 授权定价：确权作品可自定义授权方式与价格；未确权作品只有单一售价
              Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _registered ? '授权定价' : '作品定价',
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: AppColors.text1,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      _registered
                          ? '可自行修改授权方式名称并添加档位；详情页展示最低价「¥xx 起」，询盘与直购按所选授权档计价。'
                          : '未完成版权登记的作品按单一价格售卖；完成确权后可设置多种授权方式与定价。',
                      style: const TextStyle(
                        fontSize: 12,
                        height: 1.5,
                        color: AppColors.text3,
                      ),
                    ),
                    if (_registered) ...[
                      for (final tier in _tiers) _tierRow(tier, editable),
                      if (editable) ...[
                        const SizedBox(height: 10),
                        SizedBox(
                          width: double.infinity,
                          child: OutlinedButton.icon(
                            onPressed: _addTier,
                            icon: const Icon(Icons.add, size: 17),
                            label: const Text('添加授权方式'),
                            style: OutlinedButton.styleFrom(
                              minimumSize: const Size.fromHeight(40),
                              foregroundColor: AppColors.text1,
                              side: BorderSide(
                                  color: AppColors.divider.withOpacity(0.9)),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(10),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ] else
                      Padding(
                        padding: const EdgeInsets.only(top: 12),
                        child: TextField(
                          controller: _singlePriceCtrl,
                          enabled: editable,
                          keyboardType: const TextInputType.numberWithOptions(
                              decimal: true),
                          style: const TextStyle(
                              fontSize: 14.5, color: AppColors.text1),
                          decoration: _softInputDecoration(
                            hintText: '留空表示议价',
                            prefixText: '¥ ',
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 22),
        Row(
          children: [
            Expanded(
              child: FilledButton(
                onPressed:
                    (editable && !_saving && !_deleting) ? _save : null,
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(48),
                  backgroundColor: AppColors.primary,
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                  textStyle: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                child: _saving
                    ? const SizedBox(
                        height: 20,
                        width: 20,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Text('保存'),
              ),
            ),
            const SizedBox(width: 10),
            Tooltip(
              message: '删除作品',
              child: SizedBox(
                width: 48,
                height: 48,
                child: OutlinedButton(
                  onPressed: (_saving || _deleting) ? null : _deleteWork,
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(48, 48),
                    padding: EdgeInsets.zero,
                    backgroundColor: AppColors.card,
                    foregroundColor: AppColors.danger,
                    side: BorderSide(color: AppColors.danger.withOpacity(0.32)),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  child: const Icon(Icons.delete_outline, size: 20),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

/// 标签多选弹窗：全量标签胶囊可多选，主分类 1 + 主题 2 + 角色 2 + 情节 2。
///
/// 内部维护临时集合，点「确定」通过 `Navigator.pop` 返回最终结果。
class _TagPickerResult {
  final Set<int> tagIds;
  final int channelId;
  _TagPickerResult({required this.tagIds, required this.channelId});
}

class _TagPickerSheet extends StatefulWidget {
  const _TagPickerSheet({
    required this.tags,
    required this.initial,
    required this.initialChannelId,
    required this.maxCount,
  });

  final List<TagItem> tags;
  final Set<int> initial;
  final int initialChannelId;
  final int maxCount;

  @override
  State<_TagPickerSheet> createState() => _TagPickerSheetState();
}

class _TagPickerSheetState extends State<_TagPickerSheet> {
  late final Set<int> _selected;
  bool _overflow = false;
  int _currentDimIndex = 0;
  int _currentChannelId = 146; // 默认男生频道

  // 维度配置
  final List<Map<String, dynamic>> _dimConfigs = [
    {'type': 'hot', 'title': '主分类', 'max': 1, 'required': true},
    {'type': 'theme', 'title': '主题', 'max': 2, 'required': false},
    {'type': 'role', 'title': '角色', 'max': 2, 'required': false},
    {'type': 'plot', 'title': '情节', 'max': 2, 'required': false},
  ];

  @override
  void initState() {
    super.initState();
    _selected = {...widget.initial};
    _currentChannelId = widget.initialChannelId;
  }

  void _toggle(TagItem tag) {
    setState(() {
      if (_selected.contains(tag.tagId)) {
        _selected.remove(tag.tagId);
        _overflow = false;
      } else {
        // 主分类是单选，选新的自动替换旧的
        if (tag.tagType == 'hot') {
          _selected.removeWhere((id) =>
              widget.tags.firstWhere((t) => t.tagId == id).tagType == 'hot');
          _selected.add(tag.tagId);
          _overflow = false;
          return;
        }
        // 其他维度是多选，按数量限制
        final selectedInType = _selected
            .where((id) =>
                widget.tags.firstWhere((t) => t.tagId == id).tagType ==
                tag.tagType)
            .length;
        final config = _dimConfigs.firstWhere((c) => c['type'] == tag.tagType);
        if (selectedInType >= config['max']) {
          _overflow = true;
        } else {
          _selected.add(tag.tagId);
          _overflow = false;
        }
      }
    });
  }

  bool get _canSubmit {
    final hotSelected = _selected
        .where((id) =>
            widget.tags.firstWhere((t) => t.tagId == id).tagType == 'hot')
        .length;
    return hotSelected >= 1;
  }

  @override
  Widget build(BuildContext context) {
    final currentDim = _dimConfigs[_currentDimIndex];
    final tagsInDim = widget.tags
        .where((t) =>
            t.tagType == currentDim['type'] &&
            (t.channelId == _currentChannelId || t.channelId == null))
        .toList();
    final selectedInDim =
        _selected.where((id) => tagsInDim.any((t) => t.tagId == id)).length;

    return SafeArea(
      child: SizedBox(
        height: MediaQuery.of(context).size.height * 0.85,
        child: Column(
          children: [
            // 顶部标题栏
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const Spacer(),
                  const Text('阅读标签',
                      style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                          color: AppColors.text1)),
                  const Spacer(),
                  GestureDetector(
                    onTap: _canSubmit
                        ? () => Navigator.of(context).pop(_TagPickerResult(
                            tagIds: _selected, channelId: _currentChannelId))
                        : null,
                    child: Text(
                      '确认',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: _canSubmit ? AppColors.text1 : AppColors.text3,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            // 说明文字
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  '主分类必选且只能选一个，主题、角色、情节最多可选两个',
                  style: TextStyle(fontSize: 12, color: AppColors.text3),
                ),
              ),
            ),
            if (_overflow)
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text('该分类已选满',
                      style: TextStyle(fontSize: 12, color: AppColors.warning)),
                ),
              ),
            const Divider(height: 1, color: AppColors.divider),
            // 主体：左侧维度导航 + 右侧标签墙
            Expanded(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // 左侧维度导航
                  Container(
                    width: 80,
                    color: AppColors.pageBackground,
                    child: ListView.builder(
                      itemCount: _dimConfigs.length,
                      itemBuilder: (context, index) {
                        final dim = _dimConfigs[index];
                        final isSelected = index == _currentDimIndex;
                        return GestureDetector(
                          onTap: () => setState(() => _currentDimIndex = index),
                          child: Container(
                            padding: const EdgeInsets.symmetric(vertical: 20),
                            color: isSelected
                                ? AppColors.card
                                : Colors.transparent,
                            child: Column(
                              children: [
                                Text(
                                  dim['title'],
                                  style: TextStyle(
                                    fontSize: 14,
                                    fontWeight: isSelected
                                        ? FontWeight.w600
                                        : FontWeight.normal,
                                    color: isSelected
                                        ? AppColors.text1
                                        : AppColors.text2,
                                  ),
                                ),
                                if (dim['required'])
                                  const Text('*',
                                      style: TextStyle(
                                          fontSize: 12,
                                          color: AppColors.warning)),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                  // 右侧标签墙
                  Expanded(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Text('* ${currentDim['title']}',
                                  style: const TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w600,
                                      color: AppColors.text1)),
                              const Spacer(),
                              Text('$selectedInDim/${currentDim['max']}',
                                  style: const TextStyle(
                                      fontSize: 12, color: AppColors.text3)),
                            ],
                          ),
                          const SizedBox(height: 16),
                          Wrap(
                            spacing: 10,
                            runSpacing: 10,
                            children: [
                              for (final tag in tagsInDim)
                                SizedBox(
                                  width: (MediaQuery.of(context).size.width -
                                          80 -
                                          32 -
                                          20) /
                                      3,
                                  child: _TagChip(
                                    label: tag.tagName,
                                    selected: _selected.contains(tag.tagId),
                                    onTap: () => _toggle(tag),
                                  ),
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 可选中标签胶囊（样式对齐分类页胶囊，增加选中态）。
class _TagChip extends StatelessWidget {
  const _TagChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: selected ? AppColors.primary.withOpacity(0.12) : AppColors.fill,
      borderRadius: BorderRadius.circular(AppRadius.rSmall),
      child: InkWell(
        borderRadius: BorderRadius.circular(AppRadius.rSmall),
        onTap: onTap,
        child: Container(
          height: 34,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(AppRadius.rSmall),
            border: Border.all(
              color: selected ? AppColors.primary : Colors.transparent,
              width: 0.5,
            ),
          ),
          child: Text(
            label,
            maxLines: 1,
            style: TextStyle(
              fontSize: 12,
              color: selected ? AppColors.text1 : AppColors.text2,
            ),
          ),
        ),
      ),
    );
  }
}

class _Notice extends StatelessWidget {
  const _Notice({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      color: AppColors.warning.withOpacity(0.12),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: AppColors.warning),
          const SizedBox(width: 8),
          Expanded(
            child: Text(text,
                style: const TextStyle(fontSize: 12, color: AppColors.text2)),
          ),
        ],
      ),
    );
  }
}

/// 授权定价档位编辑行（名称 + 价格控制器）。
///
/// licenseKey 为 null 表示新增档位，保存时由后端生成 c 开头的 key。
class _TierDraft {
  _TierDraft({this.licenseKey, String name = '', String price = ''})
      : nameCtrl = TextEditingController(text: name),
        priceCtrl = TextEditingController(text: price);

  final String? licenseKey;
  final TextEditingController nameCtrl;
  final TextEditingController priceCtrl;

  void dispose() {
    nameCtrl.dispose();
    priceCtrl.dispose();
  }
}
