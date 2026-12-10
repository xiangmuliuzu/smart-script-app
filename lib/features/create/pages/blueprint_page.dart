import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/router/route_paths.dart';
import '../../../core/services/native_image_picker.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/app_toast.dart';
import '../../ai/ai_quota_dialog.dart';
import '../../welfare/data/welfare_providers.dart';
import '../data/blueprint_models.dart';
import '../data/author_work_providers.dart';
import '../data/blueprint_providers.dart';
import '../data/chapter_meta_models.dart';
import '../widgets/blueprint_edit_sheets.dart';
import '../widgets/blueprint_text_edit_sheet.dart';
import '../widgets/blueprint_visuals.dart';
import 'blueprint_sections.dart';

/// 「作品资料」页（资料确认页 + 作品资料页共用）。
///
/// 两种模式：
///   - [workId] > 0：已有作品，从工作台 / 章节页进入查看和修改资料；
///   - [sessionId] > 0：AI 刚生成的待确认会话，底部主按钮为「确认资料，AI 生成 N 集」，
///     次按钮为「只确认资料，逐集创作」。
///
/// 区块严格对齐原型：封面卡 → 故事核心 → 世界与规则 → 主要人物 → 人物关系 → 关键物品。
/// 编辑真实落库：
///   - 故事核心 / 世界与规则 / 人物 / 物品 → 台账（`PUT /content/works/{workId}/ledger`）；
///   - 简介 / 封面 → 作品基本信息（`PUT /users/me/works/{workId}`）；
///   - 各段 AI 重新整理 → 后端 `blueprint/regenerate`，draft 会话只刷新本地资料，
///     已确认作品同时同步台账。
class BlueprintPage extends ConsumerStatefulWidget {
  const BlueprintPage({
    super.key,
    this.workId = 0,
    this.sessionId = 0,
    this.workTitle = '',
    this.isConfirmation = false,
    this.fromWorkspace = false,
  });

  final int workId;
  final int sessionId;
  final String workTitle;

  /// AI 刚生成的资料，进入即展示，底部主按钮为确认。
  final bool isConfirmation;

  /// 是否从作品工作台进入：是则「完成」直接返回工作台，避免重复打开。
  final bool fromWorkspace;

  @override
  ConsumerState<BlueprintPage> createState() => _BlueprintPageState();
}

class _BlueprintPageState extends ConsumerState<BlueprintPage> {
  StoryBlueprint? _blueprint;
  ChapterMetaTable _chapterMeta = ChapterMetaTable.empty;
  int _sessionId = 0;
  int _createdWorkId = 0;
  String _sessionTitle = '';
  bool _loading = true;
  bool _saving = false;
  String _error = '';
  String _busySection = '';
  bool _confirming = false;
  /// 是否已经把用户送出资料页：确认成功后自动跳工作台，避免点击「完成」重复跳转。
  bool _leftToWorkspace = false;
  String _confirmStep = '正在创建作品…';
  late final TextEditingController _batchCtrl =
      TextEditingController(text: '12');

  bool get _isConfirmation =>
      widget.isConfirmation || _createdWorkId == 0 && widget.workId == 0;

  /// 作品 ID：待确认页确认后拿到；资料页直接用入参。
  int get _workId => _createdWorkId > 0 ? _createdWorkId : widget.workId;

  /// 有可用的 AI 起稿会话即可重新整理：资料确认前的 draft 会话支持单项重生成，
  /// 已确认作品则走同一接口并同步台账。
  bool get _canRegenerate => _sessionId > 0;

  @override
  void initState() {
    super.initState();
    _sessionId = widget.sessionId;
    _load();
  }

  @override
  void dispose() {
    _batchCtrl.dispose();
    super.dispose();
  }

  /// 资料确认页的「一次生成」默认取作品资料里的计划集数。
  void _syncBatchEpisodes(StoryBlueprint blueprint) {
    final episodes = blueprint.planEpisodes >= 1 && blueprint.planEpisodes <= 50
        ? blueprint.planEpisodes
        : 12;
    final text = '$episodes';
    if (_batchCtrl.text != text) _batchCtrl.text = text;
  }

  int? get _batchEpisodes {
    final value = int.tryParse(_batchCtrl.text.trim());
    if (value == null || value < 1 || value > 50) return null;
    return value;
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = '';
    });
    try {
      if (widget.sessionId > 0) {
        final session = await ref
            .read(blueprintRepositoryProvider)
            .session(widget.sessionId);
        if (!mounted) return;
        setState(() {
          _blueprint = session.blueprint;
          _sessionId = session.sessionId;
          _createdWorkId = session.workId;
          _sessionTitle = session.title;
          _loading = false;
        });
        _syncBatchEpisodes(session.blueprint);
        return;
      }
      final repo = ref.read(blueprintRepositoryProvider);
      final latest =
          await ref.read(workBlueprintProvider(widget.workId).future);
      final meta = await ref
          .read(workChapterMetaProvider(widget.workId).future)
          .catchError((_) => ChapterMetaTable.empty);
      if (!mounted) return;
      setState(() {
        _blueprint = latest;
        _chapterMeta = meta;
        _loading = false;
      });
      _syncBatchEpisodes(latest);
      // 会话编号：只有已确认的资料会话才能走 AI 重新整理；读取失败不影响展示。
      unawaited(repo.workSession(widget.workId).then((session) {
        if (!mounted || session == null) return;
        setState(() => _sessionId = session.sessionId);
      }).catchError((_) {}));
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e is ApiException ? e.message : '资料加载失败，请稍后重试';
        _loading = false;
      });
    }
  }

  /// 保存结构化资料（转换为台账后整份写入，与 PC 创作者端共用一份数据）。
  Future<bool> _persist(StoryBlueprint next,
      {required String successText}) async {
    if (_workId <= 0) {
      showAppToast(context, '请先确认资料创建作品后再修改');
      return false;
    }
    setState(() => _saving = true);
    final previous = _blueprint;
    setState(() => _blueprint = next);
    try {
      await ref.read(blueprintRepositoryProvider).saveBlueprint(_workId, next);
      ref.invalidate(workLedgerProvider(_workId));
      ref.invalidate(workBlueprintProvider(_workId));
      if (mounted) showAppToast(context, successText);
      return true;
    } on ApiException catch (e) {
      if (!mounted) return false;
      setState(() => _blueprint = previous);
      showAppToast(context, e.message);
      if (isQuotaInsufficientError(e)) {
        await showAiQuotaInsufficientDialog(context, message: e.message);
      }
      return false;
    } catch (_) {
      if (!mounted) return false;
      setState(() => _blueprint = previous);
      showAppToast(context, '保存失败，请稍后重试');
      return false;
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _editStoryCore() async {
    final blueprint = _blueprint;
    if (blueprint == null || _saving) return;
    final next = await showStoryCoreEditSheet(context, blueprint.storyCore);
    if (next == null || !mounted) return;
    await _persist(
      blueprint.copyWith(storyCore: next),
      successText: '故事核心已保存',
    );
  }

  Future<void> _editWorld() async {
    final blueprint = _blueprint;
    if (blueprint == null || _saving) return;
    final next = await showWorldEditSheet(context, blueprint.world);
    if (next == null || !mounted) return;
    await _persist(
      blueprint.copyWith(world: next),
      successText: '世界与规则已保存',
    );
  }

  Future<void> _editItem(String key) async {
    final blueprint = _blueprint;
    final item = blueprint?.itemByKey(key);
    if (blueprint == null || item == null || _saving) return;
    final next = await showItemEditSheet(context, item);
    if (next == null || !mounted) return;
    final items = [
      for (final entry in blueprint.items)
        if (entry.key == key) next else entry,
    ];
    await _persist(
      blueprint.copyWith(items: items),
      successText: '物品资料已保存',
    );
  }

  /// 手动添加人物（非 AI 生成作品的资产入口）：填表后写回台账，
  /// 随后人物档案可生成三视图（无会话时走按作品存图）。
  Future<void> _addCharacter() async {
    final blueprint = _blueprint;
    if (blueprint == null || _saving || _workId <= 0) return;
    final draft = await showCharacterEditSheet(
      context,
      const BlueprintCharacter(),
      title: '添加人物',
    );
    if (draft == null || !mounted) return;
    final name = draft.name.trim();
    if (name.isEmpty) {
      showAppToast(context, '人物姓名不能为空');
      return;
    }
    if (blueprint.characters.any((c) => c.name.trim() == name)) {
      showAppToast(context, '「$name」已在作品资料中，可直接点开修改');
      return;
    }
    final character =
        draft.copyWith(key: blueprintNameKey('c', name), name: name);
    await _persist(
      blueprint.copyWith(characters: [...blueprint.characters, character]),
      successText: '人物已添加到作品资料，可点开生成三视图',
    );
  }

  /// 手动添加物品：填表后写回台账，随后物品详情可生成三视图。
  Future<void> _addItem() async {
    final blueprint = _blueprint;
    if (blueprint == null || _saving || _workId <= 0) return;
    final draft = await showItemEditSheet(
      context,
      const BlueprintItem(),
      title: '添加物品',
    );
    if (draft == null || !mounted) return;
    final name = draft.name.trim();
    if (name.isEmpty) {
      showAppToast(context, '物品名称不能为空');
      return;
    }
    if (blueprint.items.any((i) => i.name.trim() == name)) {
      showAppToast(context, '「$name」已在作品资料中，可直接点开修改');
      return;
    }
    final item = draft.copyWith(key: blueprintNameKey('i', name), name: name);
    await _persist(
      blueprint.copyWith(items: [...blueprint.items, item]),
      successText: '物品已添加到作品资料，可点开生成三视图',
    );
  }

  Future<void> _openItem(String key) async {
    final blueprint = _blueprint;
    final item = blueprint?.itemByKey(key);
    if (item == null) return;
    final action = await showItemDetailSheet(
      context,
      item: item,
      appearances: _chapterMeta.appearancesOfItem(item.key),
      // 待确认资料只读：物品详情仅展示，不提供编辑入口。
      canEdit: _workId > 0 && !_saving,
      workId: _workId,
      sessionId: _sessionId,
      artStyle: blueprint?.storyCore.narrativeStyle ?? '',
      onImagesSaved: _refreshAfterImages,
    );
    if (action == 'edit' && mounted) await _editItem(key);
  }

  /// 物品生成图写回后刷新资料视图。
  void _refreshAfterImages() {
    if (_workId > 0) {
      ref.invalidate(workBlueprintProvider(_workId));
      ref.invalidate(workLedgerProvider(_workId));
    }
    if (_sessionId > 0) {
      ref.invalidate(blueprintSessionProvider(_sessionId));
    }
  }

  /// 重新整理资料（单项 / 全部）。仅要求存在 AI 起稿会话，draft 阶段也可整理。
  Future<void> _regenerate(String section,
      {String? key, String? instruction}) async {
    if (_busySection.isNotEmpty || _saving) return;
    if (!_canRegenerate) {
      showAppToast(context, '当前作品没有可用于整理的 AI 起稿会话，请直接在资料上编辑');
      return;
    }
    final quota = ref.read(welfareAssetProvider).valueOrNull;
    if (quota != null && quota.points.balance == 0) {
      await showAiQuotaInsufficientDialog(context);
      return;
    }
    final label = switch (section) {
      'storyCore' => '故事核心',
      'world' => '世界与规则',
      'characters' => '主要人物',
      'items' => '关键物品',
      'relations' => '人物关系',
      _ => '全部资料',
    };
    setState(() => _busySection = section);
    try {
      final result = await ref.read(blueprintRepositoryProvider).regenerate(
            sessionId: _sessionId,
            section: section,
            key: key,
            instruction: instruction,
          );
      if (!mounted) return;
      if (_workId > 0) {
        await _persist(
          result.blueprint.copyWith(status: 'confirmed'),
          successText: 'AI 已重新整理$label',
        );
      } else {
        setState(() {
          _blueprint = result.blueprint.copyWith(status: 'draft');
          _sessionId = result.sessionId;
        });
        showAppToast(context, 'AI 已重新整理$label');
      }
      ref.invalidate(welfareAssetProvider);
    } on ApiException catch (e) {
      if (!mounted) return;
      if (isQuotaInsufficientError(e)) {
        await showAiQuotaInsufficientDialog(context, message: e.message);
      } else {
        showAppToast(context, e.message);
      }
    } catch (_) {
      if (mounted) showAppToast(context, '整理失败，请稍后重试');
    } finally {
      if (mounted) setState(() => _busySection = '');
    }
  }

  /// 每个资料分区给一条对得上的示例，避免人物、物品都套用同一条关系示例。
  String _regenerateHint(String section) => switch (section) {
        'storyCore' => '例如：把主线冲突提前到开篇，结尾留一个反转。',
        'world' => '例如：补一条规则，比如“只有直播中的声音能被听见”。',
        'characters' => '例如：新增一个人物，或调整已有人物的方向（身份、动机、立场）。',
        'items' => '例如：创建一个新道具，或让关键物品和主线绑定，写清来源、用途和持有人。',
        'relations' => '例如：如果人物关系和你设想的不一样，就把你想要的关系直接告诉 AI。',
        _ => '例如：冲突再提前一点，人物关系更紧张。',
      };

  /// 单项重新整理时先收集作者意见。
  ///
  /// 输入框控制器由弹窗自身的 State 持有并释放：弹窗退场动画期间 TextField 仍然挂载，
  /// 若在 showDialog 返回后立刻 dispose，键盘收起触发的重建会再次监听已释放的控制器并崩溃。
  Future<void> _askRegenerateInstruction(String section, {String? key}) async {
    final instruction = await showDialog<String>(
      context: context,
      builder: (_) => _RegenerateInstructionDialog(
        hintText: _regenerateHint(section),
      ),
    );
    if (instruction == null || !mounted) return;
    await _regenerate(section, key: key, instruction: instruction.trim());
  }

  Future<void> _editCoverSummary() async {
    final blueprint = _blueprint;
    if (blueprint == null || _saving || _workId <= 0) return;
    final value = await showBlueprintTextEditSheet(
      context,
      title: '编辑一句话简介',
      subtitle: '会同步到作品简介，写作时作为全书背景',
      initialValue: blueprint.storySummary,
    );
    if (value == null || !mounted) return;
    setState(() => _saving = true);
    try {
      await ref.read(blueprintRepositoryProvider).updateWorkBase(
            _workId,
            summary: value.trim(),
          );
      ref.invalidate(workBlueprintProvider(_workId));
      if (!mounted) return;
      setState(() {
        _blueprint = blueprint.copyWith(
          storyCore: blueprint.storyCore.copyWith(
            summary: value.trim(),
            logline: blueprint.storyCore.logline.isEmpty
                ? firstSentence(value.trim())
                : blueprint.storyCore.logline,
          ),
        );
      });
      showAppToast(context, '作品简介已保存');
    } on ApiException catch (e) {
      if (mounted) showAppToast(context, e.message);
    } catch (_) {
      if (mounted) showAppToast(context, '保存失败，请稍后重试');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _changeCover() async {
    if (_saving || _workId <= 0) return;
    setState(() => _saving = true);
    try {
      final picked = await NativeImagePicker.pickImage(filenamePrefix: 'cover');
      if (picked == null) return;
      final url = await ref.read(blueprintRepositoryProvider).uploadCover(
            bytes: picked.bytes,
            filename: picked.filename,
          );
      await ref
          .read(blueprintRepositoryProvider)
          .updateWorkBase(_workId, cover: url);
      ref.invalidate(authorWorkDetailProvider(_workId));
      ref.invalidate(authorWorkCatalogProvider(_workId));
      ref.invalidate(myWorksPageProvider);
      if (mounted) showAppToast(context, '封面已更新');
    } on NativeImageException catch (e) {
      if (mounted) showAppToast(context, e.message);
    } on ApiException catch (e) {
      if (mounted) showAppToast(context, e.message);
    } catch (_) {
      if (mounted) showAppToast(context, '封面上传失败，请稍后重试');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  /// 确认资料：创建作品；[episodes] > 0 时再提交一键生成任务。
  ///
  /// 创建成功但批量任务提交失败时不把用户卡在资料页：提示后仍进入工作台，
  /// 可在工作台重新发起或逐集创作。
  Future<void> _confirm({int episodes = 0}) async {
    if (_confirming || _saving) return;
    if (_createdWorkId > 0) {
      _openWorkspace(_createdWorkId);
      return;
    }
    if (_sessionId <= 0) {
      showAppToast(context, '缺少作品资料会话，请返回重新生成');
      return;
    }
    if (episodes > 0 && (episodes < 1 || episodes > 50)) {
      showAppToast(context, '一次生成集数请填写 1–50 的整数');
      return;
    }
    setState(() {
      _confirming = true;
      _confirmStep = '正在创建作品…';
    });
    var workId = 0;
    try {
      workId = await ref.read(blueprintRepositoryProvider).confirm(_sessionId);
      if (!mounted) return;
      setState(() => _createdWorkId = workId);
      ref.invalidate(myWorksPageProvider);
      ref.invalidate(authorWorkDetailProvider(workId));
      ref.invalidate(authorWorkCatalogProvider(workId));
      ref.invalidate(workBlueprintProvider(workId));

      if (episodes > 0) {
        setState(() => _confirmStep = '正在提交 $episodes 集生成任务…');
        try {
          final job = await ref
              .read(authorWorkRepositoryProvider)
              .kickoffGenJob(workId, episodes: episodes);
          ref.invalidate(welfareAssetProvider);
          if (mounted) {
            showAppToast(context, '已提交 ${job.total} 集，AI 正在后台逐集生成');
          }
        } on ApiException catch (e) {
          if (mounted) {
            showAppToast(
              context,
              '作品已创建，但一键生成未提交成功。${e.message}',
            );
          }
        } catch (_) {
          if (mounted) {
            showAppToast(context, '作品已创建，但一键生成未提交成功，请稍后重试');
          }
        }
      } else if (mounted) {
        showAppToast(context, '作品已创建，进入工作台创作第 1 章');
      }
      if (!mounted) return;
      _openWorkspace(workId);
    } on ApiException catch (e) {
      if (mounted) showAppToast(context, e.message);
      if (workId > 0 && mounted) _openWorkspace(workId);
    } catch (_) {
      if (mounted) showAppToast(context, '创建作品失败，请稍后重试');
      if (workId > 0 && mounted) _openWorkspace(workId);
    } finally {
      if (mounted) {
        setState(() {
          _confirming = false;
          _confirmStep = '正在创建作品…';
        });
      }
    }
  }

  void _confirmBatch() {
    final episodes = _batchEpisodes;
    if (episodes == null) {
      showAppToast(context, '一次生成集数请填写 1–50 的整数');
      return;
    }
    _confirm(episodes: episodes);
  }

  void _openWorkspace(int workId) {
    if (_leftToWorkspace) return;
    _leftToWorkspace = true;
    // 优先用列表页透传的标题，其次用资料会话里的书名（两者都没有时由工作台自己拉详情）。
    final title =
        widget.workTitle.isNotEmpty ? widget.workTitle : _sessionTitle;
    GoRouter.of(context).pushReplacement(RoutePath.workWorkspaceUrl(
      workId: workId,
      title: title.isEmpty ? null : title,
    ));
  }

  /// 资料页底部「完成」。
  ///
  /// 从资料确认页确认后进入作品、或从 AI 记录打开已建作品时，「完成」要落到
  /// 作品详情（工作台），不能只 pop 回上一个页面（从 AI 记录进来会回到 AI 记录）；
  /// 从工作台进入时直接返回，避免重复打开工作台。
  void _finish() {
    final workId = _workId;
    if (workId > 0 && !widget.fromWorkspace) {
      _openWorkspace(workId);
      return;
    }
    Navigator.of(context).maybePop();
  }

  /// 「全部」：底部弹出人物列表，点选后进入人物档案。
  Future<void> _openCharacterList(StoryBlueprint blueprint) async {
    if (blueprint.characters.isEmpty) return;
    final picked = await showModalBottomSheet<BlueprintCharacter>(
      context: context,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (sheetContext) => SafeArea(
        top: false,
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 16),
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(8, 4, 8, 10),
              child: Text('主要人物',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
            ),
            for (var index = 0; index < blueprint.characters.length; index++)
              ListTile(
                leading: CharacterAvatarChip(
                  name: blueprint.characters[index].name,
                  index: index,
                  gender: blueprint.characters[index].gender,
                  size: 40,
                  imageUrl: blueprint.characters[index].displayImageUrl,
                ),
                title: Text(blueprint.characters[index].name),
                subtitle: Text(
                  blueprint.characters[index].role.isEmpty
                      ? '身份待补充'
                      : blueprint.characters[index].role,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: const Icon(Icons.chevron_right, size: 18),
                onTap: () =>
                    Navigator.of(sheetContext).pop(blueprint.characters[index]),
              ),
          ],
        ),
      ),
    );
    if (picked == null || !mounted) return;
    _openCharacter(picked.key);
  }

  /// 人物档案：已建作品可编辑；确认前的待确认会话只读浏览（按原型 v2，
  /// 资料确认阶段就能点人物卡 / 关系图查看立绘、三视图与人物信息）。
  void _openCharacter(String key) {
    if (_workId > 0) {
      context.push(RoutePath.blueprintCharacterUrl(workId: _workId, key: key));
      return;
    }
    if (_sessionId > 0) {
      context.push(RoutePath.blueprintCharacterUrl(
        sessionId: _sessionId,
        key: key,
      ));
      return;
    }
    showAppToast(context, '缺少作品资料，请返回重新生成');
  }

  @override
  Widget build(BuildContext context) {
    final blueprint = _blueprint;
    final confirming = _isConfirmation && _createdWorkId == 0;
    final editable = !_saving;
    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        title: Text(confirming ? '资料确认' : '作品资料'),
        actions: [
          if (!confirming && _workId > 0)
            IconButton(
              tooltip: '人物档案',
              onPressed: blueprint == null || blueprint.characters.isEmpty
                  ? null
                  : () => _openCharacter(blueprint.characters.first.key),
              icon: const Icon(Icons.people_alt_outlined),
            ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error.isNotEmpty
              ? BlueprintErrorBody(message: _error, onRetry: _load)
              : blueprint == null
                  ? const Center(child: Text('暂无作品资料'))
                  : _buildContent(blueprint, editable: editable),
      bottomNavigationBar: _loading || blueprint == null || _error.isNotEmpty
          ? null
          : BlueprintBottomBar(
              // 作品创建成功、批量任务仍在提交时继续显示确认态，
              // 避免底部提前变成「完成」被点走而离开到上一个页面。
              confirming: confirming || _confirming,
              busy: _confirming,
              saving: _saving,
              busyLabel: _confirmStep,
              batchController: _batchCtrl,
              onConfirmBatch: _confirmBatch,
              onConfirmOnly: () => _confirm(),
              onDone: _finish,
            ),
    );
  }

  Widget _buildContent(
    StoryBlueprint blueprint, {
    required bool editable,
  }) {
    final detail = _workId > 0
        ? ref.watch(authorWorkCatalogProvider(_workId)).valueOrNull
        : null;
    final cover = detail?.work.cover ?? '';
    final title = detail?.work.title.isNotEmpty == true
        ? detail!.work.title
        : (_sessionTitle.isNotEmpty ? _sessionTitle : widget.workTitle);
    final characters = blueprint.characters;
    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 24),
      children: [
        BlueprintCoverCard(
          cover: cover,
          title: title,
          tagline: blueprint.storySummary,
          onEditCover: _workId > 0 ? _changeCover : null,
          onEditSummary: _workId > 0 ? _editCoverSummary : null,
          busy: _saving,
        ),
        BlueprintCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              BlueprintSectionHeader(
                title: '故事核心',
                onEdit: editable && _workId > 0 ? _editStoryCore : null,
                onRegenerate: _canRegenerate && _busySection.isEmpty
                    ? () => _askRegenerateInstruction('storyCore')
                    : null,
                busy: _busySection == 'storyCore',
              ),
              const SizedBox(height: 10),
              BlueprintStoryCoreBody(story: blueprint.storyCore),
            ],
          ),
        ),
        BlueprintCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              BlueprintSectionHeader(
                title: '世界与规则',
                onEdit: editable && _workId > 0 ? _editWorld : null,
                onRegenerate: _canRegenerate && _busySection.isEmpty
                    ? () => _askRegenerateInstruction('world')
                    : null,
                busy: _busySection == 'world',
              ),
              const SizedBox(height: 10),
              BlueprintWorldBody(world: blueprint.world),
            ],
          ),
        ),
        BlueprintCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              BlueprintSectionHeader(
                title: '主要人物 · ${characters.length} 位',
                actionLabel: characters.isEmpty ? null : '全部',
                onAction: characters.isEmpty
                    ? null
                    : () => _openCharacterList(blueprint),
                onRegenerate: _canRegenerate && _busySection.isEmpty
                    ? () => _askRegenerateInstruction('characters')
                    : null,
                busy: _busySection == 'characters',
              ),
              const SizedBox(height: 10),
              if (characters.isEmpty)
                const BlueprintEmptyHint('还没有整理出人物，可让 AI 重新整理主要人物，或手动添加。')
              else
                SizedBox(
                  height: 206,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: 2),
                    itemCount: characters.length,
                    separatorBuilder: (_, __) => const SizedBox(width: 10),
                    itemBuilder: (context, index) {
                      final character = characters[index];
                      return BlueprintPersonCard(
                        character: character,
                        index: index,
                        onTap: () => _openCharacter(character.key),
                      );
                    },
                  ),
                ),
              if (_workId > 0)
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed: _saving ? null : _addCharacter,
                    icon: const Icon(Icons.person_add_alt_1_outlined, size: 17),
                    label: const Text('添加人物'),
                    style: TextButton.styleFrom(
                      foregroundColor: AppColors.primary,
                      textStyle: const TextStyle(fontSize: 12.5),
                    ),
                  ),
                ),
            ],
          ),
        ),
        BlueprintCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              BlueprintSectionHeader(
                title: '人物关系',
                hint: '点人物看档案',
                onRegenerate: _canRegenerate && _busySection.isEmpty
                    ? () => _askRegenerateInstruction('relations')
                    : null,
                busy: _busySection == 'relations',
              ),
              const SizedBox(height: 10),
              RelationBoard(
                characters: [
                  for (var index = 0; index < characters.length; index++)
                    RelationCharacter(
                      key: characters[index].key,
                      name: characters[index].name,
                      gender: characters[index].gender,
                      index: index,
                      role: characters[index].role,
                      imageUrl: characters[index].displayImageUrl,
                    ),
                ],
                edges: [
                  for (final relation in blueprint.relations)
                    RelationEdge(
                      a: relation.a,
                      b: relation.b,
                      label: relation.label,
                      dash: relation.dash,
                    ),
                ],
                height: 280,
                onSelect: _openCharacter,
                emptyText: blueprint.characters.length < 2
                    ? '人物不足两位，暂无可视化的人物关系。'
                    : '暂无人物关系，可让 AI 重新整理人物关系后再查看。',
              ),
            ],
          ),
        ),
        BlueprintCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              BlueprintSectionHeader(
                title: '关键物品 · ${blueprint.items.length} 件',
                onRegenerate: _canRegenerate && _busySection.isEmpty
                    ? () => _askRegenerateInstruction('items')
                    : null,
                busy: _busySection == 'items',
              ),
              const SizedBox(height: 10),
              if (blueprint.items.isEmpty)
                const BlueprintEmptyHint('还没有整理出关键物品，可让 AI 重新整理，或手动添加。')
              else
                Column(
                  children: [
                    for (var index = 0; index < blueprint.items.length; index++)
                      BlueprintItemRow(
                        item: blueprint.items[index],
                        first: index == 0,
                        last: index == blueprint.items.length - 1,
                        onTap: () => _openItem(blueprint.items[index].key),
                      ),
                  ],
                ),
              if (_workId > 0)
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed: _saving ? null : _addItem,
                    icon: const Icon(Icons.inventory_2_outlined, size: 17),
                    label: const Text('添加物品'),
                    style: TextButton.styleFrom(
                      foregroundColor: AppColors.primary,
                      textStyle: const TextStyle(fontSize: 12.5),
                    ),
                  ),
                ),
            ],
          ),
        ),
        if (_isConfirmation && _createdWorkId == 0)
          const Padding(
            padding: EdgeInsets.fromLTRB(4, 4, 4, 0),
            child: Text(
              '确认后创建作品并写入创作台账，人物、物品与关系会成为每一章创作的共同上下文。',
              style: TextStyle(
                  fontSize: 11.5, height: 1.7, color: AppColors.text3),
            ),
          ),
      ],
    );
  }
}

/// 「让 AI 重新整理」输入弹窗。
///
/// 控制器跟随弹窗生命周期释放，避免退场动画期间 TextField 重建时访问已释放的控制器。
class _RegenerateInstructionDialog extends StatefulWidget {
  const _RegenerateInstructionDialog({required this.hintText});

  final String hintText;

  @override
  State<_RegenerateInstructionDialog> createState() =>
      _RegenerateInstructionDialogState();
}

class _RegenerateInstructionDialogState
    extends State<_RegenerateInstructionDialog> {
  final TextEditingController _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('让 AI 重新整理'),
      content: TextField(
        controller: _controller,
        maxLines: 3,
        maxLength: 200,
        decoration: InputDecoration(
          hintText: widget.hintText,
          counterText: '',
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(_controller.text),
          child: const Text('开始整理'),
        ),
      ],
    );
  }
}
