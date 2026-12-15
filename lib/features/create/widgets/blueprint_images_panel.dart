import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/config/app_config.dart';
import '../../../core/network/api_exception.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/app_toast.dart';
import '../data/blueprint_image_service.dart';
import '../data/blueprint_models.dart';
import '../data/blueprint_providers.dart';

/// 人物 / 物品「三视图」生图面板（移植 PC 资料弹窗的生图区）。
///
/// - 画风下拉（管理端画风组，默认=不选画风走默认模板组）；
/// - 串行生成 正 → 侧 → 背（正面图作参考图），逐张展示 生成中/完成/失败；
/// - 生成结果实时写回资料会话（PUT blueprint media），成功后回调 [onSaved] 刷新版图；
/// - 人物可从图库免费素材整组兜底（一组三张，不消耗额度）；
///
/// App 端不做「出图后判构图再重画」：那张已经扣过积分，构图靠提示词保证，
/// 个别视角不满意用「只重出」单张补，一张一张付。
class BlueprintImagesPanel extends ConsumerStatefulWidget {
  const BlueprintImagesPanel({
    super.key,
    required this.workId,
    required this.sessionId,
    required this.artStyle,
    this.character,
    this.item,
    this.onSaved,
  }) : assert(character != null || item != null, '必须指定人物或物品');

  final int workId;
  final int sessionId;

  /// 整体画风文案（取资料故事核心的叙事风格，渲染后追加到提示词末尾）。
  final String artStyle;
  final BlueprintCharacter? character;
  final BlueprintItem? item;

  /// 图片地址已保存到后端后的回调（父级 invalidate 刷新）。
  final VoidCallback? onSaved;

  @override
  ConsumerState<BlueprintImagesPanel> createState() =>
      _BlueprintImagesPanelState();
}

class _BlueprintImagesPanelState extends ConsumerState<BlueprintImagesPanel> {
  /// 当前有效地址（已存 + 本轮新生成），键 front/side/back。
  Map<String, String> _urls = {};

  /// 本轮真正扣费出图的视角，用于失败时判断还有多少成品需要保住。
  Map<String, String> _billed = {};
  bool get _hasBilled => _billed.isNotEmpty;

  /// 证件照地址：三视图完成后从正面图自动裁剪。
  String _portraitUrl = '';
  Map<String, ImageViewStatus> _status = {};
  bool _busy = false;
  bool _splitting = false;
  String? _error;
  int _styleId = 0;
  List<ImageStyleOption> _styles = const [];
  int? _resolvedSessionId;

  /// 生图要求输入框的内容：切换生图类型（整套 / 只出某视角）甚至换个人都原样留着，
  /// 只有离开本面板才丢，免得用户写完要求一点错按钮就白写。
  String _promptNotes = '';

  bool get _isCharacter => widget.character != null;

  List<({String key, String label, String viewCaption, String direction})>
      get _views => _isCharacter
          ? BlueprintImageService.characterViews
          : BlueprintImageService.itemViews;

  String get _entryKey =>
      _isCharacter ? widget.character!.key : widget.item!.key;

  String get _entryName =>
      _isCharacter ? widget.character!.name : widget.item!.name;

  @override
  void initState() {
    super.initState();
    _seed();
    _loadStyles();
  }

  @override
  void didUpdateWidget(covariant BlueprintImagesPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.character?.key != widget.character?.key ||
        oldWidget.item?.key != widget.item?.key) {
      _seed();
      _status = {};
      _error = null;
      _resolvedSessionId = null;
    }
  }

  void _seed() {
    if (_isCharacter) {
      _urls = Map<String, String>.from(widget.character!.threeViewUrls);
      _portraitUrl = widget.character!.portraitUrl;
    } else {
      _urls = Map<String, String>.from(widget.item!.threeViewUrls);
      final front = _urls['front'] ?? '';
      if (front.isEmpty && widget.item!.imageUrl.isNotEmpty) {
        // 旧数据只有单张 imageUrl：视作主视图兜底。
        _urls['front'] = widget.item!.imageUrl;
      }
    }
  }

  Future<void> _loadStyles() async {
    try {
      final styles = await ref.read(blueprintImageServiceProvider).listStyles();
      if (mounted) setState(() => _styles = styles);
    } catch (_) {
      // 画风列表拉不到不影响生图，走默认模板组。
    }
  }

  Future<int> _resolveSessionId() async {
    if (widget.sessionId > 0) return widget.sessionId;
    if (_resolvedSessionId != null) return _resolvedSessionId!;
    if (widget.workId <= 0) return 0;
    try {
      final session =
          await ref.read(workBlueprintSessionProvider(widget.workId).future);
      _resolvedSessionId = session?.sessionId ?? 0;
    } catch (_) {
      _resolvedSessionId = 0;
    }
    return _resolvedSessionId!;
  }

  // ================================================================
  // 动作
  // ================================================================

  /// 生图按钮统一入口：先弹提示词输入框，点「开始生图」才真正计费出图。
  Future<void> _openPrompt({List<String> only = const []}) async {
    if (_busy || _splitting) return;
    final result = await showImagePromptSheet(
      context,
      entryName: _entryName,
      views: _views,
      initialOnly: only,
      initialNotes: _promptNotes,
    );
    if (result == null) return;
    _promptNotes = result.notes;
    if (!result.start) return;
    await _generate(only: result.only, notes: result.notes);
  }

  Future<void> _generate({List<String>? only, String notes = ''}) async {
    if (_busy || _splitting) return;
    final service = ref.read(blueprintImageServiceProvider);
    final lockId = '${_isCharacter ? 'character' : 'item'}:$_entryKey';
    if (service.isViewsBusy(lockId)) {
      if (mounted) setState(() => _error = '该对象的三视图正在生成中，请等当前任务完成');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _status = {};
      _billed = {};
    });
    void onProgress(String viewKey, ImageViewStatus status) {
      if (mounted) setState(() => _status[viewKey] = status);
    }

    void onViewReady(String viewKey, String url) {
      _billed[viewKey] = url;
      if (mounted) setState(() => _urls[viewKey] = url);
    }

    final redrawsFront = only == null || only.contains('front');
    try {
      if (_isCharacter) {
        await service.generateCharacterViews(
          widget.character!,
          style: widget.artStyle,
          styleId: _styleId,
          notes: notes,
          only: only,
          onProgress: onProgress,
          onViewReady: onViewReady,
        );
      } else {
        await service.generateItemViews(
          widget.item!,
          style: widget.artStyle,
          styleId: _styleId,
          notes: notes,
          only: only,
          onProgress: onProgress,
          onViewReady: onViewReady,
        );
      }
      if (!mounted) return;
      setState(() => _busy = false);
      if (_isCharacter && redrawsFront) {
        await _cropPortrait(_urls['front'] ?? '');
      }
      await _persist();
    } on ApiException catch (e) {
      await _recoverPartial(e.message);
    } catch (_) {
      await _recoverPartial('生图失败，请稍后重试');
    }
  }

  /// 失败收尾：本轮已出图的视角照常入库并说明原因，避免提示「重新生成」让人重复付费。
  Future<void> _recoverPartial(String message) async {
    if (!mounted) return;
    setState(() => _busy = false);
    if (_hasBilled) {
      setState(() => _error = '$message（本轮已生成的视角已保留，不会重复扣费）');
      await _persist();
    } else {
      setState(() => _error = message);
    }
  }

  Future<void> _pickFromGallery() async {
    if (_busy || _splitting || !_isCharacter) return;
    final asset = await showGalleryAssetSheet(context);
    if (asset == null || !mounted) return;
    final urls = asset.threeViews;
    if (urls == null) {
      setState(() => _error = '该素材缺少完整的正/侧/背三张图，无法整组应用');
      return;
    }
    setState(() {
      _splitting = true;
      _error = null;
    });
    try {
      // 图库素材已按组分张存好：整组直接采用，不再本地拆图。
      if (!mounted) return;
      setState(() {
        _urls.addAll(urls);
        _splitting = false;
      });
      await _cropPortrait(urls['front'] ?? '');
      await _persist();
    } on ApiException catch (e) {
      if (mounted) {
        setState(() {
          _splitting = false;
          _error = e.message;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _splitting = false;
          _error = '图库素材应用失败，请稍后重试';
        });
      }
    }
  }

  /// 三视图完成后自动从正面图裁剪证件照；裁剪失败不阻断三视图保存。
  Future<void> _cropPortrait(String frontUrl) async {
    if (!_isCharacter || frontUrl.isEmpty) return;
    try {
      final url =
          await ref.read(blueprintImageServiceProvider).idPhotoFromFront(
                frontUrl,
                slug: _entryKey.isEmpty ? _entryName : _entryKey,
              );
      if (mounted) setState(() => _portraitUrl = url);
    } catch (_) {
      // 证件照兜底失败：头卡仍会回落正面三视图，不提示打断。
    }
  }

  /// 把图片地址合并写回资料会话，成功后通知父级刷新。
  Future<void> _persist() async {
    if (_entryKey.isEmpty) {
      if (mounted) showAppToast(context, '该条目缺少资料编号，无法保存生成图');
      return;
    }
    final sid = await _resolveSessionId();
    final service = ref.read(blueprintImageServiceProvider);
    try {
      if (_isCharacter) {
        if (sid > 0) {
          await service.saveCharacterMedia(
            sid,
            key: _entryKey,
            name: widget.character!.name,
            role: widget.character!.role,
            threeViewUrls: Map<String, String>.from(_urls),
            portraitUrl: _portraitUrl,
          );
        } else if (widget.workId > 0) {
          // 没有 AI 起稿会话的作品：后端以台账为准还原资料后合并图片
          await service.saveCharacterMediaForWork(
            widget.workId,
            key: _entryKey,
            name: widget.character!.name,
            role: widget.character!.role,
            threeViewUrls: Map<String, String>.from(_urls),
            portraitUrl: _portraitUrl,
          );
        } else {
          if (mounted) {
            setState(() => _error = '图片仅在本次打开期间显示，无法保存到资料');
          }
          return;
        }
      } else {
        if (sid > 0) {
          await service.saveItemMedia(
            sid,
            key: _entryKey,
            name: widget.item!.name,
            threeViewUrls: Map<String, String>.from(_urls),
          );
        } else if (widget.workId > 0) {
          await service.saveItemMediaForWork(
            widget.workId,
            key: _entryKey,
            name: widget.item!.name,
            threeViewUrls: Map<String, String>.from(_urls),
          );
        } else {
          if (mounted) {
            setState(() => _error = '图片仅在本次打开期间显示，无法保存到资料');
          }
          return;
        }
      }
      widget.onSaved?.call();
      if (mounted) showAppToast(context, '生成图已保存到作品资料');
    } on ApiException catch (e) {
      if (mounted) showAppToast(context, e.message);
    } catch (_) {
      if (mounted) showAppToast(context, '保存生成图失败，请稍后重试');
    }
  }

  // ================================================================
  // UI
  // ================================================================

  @override
  Widget build(BuildContext context) {
    final hasAny = _urls.values.any((url) => url.isNotEmpty);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (var i = 0; i < _views.length; i++) ...[
              if (i > 0) const SizedBox(width: 8),
              Expanded(
                  child: _ViewCell(
                view: _views[i],
                url: _urls[_views[i].key] ?? '',
                status: _busy ? _status[_views[i].key] : null,
                index: i,
                isCharacter: _isCharacter,
                entryName: _entryName,
              )),
            ],
          ],
        ),
        if (_error != null) ...[
          const SizedBox(height: 8),
          Text(
            _error!,
            style: const TextStyle(fontSize: 11.5, color: Color(0xFFB42318)),
          ),
        ],
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(child: _styleSelector()),
            const SizedBox(width: 8),
            if (_isCharacter)
              OutlinedButton.icon(
                onPressed: _busy || _splitting ? null : _pickFromGallery,
                icon: Icon(Icons.photo_library_outlined,
                    size: _splitting ? 14 : 16),
                label: Text(_splitting ? '应用中…' : '图库'),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(0, 34),
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  textStyle: const TextStyle(fontSize: 12),
                ),
              ),
            if (_isCharacter) const SizedBox(width: 8),
            FilledButton.icon(
              onPressed: _busy || _splitting ? null : () => _openPrompt(),
              icon: _busy
                  ? const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: Colors.white),
                    )
                  : const Icon(Icons.auto_awesome, size: 16),
              label: Text(hasAny ? '重新生成' : '生成三视图'),
              style: FilledButton.styleFrom(
                minimumSize: const Size(0, 34),
                padding: const EdgeInsets.symmetric(horizontal: 12),
                textStyle: const TextStyle(fontSize: 12),
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Text(
          _busy
              ? '三视图串行生成中（约 1-3 分钟），正面图会作为侧/背参考锁定同一角色。'
              : '先出正面，再以正面为参考出侧面、背面；每张消耗 50 积分，完成后自动裁剪证件照。'
                  '某个视角构图不满意，用「只重出」单张补，不必三张重画。',
          style: const TextStyle(
              fontSize: 10.5, height: 1.5, color: AppColors.text3),
        ),
        if (hasAny && !_busy && !_splitting) ...[
          const SizedBox(height: 6),
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              const Text('只重出',
                  style: TextStyle(fontSize: 11, color: AppColors.text3)),
              const SizedBox(width: 6),
              for (final view in _views)
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: OutlinedButton(
                    onPressed: _busy || _splitting
                        ? null
                        : () => _openPrompt(only: [view.key]),
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(0, 30),
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      textStyle: const TextStyle(fontSize: 12),
                    ),
                    child: Text(view.label),
                  ),
                ),
            ],
          ),
        ],
      ],
    );
  }

  Widget _styleSelector() {
    final valid =
        _styles.any((style) => style.styleId == _styleId) ? _styleId : 0;
    return Container(
      height: 34,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      decoration: BoxDecoration(
        border: Border.all(color: AppColors.divider),
        borderRadius: BorderRadius.circular(8),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<int>(
          value: valid,
          isExpanded: true,
          isDense: true,
          borderRadius: BorderRadius.circular(10),
          style: const TextStyle(fontSize: 12, color: AppColors.text2),
          items: [
            for (final option in [
              const ImageStyleOption(0, '画风：默认'),
              ..._styles,
            ])
              DropdownMenuItem(
                value: option.styleId,
                child: Text(
                  option.styleName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
          ],
          onChanged:
              _busy ? null : (value) => setState(() => _styleId = value ?? 0),
        ),
      ),
    );
  }
}

/// 生图前的提示词弹层（点「开始生图」才真正扣费出图）。
///
/// 弹层里的类型切换只改 `only`，输入框复用同一个 controller，
/// 所以从「整套三视图」切到「只出侧面」不会把用户刚写的要求清掉。
Future<({bool start, String notes, List<String>? only})?> showImagePromptSheet(
  BuildContext context, {
  required String entryName,
  required List<
          ({String key, String label, String viewCaption, String direction})>
      views,
  required List<String> initialOnly,
  required String initialNotes,
}) {
  final controller = TextEditingController(text: initialNotes);
  // 选中项与输入框都待在弹层作用域里：StatefulBuilder 重建只刷新 UI，选择不会退回初始值。
  var only = List<String>.from(initialOnly);
  return showModalBottomSheet<({bool start, String notes, List<String>? only})>(
    context: context,
    isScrollControlled: true,
    builder: (sheetContext) => StatefulBuilder(
      builder: (ctx, setSheetState) {
        final count = only.isEmpty ? views.length : only.length;
        void finish(bool start) => Navigator.of(sheetContext).pop((
              start: start,
              notes: controller.text.trim(),
              only: start && only.isNotEmpty ? only : null,
            ));
        return Padding(
          padding: EdgeInsets.fromLTRB(
              16, 14, 16, MediaQuery.of(ctx).viewInsets.bottom + 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('AI 生图要求',
                  style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: AppColors.text1)),
              const SizedBox(height: 2),
              Text('用于「$entryName」· 内容作为「补充要求」拼在画风与档案信息之后',
                  style:
                      const TextStyle(fontSize: 11.5, color: AppColors.text3)),
              const SizedBox(height: 10),
              const Text('生图类型',
                  style: TextStyle(fontSize: 11.5, color: AppColors.text3)),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                children: [
                  for (final option in [
                    (key: '', label: '整套三视图（${views.length} 张）'),
                    for (final view in views)
                      (key: view.key, label: '只出${view.label}'),
                  ])
                    ChoiceChip(
                      label: Text(option.label),
                      labelStyle: const TextStyle(fontSize: 12),
                      visualDensity: VisualDensity.compact,
                      selected: only.isEmpty
                          ? option.key.isEmpty
                          : only.contains(option.key),
                      onSelected: (_) => setSheetState(() {
                        only = option.key.isEmpty
                            ? <String>[]
                            : <String>[option.key];
                      }),
                    ),
                ],
              ),
              const SizedBox(height: 10),
              TextField(
                controller: controller,
                minLines: 5,
                maxLines: 8,
                maxLength: 500,
                textInputAction: TextInputAction.newline,
                decoration: const InputDecoration(
                  hintText: '写下这一次要的样子：服装与配色、发型、材质、气质，'
                      '必须出现或必须避开的细节…留空则按档案信息直接生成',
                  counterText: '',
                  alignLabelWithHint: true,
                ),
              ),
              const SizedBox(height: 6),
              Text('预计消耗：$count 张 × 50 = ${count * 50} 积分；证件照由正面图裁剪，不另耗积分。',
                  style:
                      const TextStyle(fontSize: 10.5, color: AppColors.text3)),
              const SizedBox(height: 10),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                      onPressed: () => finish(false), child: const Text('取消')),
                  const SizedBox(width: 8),
                  FilledButton.icon(
                    onPressed: () => finish(true),
                    icon: const Icon(Icons.auto_awesome, size: 16),
                    label: const Text('开始生图'),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    ),
  );
}

/// 单视角格子：有图显示图，无图显示占位；生成中/失败叠加状态。
class _ViewCell extends StatelessWidget {
  const _ViewCell({
    required this.view,
    required this.url,
    required this.status,
    required this.index,
    required this.isCharacter,
    required this.entryName,
  });

  final ({String key, String label, String viewCaption, String direction}) view;
  final String url;
  final ImageViewStatus? status;
  final int index;
  final bool isCharacter;
  final String entryName;

  @override
  Widget build(BuildContext context) {
    final resolved = url.isEmpty ? '' : AppConfig.resolveAssetUrl(url);
    return AspectRatio(
      aspectRatio: 3 / 4,
      child: Container(
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(9),
          gradient: const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFFF3F4F6), Color(0xFFE7E9EC)],
          ),
        ),
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (resolved.isNotEmpty)
              Image.network(
                resolved,
                // contain 完整展示全身三视图，避免 cover 裁掉头脚。
                fit: BoxFit.contain,
                errorBuilder: (_, __, ___) => _placeholder(),
                loadingBuilder: (context, child, progress) =>
                    progress == null ? child : _placeholder(),
              )
            else
              _placeholder(),
            if (status == ImageViewStatus.running)
              _overlay(
                child: const Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: Colors.white),
                    ),
                    SizedBox(height: 6),
                    Text('生成中',
                        style: TextStyle(fontSize: 10, color: Colors.white)),
                  ],
                ),
              )
            else if (status == ImageViewStatus.failed)
              _overlay(
                child: const Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.error_outline, color: Colors.white, size: 20),
                    SizedBox(height: 4),
                    Text('失败',
                        style: TextStyle(fontSize: 10, color: Colors.white)),
                  ],
                ),
              ),
            Positioned(
              left: 0,
              right: 0,
              bottom: 4,
              child: Text(
                view.label,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 10,
                  color: resolved.isEmpty ? AppColors.text3 : Colors.white,
                  shadows: resolved.isEmpty
                      ? null
                      : const [
                          Shadow(color: Color(0x66000000), blurRadius: 3),
                        ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _placeholder() {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            isCharacter ? Icons.person_outline : Icons.inventory_2_outlined,
            size: 26,
            color: AppColors.text3.withOpacity(0.55),
          ),
          const SizedBox(height: 4),
          Text(
            '${entryName.isEmpty ? '' : '$entryName · '}${view.label}待生成',
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 9.5, color: AppColors.text3),
          ),
        ],
      ),
    );
  }

  Widget _overlay({required Widget child}) {
    return Positioned.fill(
      child: ColoredBox(
        color: Colors.black.withOpacity(0.38),
        child: Center(child: child),
      ),
    );
  }
}

// ================================================================
// 图库免费素材选择弹层
// ================================================================

const List<({String value, String label})> kGalleryStyleFilters = [
  (value: '', label: '全部'),
  (value: '2d', label: '2D'),
  (value: '3d_anime', label: '3D动漫'),
  (value: 'photorealistic', label: '写实'),
  (value: 'semi_realistic', label: '半写实'),
];

/// 弹出图库素材选择（人物三视图一组三张），返回选中的素材组；取消返回 null。
Future<GalleryAsset?> showGalleryAssetSheet(BuildContext context) {
  return showModalBottomSheet<GalleryAsset>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.white,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
    ),
    builder: (_) => const _GallerySheet(),
  );
}

class _GallerySheet extends ConsumerStatefulWidget {
  const _GallerySheet();

  @override
  ConsumerState<_GallerySheet> createState() => _GallerySheetState();
}

class _GallerySheetState extends ConsumerState<_GallerySheet> {
  // 一屏一页：2 列 × 3 行 = 6 组，翻页比长列表滚动快，也不会一次拉回上百张图。
  static const int _pageSize = 6;

  final TextEditingController _keyword = TextEditingController();
  final ScrollController _scroll = ScrollController();
  String _style = '';
  List<GalleryAsset> _rows = const [];
  int _page = 1;
  int _total = 0;
  bool _loading = true;
  String? _error;
  GalleryAsset? _picked;

  int get _pageCount {
    if (_total <= 0) return 1;
    final pages = (_total + _pageSize - 1) ~/ _pageSize;
    return pages < 1 ? 1 : pages;
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _keyword.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _load({int page = 1}) async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final result =
          await ref.read(blueprintImageServiceProvider).galleryAssets(
                style: _style,
                keyword: _keyword.text,
                page: page,
                pageSize: _pageSize,
              );
      if (mounted) {
        setState(() {
          _rows = result.list;
          _total = result.total;
          _page = result.page;
          _picked = null;
        });
        // 换页后回到网格顶部，否则视口会停在上末页的滚动位置。
        if (_scroll.hasClients) _scroll.jumpTo(0);
      }
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (_) {
      if (mounted) setState(() => _error = '图库素材加载失败，请稍后重试');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  /// 侧/背小图：填满缩略位，加载失败显示占位图标。
  Widget _galleryThumb(String url) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(6),
      child: Image.network(
        AppConfig.resolveAssetUrl(url),
        fit: BoxFit.cover,
        errorBuilder: (_, __, ___) => Container(
          color: const Color(0xFFF3F4F6),
          child: const Center(
            child: Icon(Icons.broken_image_outlined,
                size: 14, color: AppColors.text3),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final maxHeight = MediaQuery.of(context).size.height * 0.82;
    return SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 14, 16, 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text('从图库选择三视图素材',
                        style: TextStyle(
                            fontSize: 15.5, fontWeight: FontWeight.w600)),
                  ),
                ],
              ),
            ),
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Row(
                children: [
                  Icon(Icons.info_outline, size: 13, color: AppColors.text3),
                  SizedBox(width: 5),
                  Expanded(
                    child: Text(
                      '免费素材：一组三张（正/侧/背）整组选用，自动裁剪证件照，不消耗 AI 额度',
                      style: TextStyle(fontSize: 11, color: AppColors.text3),
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _keyword,
                      textInputAction: TextInputAction.search,
                      onSubmitted: (_) => _load(page: 1),
                      style: const TextStyle(fontSize: 12.5),
                      decoration: InputDecoration(
                        hintText: '搜索素材名称',
                        hintStyle: const TextStyle(
                            fontSize: 12.5, color: AppColors.text3),
                        prefixIcon: const Icon(Icons.search, size: 18),
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 9),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(9),
                          borderSide:
                              const BorderSide(color: AppColors.divider),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                ],
              ),
            ),
            SizedBox(
              height: 30,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                children: [
                  for (final option in kGalleryStyleFilters)
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ChoiceChip(
                        label: Text(option.label),
                        labelStyle: TextStyle(
                          fontSize: 11.5,
                          color: _style == option.value
                              ? Colors.white
                              : AppColors.text2,
                        ),
                        selected: _style == option.value,
                        showCheckmark: false,
                        backgroundColor: Colors.white,
                        selectedColor: AppColors.text1,
                        side: const BorderSide(color: AppColors.divider),
                        onSelected: (_) {
                          setState(() => _style = option.value);
                          // 换筛选条件必须回第 1 页，否则可能停在上一次筛选的第 N 页看到空列表。
                          _load(page: 1);
                        },
                      ),
                    ),
                ],
              ),
            ),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : _error != null
                      ? Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(_error!,
                                  style: const TextStyle(
                                      fontSize: 12.5, color: AppColors.text2)),
                              const SizedBox(height: 10),
                              OutlinedButton(
                                  onPressed: _load, child: const Text('重试')),
                            ],
                          ),
                        )
                      : _rows.isEmpty
                          ? const Center(
                              child: Text('没有匹配的图库素材',
                                  style: TextStyle(
                                      fontSize: 12.5, color: AppColors.text3)),
                            )
                          : GridView.builder(
                              controller: _scroll,
                              padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
                              gridDelegate:
                                  const SliverGridDelegateWithFixedCrossAxisCount(
                                crossAxisCount: 2,
                                childAspectRatio: 0.62,
                                crossAxisSpacing: 10,
                                mainAxisSpacing: 10,
                              ),
                              itemCount: _rows.length,
                              itemBuilder: (context, index) {
                                final asset = _rows[index];
                                final selected = _picked?.id == asset.id;
                                return GestureDetector(
                                  onTap: () => setState(() => _picked = asset),
                                  child: Container(
                                    clipBehavior: Clip.antiAlias,
                                    decoration: BoxDecoration(
                                      borderRadius: BorderRadius.circular(9),
                                      border: Border.all(
                                        color: selected
                                            ? AppColors.text1
                                            : AppColors.divider,
                                        width: selected ? 2 : 1,
                                      ),
                                      color: const Color(0xFFF7F7F5),
                                    ),
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.stretch,
                                      children: [
                                        Expanded(
                                          child: Container(
                                            color: const Color(0xFFF3F4F6),
                                            padding: const EdgeInsets.all(6),
                                            child: Image.network(
                                              AppConfig.resolveAssetUrl(
                                                  asset.views['front'] ?? ''),
                                              // 正面大图完整展示（contain），全身可见不裁剪。
                                              fit: BoxFit.contain,
                                              errorBuilder: (_, __, ___) =>
                                                  const Center(
                                                child: Icon(
                                                    Icons.broken_image_outlined,
                                                    size: 18,
                                                    color: AppColors.text3),
                                              ),
                                            ),
                                          ),
                                        ),
                                        Padding(
                                          padding: const EdgeInsets.fromLTRB(
                                              4, 4, 4, 0),
                                          child: SizedBox(
                                            height: 52,
                                            child: Row(
                                              children: [
                                                Expanded(
                                                    child: _galleryThumb(
                                                        asset.views['side'] ??
                                                            '')),
                                                const SizedBox(width: 4),
                                                Expanded(
                                                    child: _galleryThumb(
                                                        asset.views['back'] ??
                                                            '')),
                                              ],
                                            ),
                                          ),
                                        ),
                                        Padding(
                                          padding: const EdgeInsets.fromLTRB(
                                              8, 5, 8, 7),
                                          child: Text(
                                            asset.name,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                                fontSize: 11.5,
                                                color: AppColors.text1),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                );
                              },
                            ),
            ),
            if (!_loading && _error == null && _pageCount > 1)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 2),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    TextButton.icon(
                      onPressed:
                          _page > 1 ? () => _load(page: _page - 1) : null,
                      icon: const Icon(Icons.chevron_left, size: 18),
                      label: const Text('上一页'),
                      style: TextButton.styleFrom(
                          minimumSize: const Size(0, 32),
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          visualDensity: VisualDensity.compact),
                    ),
                    Text(
                      '第 $_page / $_pageCount 页 · 共 $_total 组',
                      style: const TextStyle(
                          fontSize: 11.5, color: AppColors.text3),
                    ),
                    TextButton.icon(
                      onPressed: _page < _pageCount
                          ? () => _load(page: _page + 1)
                          : null,
                      icon: const Icon(Icons.chevron_right, size: 18),
                      label: const Text('下一页'),
                      style: TextButton.styleFrom(
                          minimumSize: const Size(0, 32),
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          visualDensity: VisualDensity.compact),
                    ),
                  ],
                ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 14),
              child: Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => Navigator.of(context).pop(),
                      style: OutlinedButton.styleFrom(
                          minimumSize: const Size(0, 42)),
                      child: const Text('取消'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton(
                      onPressed: _picked == null
                          ? null
                          : () => Navigator.of(context).pop(_picked),
                      style: FilledButton.styleFrom(
                          minimumSize: const Size(0, 42)),
                      child: Text(
                          _picked == null ? '选择一个素材' : '使用「${_picked!.name}」'),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
