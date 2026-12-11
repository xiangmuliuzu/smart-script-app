import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/router/auth_guard.dart';
import '../../core/router/route_paths.dart';
import '../../core/providers/auth_providers.dart';
import '../create/widgets/create_start_sheet.dart';
import '../../core/theme/app_colors.dart';

/// 主框架的底部导航容器（对应 UI 原型 `.tabbar` 五格平铺 + 中间圆形凸起）。
///
/// 四个 tab 分支（书城 / 任务广场 / 分类 / 我的）由 [StatefulNavigationShell] 管理，
/// 切 tab 会保留各自导航栈；中间「创作」是新建作品入口，先选 AI 创作或自己编辑，不占用分支。
class HomeShell extends ConsumerWidget {
  const HomeShell({super.key, required this.shell});

  final StatefulNavigationShell shell;

  static const _tabs = <_TabItem>[
    _TabItem('首页', Icons.menu_book_outlined, Icons.menu_book),
    _TabItem('任务', Icons.workspace_premium_outlined, Icons.workspace_premium),
    _TabItem('创作', Icons.library_books_outlined, Icons.library_books),
    _TabItem('分类', Icons.grid_view_outlined, Icons.grid_view),
    _TabItem('我的', Icons.person_outline, Icons.person),
  ];

  /// 从底部导航进入创作工具：与「我的作品」右上角「新建」共用入口面板与后续流程。
  ///
  /// 「创作分镜」是基于已有作品的 AI 工具：与「我的作品」一致，先选一部作品再进入分镜页。
  ///
  /// 先弹选择面板、按所选入口确定回跳目标再走登录守卫：游客选「AI 创作」时意图
  /// 指向 AI 起稿页，登录成功回跳 AI 创作；此前守卫先行并写死自主创作表单
  /// （workUpload），游客选什么都落到自己编辑页。
  Future<void> _startCreate(BuildContext context, WidgetRef ref) async {
    final choice = await showCreateChoice(context);
    if (choice == null || !context.mounted) return;
    final target = switch (choice) {
      'ai' => RoutePath.aiCreate,
      // 分镜要先选作品，无直达页：回跳「我的作品」让用户续选。
      'storyboard' => RoutePath.create,
      _ => RoutePath.workUpload,
    };
    if (!AuthGuard.requireLogin(context, ref, target: target)) {
      return;
    }
    switch (choice) {
      case 'ai':
        context.push(RoutePath.aiCreate);
      case 'storyboard':
        await pickWorkForStoryboard(context);
      default:
        context.push(RoutePath.workUpload);
    }
  }

  void _onTap(BuildContext context, WidgetRef ref, int index) {
    // 中间「创作」是新建作品入口：先选 AI 创作或自己编辑，不占用/切换 tab 分支。
    if (index == 2) {
      _startCreate(context, ref);
      return;
    }
    if (index == 4 && !AuthGuard.isLoggedIn(ref)) {
      if (ref.read(authControllerProvider).status ==
          AuthStatus.unauthenticated) {
        context.go(AuthGuard.loginLocation(ref, RoutePath.profile));
      }
      return;
    }
    // 去掉创作分支后，其余四个 tab 映射到 0-3 四个分支（视觉 index>2 时减 1）。
    final branchIndex = index > 2 ? index - 1 : index;
    shell.goBranch(
      branchIndex,
      // 点击当前 tab 时回到该分支首页
      initialLocation: branchIndex == shell.currentIndex,
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Scaffold(
      body: shell,
      bottomNavigationBar: Container(
        decoration: const BoxDecoration(
          color: AppColors.card,
          border: Border(top: BorderSide(color: AppColors.divider)),
        ),
        child: SafeArea(
          top: false,
          child: SizedBox(
            height: 56,
            child: Row(
              children: [
                for (var i = 0; i < _tabs.length; i++)
                  Expanded(
                    child: i == 2
                        ? _CenterTab(
                            tab: _tabs[i],
                            // 创作是快捷动作，不存在常驻选中态。
                            active: false,
                            onTap: () => _onTap(context, ref, i),
                          )
                        : _TabButton(
                            tab: _tabs[i],
                            active: shell.currentIndex == (i > 2 ? i - 1 : i),
                            onTap: () => _onTap(context, ref, i),
                          ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _TabItem {
  const _TabItem(this.label, this.icon, this.iconActive);
  final String label;
  final IconData icon;
  final IconData iconActive;
}

class _TabButton extends StatelessWidget {
  const _TabButton(
      {required this.tab, required this.active, required this.onTap});

  final _TabItem tab;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final iconColor = active ? AppColors.primary : AppColors.text3;
    final labelColor = active ? AppColors.text1 : AppColors.text3;
    return InkWell(
      onTap: onTap,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(active ? tab.iconActive : tab.icon, color: iconColor, size: 22),
          const SizedBox(height: 3),
          Text(
            tab.label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: active ? FontWeight.w600 : FontWeight.w400,
              color: labelColor,
            ),
          ),
        ],
      ),
    );
  }
}

/// 中间「创作」按钮：立体渐变圆形凸起样式，作为创作工具的快捷入口。
/// 点击后可选择 AI 创作、创作分镜或自己编辑；创作分镜进入已有作品的 AI 分镜页，
/// 不创建新作品。不占用底部 tab 分支，故无常驻选中态。
///
/// 造型：44×44 圆形（内含 2.5px 纯白护圈与深湖蓝立体渐变），用 [Stack] + [Positioned]
/// 让其顶部高出底栏上沿 10px（`top: -10`），配柔和弥散投影；label 贴底对齐，
/// 与其余四个 tab 的文字基线保持一致。Stack 设 `Clip.none`，允许圆形溢出到 body 区。
class _CenterTab extends StatelessWidget {
  const _CenterTab(
      {required this.tab, required this.active, required this.onTap});

  final _TabItem tab;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final labelColor = active ? AppColors.text1 : AppColors.text3;
    return InkWell(
      onTap: onTap,
      child: Stack(
        clipBehavior: Clip.none,
        alignment: Alignment.center,
        children: [
          // label：位于圆形正下方、水平居中
          Positioned(
            bottom: 6,
            left: 0,
            right: 0,
            child: Center(
              child: Text(
                tab.label,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: active ? FontWeight.w600 : FontWeight.w400,
                  color: labelColor,
                ),
                textAlign: TextAlign.center,
              ),
            ),
          ),
          // 圆形凸起：top=-10 使其高出 56px 栏顶 10px，外包纯白护圈与弥散蓝影
          Positioned(
            top: -10,
            left: 0,
            right: 0,
            child: Center(
              child: Container(
                width: 44,
                height: 44,
                padding: const EdgeInsets.all(2.5),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: AppColors.card,
                  boxShadow: [
                    BoxShadow(
                      color:
                          AppColors.primary.withOpacity(active ? 0.32 : 0.20),
                      blurRadius: 12,
                      offset: const Offset(0, 4),
                    ),
                  ],
                ),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: active
                          ? const [Color(0xFF4A4A4A), Color(0xFF111111)]
                          : const [Color(0xFF6B6B6B), Color(0xFF2A2A2A)],
                    ),
                  ),
                  child: Icon(
                    active ? tab.iconActive : tab.icon,
                    color: Colors.white,
                    size: 21,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
