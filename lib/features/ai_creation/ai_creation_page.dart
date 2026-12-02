import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/router/route_paths.dart';
import '../../core/theme/app_colors.dart';
import '../../shared/widgets/feature_grid.dart';
import '../welfare/data/welfare_providers.dart';

/// AI 创作中心（App 端 E 模块，原「我的剧本」入口）。
///
/// 布局：
///   顶部资产卡：积分（去次数化后不再展示 AI 机会）
///   功能宫格：AI 大纲 / AI 写作 / AI 润色 / AI 记录
/// 审核进度由「我的作品」页承载（组员已实现），此处不重复入口。
class AiCreationPage extends ConsumerWidget {
  const AiCreationPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        title: const Text('AI 创作'),
        backgroundColor: Colors.white,
        elevation: 0.5,
      ),
      body: ListView(
        padding: const EdgeInsets.all(12),
        children: [
          const _AssetCard(),
          const SizedBox(height: 12),
          FeatureGrid(
            items: [
              FeatureGridItem(
                icon: Icons.auto_stories,
                label: 'AI 剧本续写',
                onTap: () => context.push(RoutePath.aiOutline),
              ),
              FeatureGridItem(
                icon: Icons.movie_creation_outlined,
                label: 'AI 分镜',
                onTap: () => context.push(RoutePath.aiStoryboard),
              ),
              FeatureGridItem(
                icon: Icons.auto_fix_high,
                label: 'AI 润色',
                onTap: () => context.push(RoutePath.aiPolish),
              ),
              FeatureGridItem(
                icon: Icons.history,
                label: 'AI 记录',
                onTap: () => context.push(RoutePath.aiRecords),
              ),
            ],
          ),
          const SizedBox(height: 24),
        ],
      ),
    );
  }
}

/// 顶部资产卡：渐变底 + 积分。
class _AssetCard extends ConsumerWidget {
  const _AssetCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final asset = ref.watch(welfareAssetProvider);
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [AppColors.primary, AppColors.primaryDark],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(AppRadius.r),
      ),
      child: asset.when(
        loading: () => const Center(
          child: Padding(
            padding: EdgeInsets.all(16),
            child: CircularProgressIndicator(color: Colors.white),
          ),
        ),
        error: (_, __) => const Center(
          child: Padding(
            padding: EdgeInsets.all(16),
            child: Text('资产加载失败', style: TextStyle(color: Colors.white)),
          ),
        ),
        data: (value) => Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            _AssetItem(label: '积分', value: '${value.points.balance}'),
            const Spacer(),
            // 获取积分 → 福利中心（做任务/看广告赚积分）
            _AssetAction(
              label: '获取积分',
              filled: false,
              onTap: () => context.push(RoutePath.welfareCenter),
            ),
            const SizedBox(width: 8),
            // 充值 → 积分充值页
            _AssetAction(
              label: '充值',
              filled: true,
              onTap: () => context.push(RoutePath.welfareRecharge),
            ),
          ],
        ),
      ),
    );
  }
}

/// 资产卡上的操作按钮（获取积分 / 充值）。
class _AssetAction extends StatelessWidget {
  const _AssetAction({
    required this.label,
    required this.filled,
    required this.onTap,
  });

  final String label;
  final bool filled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: filled ? Colors.white : Colors.transparent,
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: filled ? Colors.white : Colors.white70,
              width: 1,
            ),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: filled ? AppColors.text1 : Colors.white,
            ),
          ),
        ),
      ),
    );
  }
}

class _AssetItem extends StatelessWidget {
  const _AssetItem({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(label,
            style: const TextStyle(color: Colors.white70, fontSize: 12)),
        const SizedBox(height: 4),
        Text(value,
            style: const TextStyle(
                color: Colors.white,
                fontSize: 22,
                fontWeight: FontWeight.bold)),
      ],
    );
  }
}
