import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'ai_skill_file_page.dart';
import 'data/ai_models.dart';
import 'data/ai_providers.dart';

/// 导演(skill) 内容查看/编辑入口：按目录树展示公司 skill 包内的文件。
///
/// 读取的是「当前登录用户视角」：本人改过的文件优先展示本人版本，
/// 顶部会提示是否已定制、公司原版是否更新过；点「还原」回到公司最新基线。
class AiSkillFilesPage extends ConsumerStatefulWidget {
  const AiSkillFilesPage({
    super.key,
    required this.skillId,
    this.skillName = '',
  });

  final int skillId;
  final String skillName;

  @override
  ConsumerState<AiSkillFilesPage> createState() => _AiSkillFilesPageState();
}

class _AiSkillFilesPageState extends ConsumerState<AiSkillFilesPage> {
  Future<AiSkillFiles>? _future;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  void _reload() {
    setState(() {
      _future = ref.read(aiRepositoryProvider).skillFiles(widget.skillId);
    });
  }

  Future<void> _revertAll(AiSkillFiles data) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('还原为公司原版？'),
        content: const Text(
          '会清空你对这个导演（skill）的全部修改，恢复成公司当前最新配置。\n'
          '公司原版本身不会被改动，其他用户的修改也不受影响。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('还原'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await ref.read(aiRepositoryProvider).revertSkill(widget.skillId);
      if (!mounted) return;
      _reload();
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('已还原为公司原版')));
    } catch (err) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('还原失败：$err')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(
          widget.skillName.isEmpty ? '导演内容' : widget.skillName,
          overflow: TextOverflow.ellipsis,
        ),
      ),
      body: FutureBuilder<AiSkillFiles>(
        future: _future,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            return _ErrorView(
              message: '${snapshot.error}',
              onRetry: _reload,
            );
          }
          final data = snapshot.data;
          if (data == null || data.files.isEmpty) {
            return const Center(child: Text('该导演暂无文件'));
          }
          return RefreshIndicator(
            onRefresh: () async => _reload(),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
              children: [
                if (data.baseChanged)
                  _Banner(
                    icon: Icons.sync_problem,
                    color: theme.colorScheme.tertiaryContainer,
                    textColor: theme.colorScheme.onTertiaryContainer,
                    text: '公司原版在你定制之后更新过，'
                        '你改过的文件仍按你的版本使用，可逐个还原以同步新原版。',
                  ),
                if (data.customized)
                  _Banner(
                    icon: Icons.edit_note,
                    color: theme.colorScheme.primaryContainer,
                    textColor: theme.colorScheme.onPrimaryContainer,
                    text: '已定制 ${data.customizedFiles} 个文件（仅对你的账号生效）。',
                    action: TextButton(
                      onPressed: () => _revertAll(data),
                      child: const Text('还原'),
                    ),
                  ),
                _buildTree(context, data.files),
                const SizedBox(height: 12),
                Text(
                  '修改只保存在你的账号下，导演（skill）原版不会被改动。',
                  style: theme.textTheme.bodySmall
                      ?.copyWith(color: theme.hintColor),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _buildTree(BuildContext context, List<AiSkillFileItem> files) {
    final root = <String, _TreeNode>{};
    for (final file in files) {
      final parts = file.path.split('/').where((p) => p.isNotEmpty).toList();
      if (parts.isEmpty) continue;
      var level = root;
      final buffer = <String>[];
      for (var i = 0; i < parts.length; i++) {
        final name = parts[i];
        buffer.add(name);
        final isLeaf = i == parts.length - 1;
        final node = level.putIfAbsent(
          name,
          () => _TreeNode(
            name: name,
            path: buffer.join('/'),
            isDir: !isLeaf,
          ),
        );
        if (isLeaf) {
          node.file = file;
        } else {
          level = node.children;
        }
      }
    }
    return _TreeLevel(
      nodes: root.values.toList()..sort(_compareNode),
      depth: 0,
      skillId: widget.skillId,
      onChanged: _reload,
    );
  }

  static int _compareNode(_TreeNode a, _TreeNode b) {
    if (a.isDir != b.isDir) return a.isDir ? -1 : 1;
    return a.name.toLowerCase().compareTo(b.name.toLowerCase());
  }
}

class _TreeNode {
  _TreeNode({
    required this.name,
    required this.path,
    required this.isDir,
  });

  final String name;
  final String path;
  final bool isDir;
  final Map<String, _TreeNode> children = <String, _TreeNode>{};
  AiSkillFileItem? file;
}

class _TreeLevel extends StatelessWidget {
  const _TreeLevel({
    required this.nodes,
    required this.depth,
    required this.skillId,
    required this.onChanged,
  });

  final List<_TreeNode> nodes;
  final int depth;
  final int skillId;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final node in nodes)
          if (node.isDir)
            _FolderTile(
              node: node,
              depth: depth,
              skillId: skillId,
              onChanged: onChanged,
            )
          else
            _FileTile(
              node: node,
              depth: depth,
              skillId: skillId,
              onChanged: onChanged,
            ),
      ],
    );
  }
}

class _FolderTile extends StatefulWidget {
  const _FolderTile({
    required this.node,
    required this.depth,
    required this.skillId,
    required this.onChanged,
  });

  final _TreeNode node;
  final int depth;
  final int skillId;
  final VoidCallback onChanged;

  @override
  State<_FolderTile> createState() => _FolderTileState();
}

class _FolderTileState extends State<_FolderTile> {
  late bool _expanded = widget.depth < 1;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final children = widget.node.children.values.toList()
      ..sort(_AiSkillFilesPageState._compareNode);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: () => setState(() => _expanded = !_expanded),
          child: Padding(
            padding: EdgeInsets.only(
              left: 4.0 + widget.depth * 18,
              top: 10,
              bottom: 10,
              right: 8,
            ),
            child: Row(
              children: [
                Icon(
                  _expanded ? Icons.folder_open : Icons.folder,
                  size: 20,
                  color: theme.colorScheme.primary,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    widget.node.name,
                    style: theme.textTheme.bodyMedium
                        ?.copyWith(fontWeight: FontWeight.w600),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                Text(
                  '${children.length} 项',
                  style: theme.textTheme.bodySmall
                      ?.copyWith(color: theme.hintColor),
                ),
                Icon(
                  _expanded ? Icons.expand_less : Icons.expand_more,
                  size: 20,
                  color: theme.hintColor,
                ),
              ],
            ),
          ),
        ),
        if (_expanded)
          _TreeLevel(
            nodes: children,
            depth: widget.depth + 1,
            skillId: widget.skillId,
            onChanged: widget.onChanged,
          ),
      ],
    );
  }
}

class _FileTile extends ConsumerWidget {
  const _FileTile({
    required this.node,
    required this.depth,
    required this.skillId,
    required this.onChanged,
  });

  final _TreeNode node;
  final int depth;
  final int skillId;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final file = node.file;
    final edited = file?.edited ?? false;
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: file == null
          ? null
          : () async {
              await Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => AiSkillFilePage(
                    skillId: skillId,
                    filePath: file.path,
                  ),
                ),
              );
              onChanged();
            },
      child: Padding(
        padding: EdgeInsets.only(
          left: 8.0 + depth * 18,
          top: 10,
          bottom: 10,
          right: 8,
        ),
        child: Row(
          children: [
            Icon(
              Icons.description_outlined,
              size: 20,
              color: edited ? theme.colorScheme.primary : theme.hintColor,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                node.name,
                style: theme.textTheme.bodyMedium,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (edited)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: theme.colorScheme.primaryContainer,
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Text(
                  '已改',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.onPrimaryContainer,
                  ),
                ),
              ),
            const SizedBox(width: 6),
            Icon(Icons.chevron_right, size: 18, color: theme.hintColor),
          ],
        ),
      ),
    );
  }


}

class _Banner extends StatelessWidget {
  const _Banner({
    required this.icon,
    required this.color,
    required this.textColor,
    required this.text,
    this.action,
  });

  final IconData icon;
  final Color color;
  final Color textColor;
  final String text;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: [
          Icon(icon, size: 18, color: textColor),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: Theme.of(context)
                  .textTheme
                  .bodySmall
                  ?.copyWith(color: textColor),
            ),
          ),
          if (action != null) action!,
        ],
      ),
    );
  }
}

class _ErrorView extends StatelessWidget {
  const _ErrorView({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(message, textAlign: TextAlign.center),
            const SizedBox(height: 12),
            OutlinedButton(onPressed: onRetry, child: const Text('重试')),
          ],
        ),
      ),
    );
  }
}