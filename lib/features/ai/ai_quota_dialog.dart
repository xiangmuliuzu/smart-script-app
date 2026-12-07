import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/router/route_paths.dart';

/// 生成一集的平均积分消耗（P06 实测 45.7 分/集，取整 46），低于此余额不发起 AI 生成。
const int kMinPointsPerEpisode = 46;

/// AI 积分不足引导（E 模块，去次数化后）。
///
/// 后端 AI 创作接口（写作/润色/大纲/分镜）在余额低于「生成一集所需积分」时
/// 返回 code=400 + msg 含「积分不足」，页面捕获后调用
/// [showAiQuotaInsufficientDialog] 弹出引导：去充值，或去福利中心做任务领积分。
bool isQuotaInsufficientError(ApiException e) =>
    e.code == 400 && e.message.contains('积分不足');

/// 弹出「积分不足」引导弹窗（默认引导去充值）。
Future<void> showAiQuotaInsufficientDialog(
  BuildContext context, {
  String? message,
}) {
  return showDialog<void>(
    context: context,
    barrierDismissible: true,
    builder: (dialogContext) => AlertDialog(
      title: const Row(
        children: [
          Icon(Icons.account_balance_wallet_outlined,
              color: Colors.deepOrange, size: 28),
          SizedBox(width: 8),
          Text('积分不足'),
        ],
      ),
      content: Text(
        message ?? '当前积分不足以发起这次生成，请先充值积分后再继续创作。',
        style: const TextStyle(fontSize: 14, height: 1.5),
      ),
      actionsAlignment: MainAxisAlignment.end,
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(),
          child: const Text('稍后再说'),
        ),
        TextButton(
          onPressed: () {
            Navigator.of(dialogContext).pop();
            context.push(RoutePath.welfareCenter);
          },
          child: const Text('去领积分'),
        ),
        FilledButton(
          onPressed: () {
            Navigator.of(dialogContext).pop();
            context.push(RoutePath.welfareRecharge);
          },
          child: const Text('去充值'),
        ),
      ],
    ),
  );
}