import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/config/app_config.dart';
import '../../core/router/route_paths.dart';
import '../../core/theme/app_colors.dart';
import '../../core/widgets/app_toast.dart';
import 'data/seal_models.dart';
import 'data/seal_providers.dart';
import 'material_preview_page.dart';

/// 印章详情页（查看印章详情、材料、审核状态）。
///
/// 功能：
/// 1. 查看印章图片、材料 URL
/// 2. 查看审核状态、驳回原因
/// 3. 重新提交（驳回后）
/// 4. 停用 / 启用印章（审核通过后由用户自行操作）
class SealDetailPage extends ConsumerWidget {
  const SealDetailPage({
    super.key,
    required this.sealId,
  });

  final int sealId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final detailAsync = ref.watch(sealDetailProvider(sealId));

    return Scaffold(
      backgroundColor: AppColors.pageBackground,
      appBar: AppBar(
        title: const Text('印章详情'),
        backgroundColor: Colors.white,
        elevation: 0.5,
      ),
      bottomNavigationBar: detailAsync.maybeWhen(
        data: (detail) => detail == null ? null : _ManagementBar(detail: detail),
        orElse: () => null,
      ),
      body: RefreshIndicator(
        onRefresh: () async {
          ref.invalidate(sealDetailProvider(sealId));
          await ref.read(sealDetailProvider(sealId).future);
        },
        child: detailAsync.when(
          data: (detail) {
            if (detail == null) {
              return Center(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const Text(
                      '印章不存在或无权限访问',
                      style: TextStyle(color: AppColors.text2),
                    ),
                    const SizedBox(height: 16),
                    TextButton(
                      onPressed: () =>
                          ref.invalidate(sealDetailProvider(sealId)),
                      child: const Text('重试'),
                    ),
                  ],
                ),
              );
            }
            return _DetailContent(detail: detail);
          },
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (error, stack) => Center(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text('加载失败: $error', style: const TextStyle(color: AppColors.text3)),
                const SizedBox(height: 16),
                TextButton(
                  onPressed: () => ref.invalidate(sealDetailProvider(sealId)),
                  child: const Text('重试'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 详情内容。
class _DetailContent extends StatelessWidget {
  const _DetailContent({required this.detail});

  final SealDetail detail;

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        _SealInfoCard(detail: detail),
        const SizedBox(height: 12),
        _MaterialsCard(detail: detail),
        const SizedBox(height: 12),
        _StatusCard(detail: detail),
      ],
    );
  }
}

/// 印章信息卡片。
class _SealInfoCard extends StatelessWidget {
  const _SealInfoCard({required this.detail});

  final SealDetail detail;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('印章信息', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w500, color: AppColors.text1)),
            const SizedBox(height: 12),
            Center(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(AppRadius.rSmall),
                child: Image.network(
                  AppConfig.resolveAssetUrl(detail.sealImageUrl),
                  width: 200,
                  height: 200,
                  fit: BoxFit.cover,
                  errorBuilder: (context, error, stack) => Container(
                    width: 200,
                    height: 200,
                    color: AppColors.fill,
                    child: const Icon(Icons.image_not_supported, size: 48, color: AppColors.text3),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 12),
            _InfoRow(label: '印章名称', value: detail.sealName),
            if (detail.createTime != null) _InfoRow(label: '提交时间', value: detail.createTime!),
            if (detail.reviewTime != null) _InfoRow(label: '审核时间', value: detail.reviewTime!),
          ],
        ),
      ),
    );
  }
}

/// 审核材料卡片。
class _MaterialsCard extends StatelessWidget {
  const _MaterialsCard({required this.detail});

  final SealDetail detail;

  @override
  Widget build(BuildContext context) {
    final materials = detail.materialUrlList;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('审核材料', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w500, color: AppColors.text1)),
            const SizedBox(height: 12),
            if (materials.isEmpty)
              const Text('暂无审核材料', style: TextStyle(fontSize: 14, color: AppColors.text3))
            else
              ...materials.asMap().entries.map((entry) {
                final index = entry.key;
                final url = entry.value;
                final fullUrl = AppConfig.resolveAssetUrl(url);
                return Padding(
                  padding: EdgeInsets.only(bottom: index < materials.length - 1 ? 8 : 0),
                  child: Row(
                    children: [
                      const Icon(Icons.attachment, size: 16, color: AppColors.text3),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          '材料 ${index + 1}',
                          style: const TextStyle(fontSize: 14, color: AppColors.text2),
                        ),
                      ),
                      TextButton(
                        onPressed: () {
                          Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (context) => MaterialPreviewPage(
                                materialUrl: fullUrl,
                                materialName: '材料 ${index + 1}',
                              ),
                            ),
                          );
                        },
                        child: const Text('查看'),
                      ),
                    ],
                  ),
                );
              }),
          ],
        ),
      ),
    );
  }
}

/// 审核状态卡片。
class _StatusCard extends StatelessWidget {
  const _StatusCard({required this.detail});

  final SealDetail detail;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('审核状态', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w500, color: AppColors.text1)),
            const SizedBox(height: 12),
            _InfoRow(label: '审核状态', value: detail.reviewStatusLabel),
            _InfoRow(label: '印章状态', value: detail.sealStatusLabel),
            if (detail.rejectReason != null && detail.rejectReason!.isNotEmpty) ...[
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppColors.danger.withOpacity(0.1),
                  borderRadius: BorderRadius.circular(AppRadius.rSmall),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Row(
                      children: [
                        Icon(Icons.error_outline, color: AppColors.danger, size: 18),
                        SizedBox(width: 8),
                        Text('驳回原因', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w500, color: AppColors.danger)),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(detail.rejectReason!, style: const TextStyle(fontSize: 13, color: AppColors.text2)),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// 印章详情页的固定底部操作栏。
class _ManagementBar extends ConsumerWidget {
  const _ManagementBar({required this.detail});

  final SealDetail detail;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    const shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.all(Radius.circular(AppRadius.rSmall)),
    );
    final iconStyle = IconButton.styleFrom(
      fixedSize: const Size.square(52),
      backgroundColor: AppColors.primaryTint,
      side: const BorderSide(color: AppColors.divider),
      shape: shape,
    );
    final canDisable = detail.canDisable;

    return DecoratedBox(
      decoration: const BoxDecoration(
        color: AppColors.card,
        border: Border(top: BorderSide(color: AppColors.divider)),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          child: Row(
            children: [
              IconButton.outlined(
                onPressed: () => _onEditPressed(context, ref),
                tooltip: '编辑印章',
                icon: const Icon(
                  Icons.edit_outlined,
                  semanticLabel: '编辑印章',
                ),
                style: iconStyle,
              ),
              const SizedBox(width: 8),
              IconButton.outlined(
                onPressed: () => _confirmDelete(context, ref),
                tooltip: '删除印章',
                icon: const Icon(
                  Icons.delete_outline,
                  color: AppColors.danger,
                  semanticLabel: '删除印章',
                ),
                style: iconStyle,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: FilledButton.icon(
                  onPressed: canDisable
                      ? () => _confirmDisable(context, ref)
                      : detail.canEnable
                          ? () => _confirmEnable(context, ref)
                          : null,
                  icon: Icon(
                    canDisable ? Icons.block : Icons.check_circle_outline,
                  ),
                  label: Text(canDisable ? '停用印章' : '启用印章'),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(0, 52),
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    backgroundColor:
                        canDisable ? AppColors.warning : AppColors.success,
                    foregroundColor: canDisable ? AppColors.text1 : Colors.white,
                    shape: shape,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _onEditPressed(BuildContext context, WidgetRef ref) async {
    if (detail.needsDisableBeforeEdit) {
      final action = await showDialog<String>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('请先停用印章'),
          content: const Text(
            '该印章当前为启用状态。请先停用后再编辑修改；'
            '停用后编辑需重新审核，审核通过后可自行启用。',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, 'cancel'),
              child: const Text('取消'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, 'disable'),
              style: TextButton.styleFrom(foregroundColor: AppColors.warning),
              child: const Text('去停用'),
            ),
          ],
        ),
      );
      if (!context.mounted) return;
      if (action == 'disable') {
        await _confirmDisable(context, ref);
      }
      return;
    }

    if (!context.mounted) return;
    context.pushNamed(
      RouteName.sealEdit,
      pathParameters: {'sealId': '${detail.sealId}'},
    );
  }

  Future<void> _confirmDelete(BuildContext context, WidgetRef ref) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('确认删除'),
        content: const Text('删除后印章将无法恢复，是否确认删除？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            style: TextButton.styleFrom(foregroundColor: AppColors.danger),
            child: const Text('确认删除'),
          ),
        ],
      ),
    );

    if (confirm != true || !context.mounted) return;

    try {
      final repo = ref.read(sealRepositoryProvider);
      await repo.deleteSeal(detail.sealId);
      
      if (context.mounted) {
        showAppToast(context, '印章已删除');
        context.pop(); // 返回列表页
        ref.invalidate(mySealsProvider);
      }
    } catch (e) {
      if (context.mounted) {
        showAppToast(context, '删除失败: $e');
      }
    }
  }

  Future<void> _confirmDisable(BuildContext context, WidgetRef ref) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('确认停用'),
        content: const Text('停用后印章将无法用于签署，是否确认停用？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            style: TextButton.styleFrom(foregroundColor: AppColors.warning),
            child: const Text('确认停用'),
          ),
        ],
      ),
    );

    if (confirm != true || !context.mounted) return;

    try {
      final repo = ref.read(sealRepositoryProvider);
      await repo.disableSeal(detail.sealId);
      
      if (context.mounted) {
        showAppToast(context, '印章已停用');
        ref.invalidate(sealDetailProvider(detail.sealId));
        ref.invalidate(mySealsProvider);
      }
    } catch (e) {
      if (context.mounted) {
        showAppToast(context, '停用失败: $e');
      }
    }
  }

  Future<void> _confirmEnable(BuildContext context, WidgetRef ref) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('确认启用'),
        content: const Text('启用后该印章可用于签署合同，是否确认启用？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            style: TextButton.styleFrom(foregroundColor: AppColors.success),
            child: const Text('确认启用'),
          ),
        ],
      ),
    );

    if (confirm != true || !context.mounted) return;

    try {
      final repo = ref.read(sealRepositoryProvider);
      await repo.enableSeal(detail.sealId);

      if (context.mounted) {
        showAppToast(context, '印章已启用');
        ref.invalidate(sealDetailProvider(detail.sealId));
        ref.invalidate(mySealsProvider);
      }
    } catch (e) {
      if (context.mounted) {
        showAppToast(context, '启用失败: $e');
      }
    }
  }
}

/// 信息行。
class _InfoRow extends StatelessWidget {
  const _InfoRow({
    required this.label,
    required this.value,
  });

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 80,
            child: Text(
              label,
              style: const TextStyle(fontSize: 14, color: AppColors.text3),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: const TextStyle(fontSize: 14, color: AppColors.text2),
            ),
          ),
        ],
      ),
    );
  }
}
