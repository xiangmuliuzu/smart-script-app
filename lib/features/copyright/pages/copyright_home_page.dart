/// 版权管理主页（App 端）。
///
/// 从「我的」快捷入口进入，提供版权申请表单、申请列表、交割和证书管理入口。
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../core/router/route_paths.dart';
import '../../../core/theme/app_colors.dart';
import '../../../shared/widgets/feature_grid.dart';

/// 版权管理主页
class CopyrightHomePage extends ConsumerWidget {
  const CopyrightHomePage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('版权管理'),
        backgroundColor: Colors.white,
        foregroundColor: Colors.black,
        elevation: 0.5,
      ),
      body: Container(
        color: AppColors.pageBackground,
        child: ListView(
          padding: const EdgeInsets.all(12),
          children: [
            FeatureGrid(
              items: [
                FeatureGridItem(
                  icon: Icons.edit_document,
                  label: '版权申请',
                  onTap: () => context.push(RoutePath.copyrightForm),
                ),
                FeatureGridItem(
                  icon: Icons.assignment_outlined,
                  label: '申请列表',
                  onTap: () => context.push(RoutePath.copyrightApplicationList),
                ),
                FeatureGridItem(
                  icon: Icons.workspace_premium_outlined,
                  label: '版权证书',
                  onTap: () => context.push(RoutePath.copyrightCertificateList),
                ),
                FeatureGridItem(
                  icon: Icons.swap_horiz_outlined,
                  label: '版权交割',
                  onTap: () => context.push(RoutePath.copyrightDeliveryList),
                ),
              ],
            ),
            const SizedBox(height: 16),
            _buildInfoSection(),
          ],
        ),
      ),
    );
  }

  Widget _buildInfoSection() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.info_outline, size: 20, color: AppColors.primary),
              SizedBox(width: 8),
              Text(
                '版权保护说明',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  color: AppColors.text1,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          _buildInfoItem('1. 填写申请并支付登记费（费用交给版权中心，平台不另收费）'),
          _buildInfoItem('2. 支付成功后自动提交第三方版权中心审核'),
          _buildInfoItem('3. 审核通过后自动签发电子证书；驳回不退费，需重新缴费申请'),
          _buildInfoItem('4. 您可以在"版权证书"中查看和下载证书'),
        ],
      ),
    );
  }

  Widget _buildInfoItem(String text) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            '•  ',
            style: TextStyle(
              fontSize: 14,
              color: AppColors.text2,
            ),
          ),
          Expanded(
            child: Text(
              text,
              style: const TextStyle(
                fontSize: 14,
                color: AppColors.text2,
                height: 1.5,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
