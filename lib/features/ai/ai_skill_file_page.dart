import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'data/ai_models.dart';
import 'data/ai_providers.dart';

/// 导演(skill) 单个文件查看/编辑页。
///
/// 保存后写入当前用户的覆盖表，只对自己的账号生效；
/// 「还原此文件」清掉本人覆盖，回到公司最新原版内容。
class AiSkillFilePage extends ConsumerStatefulWidget {
  const AiSkillFilePage({
    super.key,
    required this.skillId,
    required this.filePath,
  });

  final int skillId;
  final String filePath;

  @override
  ConsumerState<AiSkillFilePage> createState() => _AiSkillFilePageState();
}

class _AiSkillFilePageState extends ConsumerState<AiSkillFilePage> {
  final TextEditingController _controller = TextEditingController();
  AiSkillFileContent? _data;
  bool _loading = true;
  bool _saving = false;
  bool _dirty = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_onTextChanged);
    _load();
  }

  @override
  void dispose() {
    _controller.removeListener(_onTextChanged);
    _controller.dispose();
    super.dispose();
  }

  void _onTextChanged() {
    final changed = _controller.text != (_data?.content ?? '');
    if (changed != _dirty) setState(() => _dirty = changed);
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final data = await ref
          .read(aiRepositoryProvider)
          .skillFile(widget.skillId, widget.filePath);
      if (!mounted) return;
      setState(() {
        _data = data;
        _controller.text = data.content;
        _dirty = false;
        _loading = false;
      });
    } catch (err) {
      if (!mounted) return;
      setState(() {
        _error = '$err';
        _loading = false;
      });
    }
  }

  Future<bool> _save() async {
    if (_saving) return false;
    setState(() => _saving = true);
    try {
      await ref
          .read(aiRepositoryProvider)
          .saveSkillFile(widget.skillId, widget.filePath, _controller.text);
      if (!mounted) return false;
      setState(() {
        _data = AiSkillFileContent(
          path: widget.filePath,
          content: _controller.text,
          baseContent: _data?.baseContent ?? '',
          edited: true,
        );
        _dirty = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('已保存，仅对你的账号生效')),
      );
      return true;
    } catch (err) {
      if (!mounted) return false;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('保存失败：$err')));
      return false;
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _revertFile() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('还原此文件？'),
        content: const Text('会丢弃你对该文件的修改，恢复成公司最新原版内容。'),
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
      await ref
          .read(aiRepositoryProvider)
          .revertSkillFile(widget.skillId, widget.filePath);
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('已还原为公司原版')));
      await _load();
    } catch (err) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('还原失败：$err')));
    }
  }

  void _showBase() {
    final base = _data?.baseContent ?? '';
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.8,
        maxChildSize: 0.95,
        builder: (ctx, scroll) => Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
              child: Row(
                children: [
                  const Expanded(
                    child: Text('公司原版内容（只读）',
                        style: TextStyle(fontWeight: FontWeight.w600)),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(ctx).pop(),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: SingleChildScrollView(
                controller: scroll,
                padding: const EdgeInsets.all(16),
                child: SelectableText(
                  base.isEmpty ? '（空文件）' : base,
                  style: const TextStyle(
                      fontFamily: 'monospace', fontSize: 12, height: 1.5),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<bool> _confirmLeave() async {
    if (!_dirty) return true;
    final leave = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('放弃未保存的修改？'),
        content: const Text('当前修改尚未保存，离开后不会保留。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('继续编辑'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('放弃'),
          ),
        ],
      ),
    );
    return leave == true;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final data = _data;
    return PopScope(
      canPop: !_dirty,
      onPopInvoked: (didPop) async {
        if (didPop) return;
        final navigator = Navigator.of(context);
        if (await _confirmLeave() && mounted) {
          navigator.pop();
        }
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(
            widget.filePath.split('/').last,
            overflow: TextOverflow.ellipsis,
          ),
          actions: [
            if (data != null)
              PopupMenuButton<String>(
                onSelected: (value) {
                  if (value == 'base') _showBase();
                  if (value == 'revert') _revertFile();
                },
                itemBuilder: (_) => [
                  const PopupMenuItem(
                    value: 'base',
                    child: Text('查看公司原版'),
                  ),
                  if (data.edited)
                    const PopupMenuItem(
                      value: 'revert',
                      child: Text('还原此文件'),
                    ),
                ],
              ),
            TextButton(
              onPressed: _dirty && !_saving ? _save : null,
              child: _saving
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Text('保存'),
            ),
            const SizedBox(width: 4),
          ],
        ),
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : _error != null
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(_error!, textAlign: TextAlign.center),
                          const SizedBox(height: 12),
                          OutlinedButton(
                            onPressed: _load,
                            child: const Text('重试'),
                          ),
                        ],
                      ),
                    ),
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 16, vertical: 8),
                        color: theme.colorScheme.surfaceVariant,
                        child: Row(
                          children: [
                            Icon(
                              data?.edited == true
                                  ? Icons.edit_note
                                  : Icons.lock_outline,
                              size: 16,
                              color: theme.hintColor,
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                data?.edited == true
                                    ? '当前显示你的修改版本'
                                    : '当前显示公司原版',
                                style: theme.textTheme.bodySmall
                                    ?.copyWith(color: theme.hintColor),
                              ),
                            ),
                            if (_dirty)
                              Text(
                                '未保存',
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: theme.colorScheme.primary,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                          ],
                        ),
                      ),
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
                          child: TextField(
                            controller: _controller,
                            maxLines: null,
                            expands: true,
                            textAlignVertical: TextAlignVertical.top,
                            style: const TextStyle(
                              fontFamily: 'monospace',
                              fontSize: 12,
                              height: 1.5,
                            ),
                            decoration: const InputDecoration(
                              border: OutlineInputBorder(),
                              isDense: true,
                              contentPadding: EdgeInsets.all(12),
                              hintText: '文件内容',
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
      ),
    );
  }
}