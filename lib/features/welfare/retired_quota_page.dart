import 'package:flutter/material.dart';

import '../../core/theme/app_colors.dart';

/// 旧版 AI 次数和积分兑换深链共用的下线提示。
class RetiredQuotaPage extends StatelessWidget {
  const RetiredQuotaPage.chance({super.key})
      : title = 'AI 机会',
        message = 'AI 创作已改为按实际消耗的 token 直接从积分中扣减，不再有「AI 次数」。'
            '查看积分请前往「福利中心」，查看 AI 消耗请前往「AI 记录」。';

  const RetiredQuotaPage.exchange({super.key})
      : title = '积分兑换',
        message = 'AI 创作已改为按实际消耗的 token 直接从积分中扣减，不再需要「积分兑换次数」。'
            '获取积分请前往福利中心完成任务或观看广告。';

  const RetiredQuotaPage.records({super.key})
      : title = '兑换记录',
        message = '「积分兑换 AI 次数」已下线，AI 创作直接按实际消耗的 token 扣减积分。'
            '积分获取与消耗请查看「积分明细」。';

  final String title;
  final String message;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.white,
      appBar: AppBar(
        title: Text(title),
        backgroundColor: Colors.white,
        elevation: 0.5,
      ),
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(Icons.inbox_outlined,
                  size: 56, color: AppColors.text3.withOpacity(0.5)),
              const SizedBox(height: 16),
              const Text('该功能已下线',
                  style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                      color: AppColors.text1)),
              const SizedBox(height: 8),
              Text(
                message,
                textAlign: TextAlign.center,
                style: const TextStyle(
                    fontSize: 14, height: 1.6, color: AppColors.text3),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
