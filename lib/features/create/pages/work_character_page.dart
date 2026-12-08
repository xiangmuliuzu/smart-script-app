import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/config/app_config.dart';
import '../../../core/network/api_exception.dart';
import '../../../core/services/native_image_picker.dart';
import '../../../core/theme/app_colors.dart';
import '../../../shared/widgets/common_views.dart';
import '../data/author_work_providers.dart';
import '../data/blueprint_models.dart';
import '../data/blueprint_providers.dart';
import '../data/create_providers.dart';
import '../data/work_character_models.dart';

/// 作品角色头像（作者侧）。
///
/// 人物来源：后端首次加载时从 AI 创作台账「主要人物」按「姓名：」惰性导入，
/// 之后以 sys_work_character 为准；作者可手动补充台账未收录的人物。
/// 头像来源：平台预置动漫头像库，或作者本地上传（同一张图片上传接口）。
///
/// 交互：点人物行 → 底部弹层选头像；选中即保存（独立接口），不并入设置页的「保存」。
class WorkCharacterPage extends ConsumerWidget {
  const WorkCharacterPage({super.key, required this.workId, this.title});

  final int workId;

  /// 仅用于空态提示文案，可为空。
  final String? title;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(workCharactersProvider(workId));
    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        title: const Text('角色头像'),
        actions: [
          IconButton(
            tooltip: '添加人物',
            onPressed: () => _addCharacter(context, ref),
            icon: const Icon(Icons.person_add_alt_1_outlined),
          ),
        ],
      ),
      body: async.when(
        loading: () => const LoadingView(message: '加载中'),
        error: (error, _) => ErrorView(
          message: error is ApiException ? error.message : '加载失败，请稍后重试',
          onRetry: () => ref.invalidate(workCharactersProvider(workId)),
        ),
        data: (characters) => RefreshIndicator(
          onRefresh: () async => ref.invalidate(workCharactersProvider(workId)),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 32),
            children: [
              const _HintCard(),
              const SizedBox(height: 8),
              if (characters.isEmpty)
                _EmptyState(onAdd: () => _addCharacter(context, ref))
              else
                _CharacterList(
                  characters: characters,
                  onTap: (character) => _openPicker(context, ref, character),
                  onEdit: (character) => _editCharacter(context, ref, character),
                ),
            ],
          ),
        ),
      ),
    );
  }

  /// 手动补充人物：解决非 AI 创作、或台账未收录的配角。
  ///
  /// 用底部弹层而非 AlertDialog，与「编辑人物资料」保持同一交互；
  /// 输入框控制器由 [_AddCharacterSheet] 自己持有并随弹层销毁释放，
  /// 不能在关闭后再手动 dispose——关闭动画期间 TextField 仍会读取控制器。
  Future<void> _addCharacter(BuildContext context, WidgetRef ref) async {
    final name = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.card,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (_) => const _AddCharacterSheet(),
    );
    if (name == null || name.isEmpty || !context.mounted) return;
    try {
      await ref.read(authorWorkRepositoryProvider).addCharacter(
            workId,
            name: name,
          );
      ref.invalidate(workCharactersProvider(workId));
    } on ApiException catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  /// 打开头像选择弹层；选中或移除后刷新列表。
  Future<void> _openPicker(
    BuildContext context,
    WidgetRef ref,
    WorkCharacter character,
  ) async {
    final changed = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _AvatarPickerSheet(workId: workId, character: character),
    );
    if (changed == true) {
      ref.invalidate(workCharactersProvider(workId));
    }
  }

  /// 编辑人物资料：身份 + 简介（姓名保持与台账一致，不在此处改）。
  Future<void> _editCharacter(
    BuildContext context,
    WidgetRef ref,
    WorkCharacter character,
  ) async {
    // 用底部弹层而非 AlertDialog：简介动辄两三百字，小弹窗里只能看到几行。
    // 输入框控制器由 [_EditCharacterSheet] 自己持有并随弹层销毁释放；
    // 不能在这里等弹层关闭后再手动 dispose——关闭动画期间 TextField 仍会用控制器。
    final result = await showModalBottomSheet<_CharacterEditResult>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.card,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (_) => _EditCharacterSheet(character: character),
    );
    if (result == null || !context.mounted) return;
    try {
      await ref.read(authorWorkRepositoryProvider).updateCharacter(
            workId,
            character.characterId,
            name: character.name,
            alias: character.alias,
            roleType: result.roleType,
            intro: result.intro,
          );
      ref.invalidate(workCharactersProvider(workId));
    } on ApiException catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.message)));
    }
  }
}

/// 人物资料编辑结果。
class _CharacterEditResult {
  const _CharacterEditResult({required this.roleType, required this.intro});

  final String roleType;
  final String intro;
}

/// 人物资料编辑弹层。
///
/// 控制器放在 State 里，由 [dispose] 统一释放，避免弹层关闭动画期间
/// 控制器被提前销毁触发 `_dependents.isEmpty` 断言红屏。
class _EditCharacterSheet extends StatefulWidget {
  const _EditCharacterSheet({required this.character});

  final WorkCharacter character;

  @override
  State<_EditCharacterSheet> createState() => _EditCharacterSheetState();
}

class _EditCharacterSheetState extends State<_EditCharacterSheet> {
  late final TextEditingController _roleController;
  late final TextEditingController _introController;

  @override
  void initState() {
    super.initState();
    _roleController = TextEditingController(text: widget.character.roleType);
    _introController = TextEditingController(text: widget.character.intro);
  }

  @override
  void dispose() {
    _roleController.dispose();
    _introController.dispose();
    super.dispose();
  }

  void _submit() {
    Navigator.of(context).pop(
      _CharacterEditResult(
        roleType: _roleController.text.trim(),
        intro: _introController.text.trim(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '编辑「${widget.character.name}」',
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        color: AppColors.text1,
                      ),
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close, size: 20),
                    color: AppColors.text3,
                  ),
                ],
              ),
              const SizedBox(height: 4),
              TextField(
                controller: _roleController,
                maxLength: 20,
                decoration: const InputDecoration(
                  labelText: '身份',
                  hintText: '主角 / 配角 / 反派',
                  counterText: '',
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _introController,
                maxLength: 500,
                minLines: 7,
                maxLines: 10,
                decoration: const InputDecoration(
                  labelText: '人物简介',
                  hintText: '会展示在作品详情的人物介绍里',
                  alignLabelWithHint: true,
                ),
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => Navigator.of(context).pop(),
                      child: const Text('取消'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: FilledButton(
                      onPressed: _submit,
                      child: const Text('保存'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 添加人物弹层。
///
/// 姓名上限与后端 varchar(50) 一致；姓名为空时「添加」置灰，避免发空请求。
class _AddCharacterSheet extends StatefulWidget {
  const _AddCharacterSheet();

  @override
  State<_AddCharacterSheet> createState() => _AddCharacterSheetState();
}

class _AddCharacterSheetState extends State<_AddCharacterSheet> {
  static const int _nameMax = 50;

  final TextEditingController _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final name = _controller.text.trim();
    if (name.isEmpty) return;
    Navigator.of(context).pop(name);
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      '添加人物',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        color: AppColors.text1,
                      ),
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close, size: 20),
                    color: AppColors.text3,
                  ),
                ],
              ),
              const SizedBox(height: 4),
              TextField(
                controller: _controller,
                autofocus: true,
                maxLength: _nameMax,
                textInputAction: TextInputAction.done,
                onChanged: (_) => setState(() {}),
                onSubmitted: (_) => _submit(),
                decoration: const InputDecoration(
                  labelText: '人物姓名',
                  hintText: '如：林小满',
                  counterText: '',
                ),
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => Navigator.of(context).pop(),
                      child: const Text('取消'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: FilledButton(
                      onPressed:
                          _controller.text.trim().isEmpty ? null : _submit,
                      child: const Text('添加'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 顶部说明：头像展示位 + 可选填。
class _HintCard extends StatelessWidget {
  const _HintCard();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.primaryTint,
        borderRadius: BorderRadius.circular(AppRadius.rSmall),
      ),
      child: const Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.info_outline, size: 16, color: AppColors.text3),
          SizedBox(width: 8),
          Expanded(
            child: Text(
              '头像会展示在作品详情的人物介绍中，可选填。人物来自 AI 创作的人物便签，也可手动添加。',
              style: TextStyle(fontSize: 12, color: AppColors.text2, height: 1.5),
            ),
          ),
        ],
      ),
    );
  }
}

/// 空态：角色表为空（台账也没有主要人物）。
class _EmptyState extends StatelessWidget {
  const _EmptyState({required this.onAdd});

  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 32),
      decoration: BoxDecoration(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(AppRadius.r),
      ),
      child: Column(
        children: [
          const Icon(Icons.groups_outlined, size: 40, color: AppColors.text3),
          const SizedBox(height: 12),
          const Text(
            '还没有人物设定',
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w600,
              color: AppColors.text1,
            ),
          ),
          const SizedBox(height: 6),
          const Text(
            '可在 AI 创作的人物便签里补充主要人物，\n或直接手动添加。',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 12, color: AppColors.text3, height: 1.6),
          ),
          const SizedBox(height: 16),
          OutlinedButton.icon(
            onPressed: onAdd,
            icon: const Icon(Icons.add, size: 16),
            label: const Text('手动添加人物'),
          ),
        ],
      ),
    );
  }
}

/// 人物列表卡片。
class _CharacterList extends StatelessWidget {
  const _CharacterList({
    required this.characters,
    required this.onTap,
    required this.onEdit,
  });

  final List<WorkCharacter> characters;
  final ValueChanged<WorkCharacter> onTap;
  final ValueChanged<WorkCharacter> onEdit;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(AppRadius.r),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          for (int i = 0; i < characters.length; i++)
            Column(
              children: [
                if (i > 0)
                  const Divider(height: 1, indent: 68, endIndent: 12),
                InkWell(
                  onTap: () => onTap(characters[i]),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    child: Row(
                      children: [
                        _CharacterAvatar(character: characters[i], size: 44),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                characters[i].name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w600,
                                  color: AppColors.text1,
                                ),
                              ),
                              if (characters[i].roleLabel.isNotEmpty) ...[
                                const SizedBox(height: 2),
                                Text(
                                  characters[i].roleLabel,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 12,
                                    color: AppColors.text3,
                                  ),
                                ),
                              ],
                              if (characters[i].intro.isNotEmpty) ...[
                                const SizedBox(height: 2),
                                Text(
                                  characters[i].intro,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 12,
                                    color: AppColors.text2,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                        IconButton(
                          onPressed: () => onEdit(characters[i]),
                          icon: const Icon(Icons.edit_outlined, size: 18),
                          color: AppColors.text3,
                          visualDensity: VisualDensity.compact,
                          tooltip: '编辑人物资料',
                        ),
                        Text(
                          characters[i].hasAvatar ? '更换' : '选择头像',
                          style: TextStyle(
                            fontSize: 13,
                            color: characters[i].hasAvatar
                                ? AppColors.text2
                                : AppColors.primary,
                          ),
                        ),
                        const SizedBox(width: 2),
                        const Icon(
                          Icons.chevron_right,
                          size: 18,
                          color: AppColors.text3,
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
        ],
      ),
    );
  }
}

/// 圆形头像：有图显示图片，无图显示姓名首字占位。
class _CharacterAvatar extends StatelessWidget {
  const _CharacterAvatar({required this.character, required this.size});

  final WorkCharacter character;
  final double size;

  @override
  Widget build(BuildContext context) {
    final placeholder = Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: const BoxDecoration(
        color: AppColors.primaryTint,
        shape: BoxShape.circle,
      ),
      child: Text(
        character.name.isEmpty ? '?' : character.name.substring(0, 1),
        style: TextStyle(
          fontSize: size * 0.38,
          fontWeight: FontWeight.w600,
          color: AppColors.primary,
        ),
      ),
    );
    if (!character.hasAvatar) return placeholder;
    return ClipOval(
      child: Image.network(
        character.avatarUrl,
        width: size,
        height: size,
        fit: BoxFit.cover,
        errorBuilder: (_, __, ___) => placeholder,
      ),
    );
  }
}

/// 头像选择弹层：预置库 / 我的上传 / AI 生成（作品资料里的三视图与证件照）。
class _AvatarPickerSheet extends ConsumerStatefulWidget {
  const _AvatarPickerSheet({required this.workId, required this.character});

  final int workId;
  final WorkCharacter character;

  @override
  ConsumerState<_AvatarPickerSheet> createState() => _AvatarPickerSheetState();
}

class _AvatarPickerSheetState extends ConsumerState<_AvatarPickerSheet> {
  /// 5MB：与封面、PC 端轮播素材同一上限。
  static const int _maxBytes = 5 * 1024 * 1024;

  static const Map<String, String> _categoryLabels = {
    'gufeng': '古风',
    'xiaoyuan': '校园',
    'xuanhuan': '玄幻',
  };

  int _tab = 0;

  /// 空串表示「全部」。
  String _category = '';

  bool _busy = false;

  Future<void> _apply(Future<WorkCharacter> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } on ApiException catch (e) {
      _toast(e.message);
    } catch (_) {
      _toast('头像设置失败，请稍后重试');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pickUpload() async {
    if (_busy) return;
    try {
      final picked = await NativeImagePicker.pickImage();
      if (picked == null) return;
      if (picked.sizeInBytes > _maxBytes) {
        _toast('头像不能超过 5MB');
        return;
      }
      final url = await ref.read(createRepositoryProvider).uploadCoverBytes(
            bytes: picked.bytes,
            filename: picked.filename,
          );
      if (!mounted) return;
      await _apply(
        () => ref.read(authorWorkRepositoryProvider).bindUploadAvatar(
              widget.workId,
              widget.character.characterId,
              url,
            ),
      );
    } on NativeImageException catch (e) {
      _toast(e.message);
    } on ApiException catch (e) {
      _toast(e.message);
    } catch (_) {
      _toast('头像上传失败，请稍后重试');
    }
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final presetsAsync = ref.watch(avatarPresetsProvider);
    final categories = <String>{''};
    for (final preset in presetsAsync.valueOrNull ?? const <AvatarPreset>[]) {
      if (preset.category.isNotEmpty) categories.add(preset.category);
    }
    final presets = (presetsAsync.valueOrNull ?? const <AvatarPreset>[])
        .where((p) => _category.isEmpty || p.category == _category)
        .toList();

    return Container(
      height: MediaQuery.of(context).size.height * 0.66,
      decoration: const BoxDecoration(
        color: AppColors.card,
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      child: Column(
        children: [
          const SizedBox(height: 8),
          Container(
            width: 36,
            height: 4,
            decoration: BoxDecoration(
              color: AppColors.text3.withOpacity(0.3),
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 8, 0),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    '为「${widget.character.name}」选择头像',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                      color: AppColors.text1,
                    ),
                  ),
                ),
                IconButton(
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.close, size: 20),
                ),
              ],
            ),
          ),
          _TabBar(
            index: _tab,
            onChanged: (index) => setState(() => _tab = index),
          ),
          Expanded(
            child: _tab == 0
                ? _buildPresets(presetsAsync, categories.toList(), presets)
                : _tab == 1
                    ? _buildUpload()
                    : _buildAiImages(),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: Row(
                children: [
                  if (widget.character.hasAvatar)
                    TextButton(
                      onPressed: _busy
                          ? null
                          : () => _apply(
                                () => ref
                                    .read(authorWorkRepositoryProvider)
                                    .clearAvatar(
                                      widget.workId,
                                      widget.character.characterId,
                                    ),
                              ),
                      child: const Text('移除头像'),
                    ),
                  const Spacer(),
                  Text(
                    _busy ? '保存中…' : '',
                    style: const TextStyle(
                      fontSize: 12,
                      color: AppColors.text3,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPresets(
    AsyncValue<List<AvatarPreset>> async,
    List<String> categories,
    List<AvatarPreset> presets,
  ) {
    if (async.isLoading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (async.hasError) {
      // 预置库是公开接口，失败多为网络抖动：给一次手动重试，不必退出弹层重进。
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              '预置头像加载失败',
              style: TextStyle(fontSize: 13, color: AppColors.text3),
            ),
            const SizedBox(height: 8),
            OutlinedButton(
              onPressed: () => ref.invalidate(avatarPresetsProvider),
              child: const Text('重试'),
            ),
          ],
        ),
      );
    }
    return Column(
      children: [
        SizedBox(
          height: 44,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            itemCount: categories.length,
            separatorBuilder: (_, __) => const SizedBox(width: 8),
            itemBuilder: (context, index) {
              final category = categories[index];
              final active = category == _category;
              return Center(
                child: GestureDetector(
                  onTap: () => setState(() => _category = category),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: active ? AppColors.primary : AppColors.card,
                      borderRadius: BorderRadius.circular(AppRadius.rSmall),
                    ),
                    child: Text(
                      category.isEmpty
                          ? '全部'
                          : (_categoryLabels[category] ?? category),
                      style: TextStyle(
                        fontSize: 13,
                        color: active ? Colors.white : AppColors.text2,
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
        Expanded(
          child: presets.isEmpty
              ? const Center(
                  child: Text(
                    '暂无预置头像',
                    style: TextStyle(fontSize: 13, color: AppColors.text3),
                  ),
                )
              : GridView.builder(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                  gridDelegate:
                      const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 4,
                    mainAxisSpacing: 12,
                    crossAxisSpacing: 12,
                  ),
                  itemCount: presets.length,
                  itemBuilder: (context, index) {
                    final preset = presets[index];
                    final selected =
                        widget.character.avatarUrl == preset.url;
                    return GestureDetector(
                      onTap: _busy
                          ? null
                          : () => _apply(
                                () => ref
                                    .read(authorWorkRepositoryProvider)
                                    .bindPresetAvatar(
                                      widget.workId,
                                      widget.character.characterId,
                                      preset.presetId,
                                    ),
                              ),
                      child: Container(
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: selected
                                ? AppColors.primary
                                : Colors.transparent,
                            width: 2,
                          ),
                        ),
                        child: ClipOval(
                          child: Image.network(
                            preset.url,
                            fit: BoxFit.cover,
                            errorBuilder: (_, __, ___) => Container(
                              color: AppColors.primaryTint,
                              alignment: Alignment.center,
                              child: Text(
                                preset.name.isEmpty
                                    ? '?'
                                    : preset.name.substring(0, 1),
                                style: const TextStyle(
                                  fontSize: 16,
                                  color: AppColors.primary,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _buildUpload() {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 96,
            height: 96,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: AppColors.card,
              shape: BoxShape.circle,
              border: Border.all(color: AppColors.primaryTint, width: 2),
            ),
            child: const Icon(
              Icons.add_photo_alternate_outlined,
              size: 32,
              color: AppColors.text3,
            ),
          ),
          const SizedBox(height: 16),
          FilledButton(
            onPressed: _busy ? null : _pickUpload,
            child: const Text('从相册选择'),
          ),
          const SizedBox(height: 8),
          const Text(
            '支持 JPG / PNG，不超过 5MB，建议 1:1 方形图',
            style: TextStyle(fontSize: 12, color: AppColors.text3),
          ),
        ],
      ),
    );
  }

  /// AI 生成图：取作品资料里同名人物的证件照与三视图，选中后只绑定图片地址，
  /// 不重复上传文件（与 PC 工作台「管理图片」产出的是同一份资料）。
  Widget _buildAiImages() {
    final async = ref.watch(workBlueprintProvider(widget.workId));
    if (async.isLoading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (async.hasError) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              'AI 生成图片加载失败',
              style: TextStyle(fontSize: 13, color: AppColors.text3),
            ),
            const SizedBox(height: 8),
            OutlinedButton(
              onPressed: () =>
                  ref.invalidate(workBlueprintProvider(widget.workId)),
              child: const Text('重试'),
            ),
          ],
        ),
      );
    }

    final character = _matchBlueprintCharacter(async.valueOrNull);
    final images = <({String label, String url})>[];
    if (character != null) {
      if (character.portraitUrl.isNotEmpty) {
        images.add((label: '证件照', url: character.portraitUrl));
      }
      const viewLabels = {'front': '正视图', 'side': '侧视图', 'back': '后视图'};
      for (final entry in viewLabels.entries) {
        final url = character.threeViewUrls[entry.key] ?? '';
        if (url.isNotEmpty) images.add((label: entry.value, url: url));
      }
    }

    if (images.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 32),
          child: Text(
            '「${widget.character.name}」还没有 AI 生成的图片\n可到人物档案里生成三视图和证件照',
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 13,
              height: 1.6,
              color: AppColors.text3,
            ),
          ),
        ),
      );
    }

    return GridView.builder(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 2,
        mainAxisSpacing: 12,
        crossAxisSpacing: 12,
        childAspectRatio: 0.78,
      ),
      itemCount: images.length,
      itemBuilder: (context, index) {
        final image = images[index];
        final selected = widget.character.avatarUrl ==
            AppConfig.resolveAssetUrl(image.url);
        return GestureDetector(
          onTap: _busy
              ? null
              : () => _apply(
                    () => ref
                        .read(authorWorkRepositoryProvider)
                        .bindUploadAvatar(
                          widget.workId,
                          widget.character.characterId,
                          image.url,
                        ),
                  ),
          child: Container(
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(AppRadius.rSmall),
              border: Border.all(
                color: selected ? AppColors.primary : Colors.transparent,
                width: 2,
              ),
            ),
            child: Stack(
              fit: StackFit.expand,
              children: [
                Image.network(
                  AppConfig.resolveAssetUrl(image.url),
                  fit: BoxFit.cover,
                  errorBuilder: (_, __, ___) => Container(
                    color: AppColors.primaryTint,
                    alignment: Alignment.center,
                    child: const Icon(
                      Icons.broken_image_outlined,
                      size: 24,
                      color: AppColors.text3,
                    ),
                  ),
                ),
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                    color: Colors.black.withOpacity(0.42),
                    child: Text(
                      image.label,
                      style: const TextStyle(fontSize: 12, color: Colors.white),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  /// 人物头像与作品资料人物按姓名对齐；台账手工补的人物可能带后缀，退化为包含匹配。
  BlueprintCharacter? _matchBlueprintCharacter(StoryBlueprint? blueprint) {
    if (blueprint == null) return null;
    final name = widget.character.name.trim();
    if (name.isEmpty) return null;
    for (final character in blueprint.characters) {
      if (character.name.trim() == name) return character;
    }
    for (final character in blueprint.characters) {
      final other = character.name.trim();
      if (other.isNotEmpty && (other.contains(name) || name.contains(other))) {
        return character;
      }
    }
    return null;
  }
}

/// 预置 / 上传 / AI 生成 三个 Tab。
class _TabBar extends StatelessWidget {
  const _TabBar({required this.index, required this.onChanged});

  final int index;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: Row(
        children: [
          _tab('预置头像', 0),
          const SizedBox(width: 20),
          _tab('我的上传', 1),
          const SizedBox(width: 20),
          _tab('AI 生成', 2),
        ],
      ),
    );
  }

  Widget _tab(String label, int value) {
    final active = index == value;
    return GestureDetector(
      onTap: () => onChanged(value),
      behavior: HitTestBehavior.opaque,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 8),
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(
              color: active ? AppColors.primary : Colors.transparent,
              width: 2,
            ),
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 14,
            fontWeight: active ? FontWeight.w600 : FontWeight.normal,
            color: active ? AppColors.text1 : AppColors.text3,
          ),
        ),
      ),
    );
  }
}
