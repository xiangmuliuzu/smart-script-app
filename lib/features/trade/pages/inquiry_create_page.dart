import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/app_toast.dart';
import '../../../shared/widgets/common_views.dart';
import '../../bookstore/data/bookstore_models.dart';
import '../../bookstore/data/content_providers.dart';
import '../data/trade_models.dart';
import '../data/trade_providers.dart';

void _showSuccess(BuildContext context, String msg) => showAppToast(context, msg);
void _showError(BuildContext context, String msg) => showAppToast(context, msg);

/// 发起询盘页（分工条目 3/9）
///
/// 从作品详情页进入，携带 workId 和作品基本信息；
/// 用户填写授权类型、用途、预算、留言后提交。
/// <p>
/// 版权分流：有版权作品需选授权类型（现状）；无版权（未确权）作品隐藏授权类型选择，
/// 提交 licenseType=null，后续接受报价将跳过合同直接进入付款。
class InquiryCreatePage extends ConsumerStatefulWidget {
  const InquiryCreatePage({super.key, this.workId, this.workTitle});

  final int? workId;
  final String? workTitle;

  @override
  ConsumerState<InquiryCreatePage> createState() => _InquiryCreatePageState();
}

class _InquiryCreatePageState extends ConsumerState<InquiryCreatePage> {
  final _formKey = GlobalKey<FormState>();
  String? _licenseType;
  final _intendedUseController = TextEditingController();
  final _budgetController = TextEditingController();
  final _messageController = TextEditingController();
  bool _submitting = false;

  @override
  void dispose() {
    _intendedUseController.dispose();
    _budgetController.dispose();
    _messageController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('发起询盘'),
        backgroundColor: Colors.white,
        foregroundColor: Colors.black,
        elevation: 0.5,
      ),
      body: _buildBody(),
    );
  }

  Widget _buildBody() {
    if (widget.workId == null) {
      return const ErrorView(
        message: '缺少作品信息',
        onRetry: null,
      );
    }

    // 版权状态：加载中/查询失败保守按「有版权」处理（展示并必选授权类型，
    // 与后端校验一致；若实为无版权，后端会归一忽略误传值）
    final copyrighted =
        ref.watch(copyrightStatusProvider(widget.workId!)).valueOrNull ?? true;
    // 作品详情：用于按作者配置的授权档位展示名称与标价（未配置时回退内置三档）。
    final detail = ref.watch(workDetailProvider(widget.workId!)).valueOrNull;

    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Form(
        key: _formKey,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // 作品信息卡片
            _buildWorkInfoCard(detail),
            const SizedBox(height: 24),

            // 授权类型：仅有版权作品展示选择器；无版权改为免签合同直达付款的提示
            _buildSectionTitle(copyrighted ? '授权类型 *' : '授权类型'),
            const SizedBox(height: 8),
            if (copyrighted)
              _buildLicenseTypeSelector(detail)
            else
              _buildNoCopyrightNotice(),
            const SizedBox(height: 16),

            // 预期用途
            _buildSectionTitle('预期用途 *'),
            const SizedBox(height: 8),
            TextFormField(
              controller: _intendedUseController,
              decoration: const InputDecoration(
                hintText: '请描述您的使用场景，如：改编为短剧、影视化等',
                border: OutlineInputBorder(),
              ),
              maxLines: 3,
              validator: (v) {
                if (v == null || v.trim().isEmpty) return '请输入预期用途';
                return null;
              },
            ),
            const SizedBox(height: 16),

            // 预算金额
            _buildSectionTitle('预算金额（元）'),
            const SizedBox(height: 8),
            TextFormField(
              controller: _budgetController,
              decoration: const InputDecoration(
                hintText: '请输入您的预算金额',
                border: OutlineInputBorder(),
                prefixText: '¥ ',
              ),
              keyboardType: TextInputType.number,
            ),
            const SizedBox(height: 16),

            // 留言
            _buildSectionTitle('留言'),
            const SizedBox(height: 8),
            TextFormField(
              controller: _messageController,
              decoration: const InputDecoration(
                hintText: '向作者说明您的合作意向...',
                border: OutlineInputBorder(),
              ),
              maxLines: 4,
            ),
            const SizedBox(height: 24),

            // 提交按钮
            SizedBox(
              width: double.infinity,
              height: 48,
              child: ElevatedButton(
                onPressed: _submitting ? null : _submitInquiry,
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.primary,
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
                child: _submitting
                    ? const SizedBox(
                        width: 24,
                        height: 24,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          valueColor: AlwaysStoppedAnimation<Color>(Colors.white),
                        ),
                      )
                    : const Text('提交询盘', style: TextStyle(fontSize: 16)),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildWorkInfoCard(BookItem? detail) {
    final tier = _selectedTier(detail);
    final priceText =
        tier != null && tier.price > 0 ? '¥${BookItem.formatYuan(tier.price)}' : null;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.divider),
      ),
      child: Row(
        children: [
          Container(
            width: 60,
            height: 80,
            decoration: BoxDecoration(
              color: AppColors.fill,
              borderRadius: BorderRadius.circular(8),
            ),
            child: const Icon(Icons.article, color: AppColors.text3, size: 32),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  detail?.title.isNotEmpty == true
                      ? detail!.title
                      : (widget.workTitle ?? '作品'),
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w500,
                  ),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 4),
                Text(
                  '作品ID: ${widget.workId}',
                  style: const TextStyle(
                    fontSize: 12,
                    color: AppColors.text3,
                  ),
                ),
              ],
            ),
          ),
          if (priceText != null) ...[
            const SizedBox(width: 10),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  priceText,
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                    color: AppColors.warning,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  tier?.licenseName ?? '',
                  style: const TextStyle(fontSize: 11, color: AppColors.text3),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  /// 作者配置的授权档位；详情未就绪或未配置时回退内置三档（无标价）。
  List<LicensePrice> _tiers(BookItem? detail) {
    final configured = detail?.effectiveLicensePrices ?? const <LicensePrice>[];
    if (configured.isNotEmpty) return configured;
    return const [
      LicensePrice(
          licenseKey: LicenseType.nonExclusive,
          licenseName: '非独家授权',
          price: 0,
          sort: 1),
      LicensePrice(
          licenseKey: LicenseType.exclusive,
          licenseName: '独家授权',
          price: 0,
          sort: 2),
      LicensePrice(
          licenseKey: LicenseType.adaptation,
          licenseName: '改编授权',
          price: 0,
          sort: 3),
    ];
  }

  /// 当前选中的档位：未选或所选已被作者删除时落到第一档。
  LicensePrice? _selectedTier(BookItem? detail) {
    final tiers = _tiers(detail);
    if (tiers.isEmpty) return null;
    for (final tier in tiers) {
      if (tier.licenseKey == _licenseType) return tier;
    }
    return tiers.first;
  }

  Widget _buildSectionTitle(String title) {
    return Text(
      title,
      style: const TextStyle(
        fontSize: 14,
        fontWeight: FontWeight.w500,
        color: AppColors.text1,
      ),
    );
  }

  /// 无版权提示：说明本次交易免选授权类型、免签合同，接受报价后直接付款。
  Widget _buildNoCopyrightNotice() {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.fill,
        borderRadius: BorderRadius.circular(8),
      ),
      child: const Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.info_outline, size: 16, color: AppColors.text3),
          SizedBox(width: 8),
          Expanded(
            child: Text(
              '该作品未完成版权登记发证，无需选择授权类型；'
              '双方达成报价后将跳过合同签署，直接进入付款流程。',
              style: TextStyle(fontSize: 12, color: AppColors.text3, height: 1.5),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLicenseTypeSelector(BookItem? detail) {
    final tiers = _tiers(detail);
    final selected = _selectedTier(detail);

    return Column(
      children: tiers.map((tier) {
        final priced = tier.price > 0;
        return RadioListTile<String>(
          title: Text(tier.licenseName),
          value: tier.licenseKey,
          groupValue: selected?.licenseKey,
          onChanged: (v) => setState(() => _licenseType = v),
          contentPadding: EdgeInsets.zero,
          activeColor: AppColors.primary,
          secondary: Text(
            priced ? '¥${BookItem.formatYuan(tier.price)}' : '议价',
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: priced ? AppColors.warning : AppColors.text3,
            ),
          ),
        );
      }).toList(),
    );
  }

  Future<void> _submitInquiry() async {
    if (!_formKey.currentState!.validate()) return;

    setState(() => _submitting = true);

    try {
      final copyrighted = ref
              .read(copyrightStatusProvider(widget.workId!))
              .valueOrNull ??
          true;
      // 预算转为分
      int? budgetFen;
      if (_budgetController.text.isNotEmpty) {
        final yuan = double.tryParse(_budgetController.text);
        if (yuan != null) {
          budgetFen = (yuan * 100).round();
        }
      }

      final inquiry = Inquiry(
        workId: widget.workId,
        // 无版权作品不提交授权类型（与后端归一口径一致）
        licenseType: copyrighted
            ? _selectedTier(ref.read(workDetailProvider(widget.workId!)).valueOrNull)?.licenseKey
            : null,
        intendedUse: _intendedUseController.text.trim(),
        budget: budgetFen,
        message: _messageController.text.trim().isEmpty ? null : _messageController.text.trim(),
      );

      await ref.read(tradeRepositoryProvider).createInquiry(inquiry);

      if (mounted) {
        _showSuccess(context, '询盘已提交');
        // 返回上一页并刷新
        context.pop(true);
      }
    } catch (e) {
      if (mounted) {
        _showError(context, '提交失败: $e');
      }
    } finally {
      if (mounted) {
        setState(() => _submitting = false);
      }
    }
  }
}
