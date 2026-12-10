import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/app_toast.dart';
import '../../../shared/widgets/common_views.dart';
import '../../bookstore/widgets/bookstore_widgets.dart';
import '../data/promotion_models.dart';
import '../data/promotion_providers.dart';
import '../widgets/promotion_widgets.dart';

/// 推广支付：展示支付宝沙箱收款二维码，轮询确认支付结果。
class PromotionPayPage extends ConsumerStatefulWidget {
  const PromotionPayPage({super.key, required this.applyId});

  final int applyId;

  @override
  ConsumerState<PromotionPayPage> createState() => _PromotionPayPageState();
}

class _PromotionPayPageState extends ConsumerState<PromotionPayPage> {
  Timer? _timer;
  PromotionPaymentOrder? _order;
  String? _error;
  bool _loading = true;
  bool _confirming = false;
  bool _paying = false;
  String? _directPayError;
  String _paidTitle = '支付成功';
  bool _paid = false;
  bool _closed = false;

  /// 沙箱未配置/不可用时不再报错，改为直接给出「跳过支付」入口。
  bool _sandboxUnavailable = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
      _sandboxUnavailable = false;
      _directPayError = null;
    });
    try {
      final order = await ref
          .read(promotionRepositoryProvider)
          .createPayment(widget.applyId);
      if (!mounted) return;
      setState(() {
        _order = order;
        _loading = false;
      });
      _startPolling();
    } catch (error) {
      if (!mounted) return;
      final message = error is ApiException ? error.message : '创建支付失败，请稍后重试';
      final sandboxDown = error is ApiException && message.contains('支付宝沙箱');
      setState(() {
        _loading = false;
        _sandboxUnavailable = sandboxDown;
        _error = sandboxDown ? null : message;
      });
    }
  }

  /// 测试直付：跳过支付宝沙箱，推广单直接按已付款生效。
  Future<void> _directPay() async {
    if (_paying || _paid) return;
    setState(() {
      _paying = true;
      _directPayError = null;
    });
    try {
      await ref.read(promotionRepositoryProvider).directPay(widget.applyId);
      if (!mounted) return;
      _onPaid(skipped: true);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _paying = false;
        _directPayError = error is ApiException ? error.message : '跳过支付失败，请稍后重试';
      });
    }
  }

  void _startPolling() {
    _timer?.cancel();
    _timer = Timer.periodic(
      const Duration(seconds: 3),
      (_) => _checkPayment(silent: true),
    );
  }

  Future<void> _checkPayment({required bool silent}) async {
    if (_paid || _closed || _confirming) return;

    _confirming = true;
    if (!silent) setState(() {});

    try {
      final result = await ref
          .read(promotionRepositoryProvider)
          .confirmPayment(widget.applyId);
      if (!mounted) return;
      if (result.paid) {
        _onPaid();
        return;
      }
      if (result.closed) {
        _timer?.cancel();
        setState(() => _closed = true);
        return;
      }
      if (!silent) {
        showAppToast(context, '尚未查询到支付结果，请完成扫码后再试');
      }
    } catch (error) {
      final message = error is ApiException ? error.message : '查询支付结果失败，请稍后重试';
      // 沙箱中途不可用：不弹提示，切到「跳过支付」入口。
      if (error is ApiException && message.contains('支付宝沙箱')) {
        _timer?.cancel();
        if (mounted) setState(() => _sandboxUnavailable = true);
        return;
      }
      // 业务拒绝（如锁坑失效 / 状态不可付款）重试无意义，停止轮询并提示。
      final fatal =
          error is ApiException && (error.code == 400 || error.code == 404);
      if (fatal) {
        _timer?.cancel();
        if (mounted) showAppToast(context, message);
      } else if (!silent && mounted) {
        showAppToast(context, message);
      }
    } finally {
      _confirming = false;
      if (mounted && !silent) setState(() {});
    }
  }

  void _onPaid({bool skipped = false}) {
    if (_paid) return;
    _timer?.cancel();
    setState(() {
      _paid = true;
      _paidTitle = skipped ? '已跳过支付' : '支付成功';
    });
    ref.invalidate(myPromotionsProvider);
    ref.invalidate(promotionDetailProvider(widget.applyId));
    showAppToast(context, skipped ? '已跳过支付，推广已生效' : '支付成功，推广已生效');
    Future<void>.delayed(const Duration(milliseconds: 900), () {
      if (mounted) context.pop(true);
    });
  }

  @override
  Widget build(BuildContext context) {
    final detail =
        ref.watch(promotionDetailProvider(widget.applyId)).valueOrNull;

    return Scaffold(
      appBar: AppBar(title: const Text('推广支付')),
      body: _buildBody(detail),
    );
  }

  Widget _buildBody(PromotionApplication? detail) {
    if (_paid) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.check_circle_rounded,
                size: 64, color: AppColors.success),
            const SizedBox(height: 14),
            Text(
              _paidTitle,
              style: const TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w700,
                color: AppColors.text1,
              ),
            ),
            const SizedBox(height: 6),
            const Text(
              '推广将按投放时段自动生效',
              style: TextStyle(fontSize: 12, color: AppColors.text3),
            ),
          ],
        ),
      );
    }
    if (_loading) {
      return const LoadingView(message: '正在创建支付…');
    }
    if (_sandboxUnavailable) {
      return _buildOfflineBody(detail);
    }
    if (_error != null) {
      return ErrorView(message: _error!, onRetry: _load);
    }

    final order = _order;
    if (order == null) {
      return ErrorView(message: '支付信息缺失，请返回重试', onRetry: _load);
    }

    return ListView(
      padding: const EdgeInsets.only(bottom: 24),
      children: [
        AppCard(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(18, 20, 18, 20),
            child: Column(
              children: [
                _buildAmountBlock(detail),
                const SizedBox(height: 18),
                if (_closed) ...[
                  const Icon(
                    Icons.cancel_outlined,
                    size: 64,
                    color: AppColors.text3,
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    '支付单已关闭',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                      color: AppColors.text1,
                    ),
                  ),
                  const SizedBox(height: 6),
                  const Text(
                    '请返回推广详情后重新发起支付',
                    style: TextStyle(fontSize: 12, color: AppColors.text3),
                  ),
                  const SizedBox(height: 18),
                  OutlinedButton(
                    onPressed: () => context.pop(false),
                    child: const Text('返回详情'),
                  ),
                ] else ...[
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: AppColors.fill,
                      borderRadius: BorderRadius.circular(AppRadius.rSmall),
                    ),
                    child: QrImageView(
                      data: order.qrCode,
                      version: QrVersions.auto,
                      size: 210,
                      backgroundColor: Colors.white,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    order.sandbox ? '支付宝沙箱环境，请使用沙箱钱包扫码支付' : '请使用支付宝扫码支付',
                    style:
                        const TextStyle(fontSize: 11.5, color: AppColors.text3),
                  ),
                  const SizedBox(height: 16),
                  const Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: AppColors.primary,
                        ),
                      ),
                      SizedBox(width: 8),
                      Text(
                        '等待支付结果…',
                        style: TextStyle(fontSize: 12, color: AppColors.text2),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton(
                      onPressed: _confirming
                          ? null
                          : () => _checkPayment(silent: false),
                      child: const Text('我已完成支付，刷新状态'),
                    ),
                  ),
                  const SizedBox(height: 10),
                  const Text(
                    '支付完成后本页会自动刷新；未完成支付前请勿关闭页面。',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 10.5,
                      color: AppColors.text3,
                      height: 1.4,
                    ),
                  ),
                  const SizedBox(height: 14),
                  _buildSkipBlock(),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildAmountBlock(PromotionApplication? detail) {
    final amount = detail?.amount;
    return Column(
      children: [
        const Text(
          '支付金额',
          style: TextStyle(fontSize: 11.5, color: AppColors.text3),
        ),
        const SizedBox(height: 4),
        Text(
          amount == null ? '—' : '¥${formatPromotionMoney(amount)}',
          style: const TextStyle(
            fontSize: 26,
            fontWeight: FontWeight.w700,
            color: AppColors.accent,
          ),
        ),
      ],
    );
  }

  Widget _buildSkipBlock() {
    return Column(
      children: [
        SizedBox(
          width: double.infinity,
          child: OutlinedButton(
            onPressed: _paying ? null : _directPay,
            child: Text(_paying ? '处理中…' : '跳过支付（测试直付）'),
          ),
        ),
        if (_directPayError != null) ...[
          const SizedBox(height: 8),
          Text(
            _directPayError!,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 11.5, color: AppColors.danger),
          ),
        ],
      ],
    );
  }

  /// 沙箱不可用：不报错，直接给出跳过支付继续推广流程的入口。
  Widget _buildOfflineBody(PromotionApplication? detail) {
    return ListView(
      padding: const EdgeInsets.only(bottom: 24),
      children: [
        AppCard(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(18, 20, 18, 20),
            child: Column(
              children: [
                _buildAmountBlock(detail),
                const SizedBox(height: 18),
                const Icon(
                  Icons.qr_code_2,
                  size: 52,
                  color: AppColors.text3,
                ),
                const SizedBox(height: 12),
                const Text(
                  '扫码支付暂不可用',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                    color: AppColors.text1,
                  ),
                ),
                const SizedBox(height: 6),
                const Text(
                  '可点击下方「跳过支付」按已付款生效推广，不影响投放时段。',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 12,
                    color: AppColors.text3,
                    height: 1.4,
                  ),
                ),
                const SizedBox(height: 18),
                _buildSkipBlock(),
                const SizedBox(height: 10),
                SizedBox(
                  width: double.infinity,
                  child: TextButton(
                    onPressed: _paying ? null : _load,
                    child: const Text('重新发起扫码支付'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
