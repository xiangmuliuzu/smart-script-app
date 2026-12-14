import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:dio/dio.dart';

import '../../../core/config/app_config.dart';
import '../../../core/constants/api_endpoints.dart';
import '../../../core/network/api_client.dart';
import '../../../core/network/api_exception.dart';
import 'blueprint_models.dart';

/// 三视图单张进度（供 UI 展示逐张状态）。
enum ImageViewStatus { running, done, failed }

typedef ImageViewProgress = void Function(String viewKey, ImageViewStatus status);

/// 出图即回调（viewKey, /profile 相对地址）：后续视角失败也不该丢掉已扣积分的成品。
typedef ImageViewReady = void Function(String viewKey, String url);

/// 三视图视角元数据（key/label/viewCaption/direction），人物与物品共用形状。
typedef ImageViewMeta = ({
  String key,
  String label,
  String viewCaption,
  String direction,
});

/// 可选画风（管理端维护，用户端只读）。
class ImageStyleOption {
  const ImageStyleOption(this.styleId, this.styleName);

  final int styleId;
  final String styleName;
}

/// 图库免费素材（人物三视图一组：front/side/back 三张独立图）。
class GalleryAsset {
  const GalleryAsset({
    required this.id,
    required this.name,
    required this.style,
    required this.views,
  });

  final int id;
  final String name;
  final String style;
  final Map<String, String> views;

  /// 三视图地址（仅保留三张齐全的组由后端保证）；缺正面时返回 null。
  Map<String, String>? get threeViews {
    final front = views['front'] ?? '';
    final side = views['side'] ?? '';
    final back = views['back'] ?? '';
    if (front.isEmpty || side.isEmpty || back.isEmpty) return null;
    return <String, String>{'front': front, 'side': side, 'back': back};
  }
}

/// 图库素材的一页结果：total 用于算页数，page/pageSize 回显本次请求的窗口。
class GalleryAssetPage {
  const GalleryAssetPage({
    required this.list,
    required this.total,
    required this.page,
    required this.pageSize,
  });

  final List<GalleryAsset> list;
  final int total;
  final int page;
  final int pageSize;

  int get pageCount {
    if (pageSize <= 0 || total <= 0) return 1;
    return (total + pageSize - 1) ~/ pageSize;
  }

  bool get hasPrev => page > 1;
  bool get hasNext => page < pageCount;
}

class _GeneratedImage {
  const _GeneratedImage({required this.url, required this.arkUrl});

  /// 转存后的永久相对地址（入库用）。
  final String url;

  /// 方舟直链（24h 失效，同轮生成续参考图用）。
  final String arkUrl;

  String get ref => arkUrl.isNotEmpty ? arkUrl : url;
}

/// 正面图扫描产物：人体上下缘（原图坐标）与躯干水平质心。
class _FigureBox {
  const _FigureBox(this.top, this.bottom, this.centerX);

  final int top;
  final int bottom;
  final int centerX;
}

/// App 端 AI 生图服务（移植 PC 端 utils/assetImage.js 管线）。
///
/// 链路与 PC 一致：先出正面，再以正面图为参考出侧面、背面，锁同一角色一致性；
/// 提示词模板走管理端「画风提示词组」（画风组优先、缺 key 回落默认组），
/// 模板缺失时回落本文件内置拼接文案。生成走后端 Ark 代理
/// `POST /content/ai/generate-image`，密钥不进客户端；代理已把成品转存 /profile，
/// 客户端只需把返回的相对地址写回资料（PUT blueprint media）。
///
/// PC 的「裁切检测自动重试」依赖浏览器 canvas，App 不做——构图不合格由用户在 UI 上手动重试。
class BlueprintImageService {
  BlueprintImageService(this._api);

  final ApiClient _api;

  /// 单次生图可能排队 + 出图较慢，接收超时放宽到 4 分钟。
  /// 后端等方舟最多 5 分钟，这里留 5.5 分钟：前端先断等于把已计费的成品丢掉重来。
  static const Duration _imageTimeout = Duration(minutes: 5, seconds: 30);

  /// 竖幅 3:4，给头顶与脚下留边距，避免方形画布把人物挤成半身。
  static const String _viewSize = '1728x2304';

  static const List<ImageViewMeta> characterViews = [
    (
      key: 'front',
      label: '正面',
      viewCaption: '正面（front view）',
      direction: '角色正面朝向镜头，五官与服装正面细节完整可见',
    ),
    (
      key: 'side',
      label: '侧面',
      viewCaption: '侧面（side view）',
      direction: '角色侧身 90 度站立，面朝画面左侧，侧脸轮廓、发型侧面轮廓与服装侧面完整可见',
    ),
    (
      key: 'back',
      label: '背面',
      viewCaption: '背面（back view）',
      direction: '角色背对镜头直立，发型后部、服装背面设计与随身物品背面完整可见',
    ),
  ];

  static const List<ImageViewMeta> itemViews = [
    (
      key: 'front',
      label: '主视',
      viewCaption: '主视图（front view）',
      direction: '道具正面朝向镜头，整体造型与正面设计细节完整可见',
    ),
    (
      key: 'side',
      label: '侧视',
      viewCaption: '侧视图（side view）',
      direction: '道具侧身摆放，侧面轮廓、厚度与侧面结构完整可见',
    ),
    (
      key: 'back',
      label: '背视',
      viewCaption: '背视图（back view）',
      direction: '道具背面朝向镜头，背部设计与扣件、接口等结构完整可见',
    ),
  ];

  // 构图硬要求放在提示词开头、收口确认放在结尾：模型对首尾最敏感，
  // 「镜头拉远 + 人物占比 70% + 上下各留 12%~18% 纯白」这类正面可执行描述，
  // 比中段一句「严禁裁切」有效得多，也让每张只花一次额度。
  static const String _frameBody =
      '【构图硬要求·最高优先级】竖幅 3:4 远景全身镜头（full shot / long shot），镜头后移把整个人物纳入画面：'
      '人物从头顶发丝到鞋底完整可见并居于画面中央，人物高度约占画面高度的 70%，头顶上方保留约 12% 的纯白空白，'
      '鞋底下方保留约 18% 的纯白空白，画面最上一行与最下一行都是纯白背景。';

  static const String _frameBodyRef =
      '【构图硬要求·最高优先级】竖幅 3:4 远景全身镜头（full shot / long shot），机位与景别保持与参考图一致或更远（只换视角，镜头不推近）：'
      '人物从头顶发丝到鞋底完整可见并居于画面中央，人物高度约占画面高度的 70%，头顶上方保留约 12% 的纯白空白，'
      '鞋底下方保留约 18% 的纯白空白，画面最上一行与最下一行都是纯白背景。';

  static const String _frameItem =
      '【构图硬要求·最高优先级】产品级全景镜头：道具完整轮廓全部入画并居于画面中央，画面四周保留约 15% 的纯色空白边距，'
      '任何部件都不得贴近或超出画面边缘，画面最上一行与最下一行都是纯色背景。';

  static const String _checkBody =
      '最终构图确认：头顶上方与鞋底下方均为连续纯白空白，人物完整、居中，没有被画面任何一条边缘切断。';

  static const String _checkItem =
      '最终构图确认：道具完整居中，四周纯色空白边距清晰，没有任何部件被画面边缘切断。';

  static const String _viewNegative =
      '半身像, 大腿以上, 膝盖以上, 特写, 近景, 中景, 镜头过近, 人物过大充满画面, 身体被画面边缘裁切, '
      '身体触及画面边缘, 脚部贴住画面底边, 头顶贴住画面顶边, 缺少脚部, 缺少头顶, 脚下长投影触及画面边缘, '
      '构图过紧, 多视角拼图, 文字, 标注, 水印, 有色背景';

  static const String _itemNegative =
      '多个不同道具, 多个不同角度, 多视角拼图, 被画面边缘裁切, 道具触及画面边缘, 道具充满画面, 局部特写, 镜头过近, '
      '文字, 标注, 水印, 手持的人, 复杂背景, 照片写实噪点';

  static const String _coverNegative =
      '任何文字, 标题, 字母, 数字, 排版, 水印, logo, 立体书模型, 书脊, 手持的书, 模糊, 低分辨率';

  static final RegExp _placeholder = RegExp(r'\{\{\s*(\w+)\s*\}\}');
  static final RegExp _bareLabelSegment = RegExp(r'^[^：:]*[：:]\s*$');
  static final RegExp _segments = RegExp(r'[^。；;]*[。；;]?');
  static final RegExp _sizeError =
      RegExp(r'size|resolution|分辨率|参数|support|invalid', caseSensitive: false);

  /// 模板分桶缓存：styleId=0 为全局默认组；取词失败不打断生图，全走内置回落。
  final Map<int, Map<String, String>> _buckets = {};
  final Map<int, Future<void>> _loading = {};

  // ================================================================
  // 只读目录：画风列表 / 图库素材
  // ================================================================

  /// 可选画风列表（未配置或全部停用时为空，UI 只保留「默认」）。
  Future<List<ImageStyleOption>> listStyles() async {
    final rows = await _api.get<List<Map<String, dynamic>>>(
      ApiEndpoints.aiImageStyles,
      parser: _listParser,
    );
    return [
      for (final row in rows ?? const <Map<String, dynamic>>[])
        if (row['styleId'] != null)
          ImageStyleOption(
            (row['styleId'] as num).toInt(),
            '${row['styleName'] ?? ''}',
          ),
    ];
  }

  /// 图库免费素材（人物三视图一组三张，不产生 AI 调用）。
  Future<GalleryAssetPage> galleryAssets({
    String? style,
    String? keyword,
    int page = 1,
    int pageSize = 20,
  }) async {
    final payload = await _api.get<dynamic>(
      ApiEndpoints.aiGalleryAssets,
      query: <String, dynamic>{
        if (style != null && style.isNotEmpty) 'style': style,
        if (keyword != null && keyword.trim().isNotEmpty) 'keyword': keyword.trim(),
        'page': page,
        'pageSize': pageSize,
      },
      parser: (raw) => raw,
    );
    // 新接口下发 {total, list}，旧包直接把数组放在 data：两种都认，翻页不被后端发布顺序卡住。
    final rows = payload is List
        ? payload
        : (payload is Map ? (payload['list'] as List? ?? const []) : const []);
    final list = <GalleryAsset>[
      for (final row in rows.whereType<Map>())
        GalleryAsset(
          id: row['id'] is num
              ? (row['id'] as num).toInt()
              : int.tryParse('${row['id']}') ?? 0,
          name: '${row['name'] ?? ''}',
          style: '${row['style'] ?? ''}',
          views: <String, String>{
            for (final entry in (row['views'] as Map? ?? const {}).entries)
              '${entry.key}': '${entry.value ?? ''}',
          },
        ),
    ];
    final total = payload is Map
        ? (int.tryParse('${payload['total']}') ?? list.length)
        : list.length;
    return GalleryAssetPage(
      list: list,
      total: total < list.length ? list.length : total,
      page: page,
      pageSize: pageSize,
    );
  }

  // ================================================================
  // 提示词模板（画风组 → 默认组 → 内置回落）
  // ================================================================

  /// 预热某个画风组的模板（默认组总会一并拉取）。失败静默，生图走内置文案。
  Future<void> ensureTemplates([int styleId = 0]) async {
    final tasks = <Future<void>>[_ensureBucket(0)];
    if (styleId > 0) tasks.add(_ensureBucket(styleId));
    await Future.wait(tasks);
  }

  Future<void> _ensureBucket(int styleId) {
    final cached = _loading[styleId];
    if (cached != null) return cached;
    final task = () async {
      final bucket = <String, String>{};
      try {
        final rows = await _api.get<List<Map<String, dynamic>>>(
          ApiEndpoints.aiImagePrompts(styleId > 0 ? styleId : null),
          parser: _listParser,
        );
        for (final row in rows ?? const <Map<String, dynamic>>[]) {
          final key = '${row['promptKey'] ?? ''}';
          if (key.isNotEmpty) bucket[key] = '${row['content'] ?? ''}';
        }
      } catch (_) {
        // 取词失败不打断生图，下面全走内置默认。
      }
      _buckets[styleId] = bucket;
    }();
    _loading[styleId] = task;
    return task;
  }

  String _templateOf(String key, [int styleId = 0]) {
    final styleBucket = styleId > 0 ? _buckets[styleId] : null;
    final styled = styleBucket == null ? null : styleBucket[key];
    final defaultBucket = _buckets[0];
    final text = (styled != null && styled.trim().isNotEmpty)
        ? styled
        : (defaultBucket == null ? '' : defaultBucket[key] ?? '');
    return text.trim().isEmpty ? '' : text;
  }

  /// 渲染 {{name}} 占位符：正文行全部保留，只删掉因空值只剩标签（如「补充要求：」）的句子片段，
  /// 画风与补充要求由 [_withTail] 统一追加到末尾。
  String _renderTemplate(String text, Map<String, String> vars) {
    final filled = text.replaceAllMapped(_placeholder, (match) {
      final name = match.group(1)!;
      final value = vars[name];
      return value == null ? match.group(0)! : value.trim();
    });
    return filled
        .split('\n')
        .map(_dropBareLabels)
        .where((line) => line.trim().isNotEmpty)
        .join('\n');
  }

  String _dropBareLabels(String line) {
    final out = StringBuffer();
    for (final match in _segments.allMatches(line)) {
      final part = match.group(0)!;
      if (part.trim().isEmpty || !_bareLabelSegment.hasMatch(part.trim())) {
        out.write(part);
      }
    }
    return out.toString();
  }

  /// 画风与补充要求固定追加到提示词末尾；模板里若已写过同名标签则不重复追加。
  String _withTail(String text, String style, String notes) {
    final lines = <String>[text];
    if (style.trim().isNotEmpty && !text.contains('整体画风')) {
      lines.add('整体画风：${style.trim()}');
    }
    if (notes.trim().isNotEmpty && !text.contains('补充要求')) {
      lines.add('补充要求：${notes.trim()}');
    }
    return lines.where((line) => line.trim().isNotEmpty).join('\n');
  }

  /// 档案里的「生图备注」与调用方传入的补充说明合成末尾的「补充要求」。
  /// 备注写在画风与人物信息之后；两处内容重复时只留一次。
  String _mergeNotes(Iterable<String> parts) {
    final kept = <String>[];
    for (final part in parts) {
      final text = part.trim();
      if (text.isNotEmpty && !kept.contains(text)) kept.add(text);
    }
    return kept.join('；');
  }

  Map<String, String> _characterVars(
    BlueprintCharacter character,
    ({String key, String label, String viewCaption, String direction}) view,
    String style,
    String notes,
  ) {
    final identity = [character.age, character.gender]
        .where((v) => v.trim().isNotEmpty)
        .join('/');
    return <String, String>{
      'name': character.name.trim().isEmpty ? '未命名角色' : character.name.trim(),
      'meta': '${identity.isEmpty ? '' : '（$identity）'}'
          '${character.role.trim().isEmpty ? '' : '，身份：${character.role.trim()}'}',
      'appearance': character.appearance.trim().isEmpty
          ? '按名字与身份做合理、克制的现代角色设计'
          : character.appearance.trim(),
      'viewCaption': view.viewCaption,
      'direction': view.direction,
      'style': style,
      'note': character.note.trim(),
      'notes': notes,
    };
  }

  Map<String, String> _itemVars(
    BlueprintItem item,
    ({String key, String label, String viewCaption, String direction}) view,
    String style,
    String notes,
  ) {
    final desc = item.desc.trim().isNotEmpty
        ? item.desc.trim()
        : (item.state.trim().isNotEmpty
            ? item.state.trim()
            : '按名字与用途做合理、克制的道具设计');
    return <String, String>{
      'name': item.name.trim().isEmpty ? '未命名道具' : item.name.trim(),
      'desc': desc,
      'state': item.state.trim(),
      'viewCaption': view.viewCaption,
      'direction': view.direction,
      'style': style,
      'note': item.note.trim(),
      'notes': notes,
    };
  }

  /// 人物单视角提示词：front 无参考图，侧/背必须附正面参考图。
  String characterViewPrompt(
    BlueprintCharacter character,
    String viewKey, {
    String style = '',
    String notes = '',
    int styleId = 0,
  }) {
    final view = characterViews.firstWhere(
      (v) => v.key == viewKey,
      orElse: () => throw ApiException('未知视角：$viewKey'),
    );
    final remote = _templateOf(
        viewKey == 'front' ? 'ai.image.character_front' : 'ai.image.character_ref', styleId);
    final tail = _mergeNotes([notes, character.note]);
    if (remote.isNotEmpty) {
      final rendered = _renderTemplate(remote, _characterVars(character, view, style, tail));
      if (rendered.trim().isNotEmpty) return _withTail(rendered, style, tail);
    }
    final identity = [character.age, character.gender]
        .where((v) => v.trim().isNotEmpty)
        .join('/');
    final withRef = viewKey != 'front';
    return [
      '${withRef ? _frameBodyRef : _frameBody}角色设定图（character sheet）：竖幅全身立绘（full-body turnaround），画面中必须有且仅有该角色从头到脚的完整身体——${view.viewCaption}。',
      '角色：${character.name.trim().isEmpty ? '未命名角色' : character.name.trim()}'
          '${identity.isEmpty ? '' : '（$identity）'}'
          '${character.role.trim().isEmpty ? '' : '，身份：${character.role.trim()}'}',
      '外观设定：${character.appearance.trim().isEmpty ? '按名字与身份做合理、克制的现代角色设计' : character.appearance.trim()}',
      '视角要求：${view.direction}；双臂自然下垂，自然站立。',
      '构图（最高优先级）：竖幅全身像，角色必须从头到脚完整入画——头顶发丝与双脚（含鞋子）都要清晰可见，并在头顶上方与鞋底下方各保留约 12%~18% 的纯白空白；严禁大腿以上、膝盖以上的半身取景，严禁裁切头部、脚部或任何身体部位。',
      withRef
          ? '一致性：本图与参考图必须是完全同一个人——脸型五官、发型发色、服装款式与配色、体型比例、随身物品严格一致，只是把同一个身体换到该视角，不得换装、不得改发型、不得增删任何设计元素。'
          : '一致性：全身按真实人体比例设计，服装形态单一且确定，作为后续侧面、背面视角的定稿基准。',
      '硬性约束：整张画布只出现这一个角色的这一个视角；不得并排画多个视角、不得重复出现同一角色、不得有镜面分身或背景人物。',
      '画面：纯白无缝背景，均匀影棚光，无明显投影；角色设定稿风格，线条干净，服装与材质细节清晰。',
      '不要：只画大腿以上或膝盖以上的半身像、裁切掉脚部或头顶、任何文字与标注、水印、多余人物、镜面分身、同图多视角拼图、背景道具、畸形的手指。',
      _checkBody,
      if (style.trim().isNotEmpty) '整体画风：$style',
      if (tail.trim().isNotEmpty) '补充要求：$tail',
    ].join('\n');
  }

  /// 物品单视角提示词：front 无参考图，侧/背必须附主视图参考图锁同款。
  String itemViewPrompt(
    BlueprintItem item,
    String viewKey, {
    String style = '',
    String notes = '',
    int styleId = 0,
  }) {
    final view = itemViews.firstWhere(
      (v) => v.key == viewKey,
      orElse: () => throw ApiException('未知视角：$viewKey'),
    );
    final remote = _templateOf(
        viewKey == 'front' ? 'ai.image.item_front' : 'ai.image.item_ref', styleId);
    final tail = _mergeNotes([notes, item.note]);
    if (remote.isNotEmpty) {
      final rendered = _renderTemplate(remote, _itemVars(item, view, style, tail));
      if (rendered.trim().isNotEmpty) return _withTail(rendered, style, tail);
    }
    final withRef = viewKey != 'front';
    return [
      '$_frameItem道具设定图（prop sheet）：画面中只有这一个道具的这一个角度——${view.viewCaption}，不得并排画多个角度。',
      '道具：${item.name.trim().isEmpty ? '未命名道具' : item.name.trim()}',
      '外观描述：${item.desc.trim().isNotEmpty ? item.desc.trim() : (item.state.trim().isNotEmpty ? item.state.trim() : '按名字与用途做合理、克制的道具设计')}',
      if (item.state.trim().isNotEmpty) '剧情状态（仅影响磨损与氛围，不改变款式）：${item.state.trim()}',
      '视角要求：${view.direction}。',
      '构图（最高优先级）：道具的完整轮廓必须全部入画，四周留出明显空白边距，任何部件都不得被画面边缘裁切。',
      withRef
          ? '一致性：本图与参考图必须是完全同一个道具——尺寸比例、材质、颜色、磨损、工艺细节严格一致，只是把同一个物体换到该角度，不得增删任何部件或改配色。'
          : '一致性：造型、材质与配色以本图为准并单一确定，作为后续侧视、背视角度的定稿基准。',
      '画面：纯色中性背景（浅灰或白），均匀产品级打光，边缘清晰；道具设定稿风格，线条干净，材质细节清晰。',
      '不要：被裁切局部的道具、画面中出现第二个物体、文字与标注、水印、手持的人、复杂场景背景。',
      _checkItem,
      if (style.trim().isNotEmpty) '整体画风：$style',
      if (tail.trim().isNotEmpty) '补充要求：$tail',
    ].join('\n');
  }

  /// 作品封面提示词：竖幅 3:4 书籍封面插画，主题取书名/简介/题材。
  String coverPrompt({
    required String title,
    String summary = '',
    String genre = '',
    String style = '',
    String notes = '',
  }) {
    final remote = _templateOf('ai.image.cover');
    if (remote.isNotEmpty) {
      final rendered = _renderTemplate(remote, <String, String>{
        'title': title.trim().isEmpty ? '未命名作品' : title.trim(),
        'summary': summary.trim(),
        'genre': genre.trim(),
        'style': style.trim(),
        'notes': notes.trim(),
      });
      if (rendered.trim().isNotEmpty) return _withTail(rendered, style, notes);
    }
    return [
      '书籍封面插画（book cover illustration）：竖幅 3:4 构图，画面留有上方与下方的呼吸空间，适合叠加书名排版。',
      '书名：${title.trim().isEmpty ? '未命名作品' : title.trim()}',
      if (summary.trim().isNotEmpty) '故事简介：${summary.trim()}',
      if (genre.trim().isNotEmpty) '题材：${genre.trim()}',
      '内容：以故事的氛围、时代与核心意象为主视觉，构图有电影海报级的视觉焦点。',
      '画面：精致插画风，色彩统一，光影有层次；封面成品质感，边缘干净。',
      if (style.trim().isNotEmpty) '整体画风：$style',
      if (notes.trim().isNotEmpty) '补充要求：$notes',
    ].join('\n');
  }

  // ================================================================
  // 生成管线
  // ================================================================

  /// 人物三视图：正面 → 侧面/背面（各带正面参考图）。
  /// 返回本次生成的 {front, side, back} /profile 相对地址；串行生成，逐张回调进度。
  /// [only] 只重出指定视角（其余沿用已入库的正面图当参考），不必为一张构图重付三张钱。
  /// 每张出图立刻经 [onViewReady] 交出，后续视角失败也不影响已扣积分的成品入库。
  Future<Map<String, String>> generateCharacterViews(
    BlueprintCharacter character, {
    String style = '',
    String notes = '',
    int styleId = 0,
    List<String>? only,
    ImageViewProgress? onProgress,
    ImageViewReady? onViewReady,
  }) async {
    await ensureTemplates(styleId);
    return _runViews(
      views: characterViews,
      lockId: 'character:${character.key}',
      existing: character.threeViewUrls,
      only: only,
      negative: _negativeOf('ai.image.character_negative', _viewNegative, styleId),
      promptFor: (String view) => characterViewPrompt(character, view,
          style: style, notes: notes, styleId: styleId),
      onProgress: onProgress,
      onViewReady: onViewReady,
      needFrontHint: '还没有正面三视图，无法只重出其他视角，请先生成完整三视图',
    );
  }

  /// 物品三视图：主视 → 侧视/背视（各带主视图参考图），链路与人物一致。
  Future<Map<String, String>> generateItemViews(
    BlueprintItem item, {
    String style = '',
    String notes = '',
    int styleId = 0,
    List<String>? only,
    ImageViewProgress? onProgress,
    ImageViewReady? onViewReady,
  }) async {
    await ensureTemplates(styleId);
    return _runViews(
      views: itemViews,
      lockId: 'item:${item.key}',
      existing: item.threeViewUrls,
      only: only,
      negative: _negativeOf('ai.image.item_negative', _itemNegative, styleId),
      promptFor: (String view) => itemViewPrompt(item, view,
          style: style, notes: notes, styleId: styleId),
      onProgress: onProgress,
      onViewReady: onViewReady,
      needFrontHint: '还没有主视图，无法只重出其他角度，请先生成完整三视图',
    );
  }

  String _negativeOf(String key, String fallback, [int styleId = 0]) {
    final template = _templateOf(key, styleId);
    return template.isEmpty ? fallback : template;
  }

  /// 三视图共用链路：按视角顺序串行，每张一次计费，绝不做出图后判构图再重画。
  Future<Map<String, String>> _runViews({
    required List<ImageViewMeta> views,
    required String lockId,
    required Map<String, String> existing,
    required List<String>? only,
    required String negative,
    required String Function(String viewKey) promptFor,
    required String needFrontHint,
    ImageViewProgress? onProgress,
    ImageViewReady? onViewReady,
  }) async {
    if (_busyViews.containsKey(lockId)) {
      throw ApiException('该对象的三视图正在生成中，请等当前任务完成');
    }
    final targets = only == null
        ? views
        : views.where((view) => only.contains(view.key)).toList();
    final redrawsFront = targets.any((view) => view.key == 'front');
    String ref = redrawsFront ? '' : (existing['front'] ?? '');
    final urls = <String, String>{};
    _busyViews[lockId] = true;
    try {
      if (!redrawsFront && ref.isEmpty && targets.any((view) => view.key != 'front')) {
        throw ApiException(needFrontHint);
      }
      for (final view in targets) {
        onProgress?.call(view.key, ImageViewStatus.running);
        try {
          final shot = await _generate(
            prompt: promptFor(view.key),
            refs: ref.isEmpty ? const [] : [ref],
            negative: negative,
          );
          if (view.key == 'front') ref = shot.ref;
          urls[view.key] = shot.url;
          onViewReady?.call(view.key, shot.url);
          onProgress?.call(view.key, ImageViewStatus.done);
        } catch (e) {
          onProgress?.call(view.key, ImageViewStatus.failed);
          rethrow;
        }
      }
      return urls;
    } finally {
      _busyViews.remove(lockId);
    }
  }

  /// 正在生成三视图的对象（character:key / item:key），入口不止一处时用它挡住重复计费。
  final Map<String, bool> _busyViews = {};

  bool isViewsBusy(String lockId) => _busyViews.containsKey(lockId);

  /// 作品封面生成，返回转存后的 /profile 相对地址（由调用方写作品基本信息）。
  Future<String> generateCover({
    required String title,
    String summary = '',
    String genre = '',
    String style = '',
    String notes = '',
  }) async {
    await ensureTemplates();
    final negative = () {
      final t = _templateOf('ai.image.cover_negative');
      return t.isEmpty ? _coverNegative : t;
    }();
    final shot = await _generate(
      prompt: coverPrompt(
          title: title,
          summary: summary,
          genre: genre,
          style: style,
          notes: notes),
      negative: negative,
    );
    return shot.url;
  }

  /// 单张生成：竖幅尺寸不被渠道支持时回落 2K，不让构图要求拖垮整次生成。
  Future<_GeneratedImage> _generate({
    required String prompt,
    List<String> refs = const [],
    String negative = '',
  }) async {
    Future<_GeneratedImage> call(String size) async {
      final data = await _api.post<Map<String, dynamic>>(
        ApiEndpoints.aiGenerateImage,
        data: <String, dynamic>{
          'prompt': prompt,
          'size': size,
          if (refs.isNotEmpty) 'refs': refs,
          if (negative.isNotEmpty) 'negativePrompt': negative,
        },
        receiveTimeout: _imageTimeout,
        parser: _mapParser,
      );
      final url = data?['url'] as String? ?? '';
      if (url.isEmpty) throw ApiException('生图服务未返回图片地址，请重试');
      return _GeneratedImage(url: url, arkUrl: data?['arkUrl'] as String? ?? '');
    }

    try {
      return await call(_viewSize);
    } on ApiException catch (e) {
      if (_sizeError.hasMatch(e.message)) return await call('2K');
      rethrow;
    }
  }

  Future<String> _uploadBytes(Uint8List bytes, String filename) async {
    final formData = FormData.fromMap(<String, dynamic>{
      'file': MultipartFile.fromBytes(bytes, filename: filename),
      'type': 'cover',
    });
    final data = await _api.upload<Map<String, dynamic>>(
      ApiEndpoints.contentUpload,
      formData: formData,
      parser: _mapParser,
    );
    final url = data?['url'] as String?;
    if (url == null || url.isEmpty) throw ApiException('图片转存服务器失败');
    return url;
  }

  // ================================================================
  // 证件照：从三视图正面图本地裁剪（3:4 人像区，不消耗生图额度）
  // ================================================================

  /// 证件照不走 AI 生成：按纯白背景扫描定位头顶与躯干，取人体上缘约 46%（头+肩+胸），
  /// 横向按躯干质心居中裁 3:4，转存后返回 /profile 相对地址。与 PC cropToIdPhoto 同逻辑。
  Future<String> idPhotoFromFront(String frontUrl, {String slug = 'character'}) async {
    if (frontUrl.isEmpty) throw ApiException('请先生成人物三视图，再裁剪证件照');
    final img = await _decodeImage(frontUrl);
    try {
      final width = img.width;
      final height = img.height;
      if (width < 90 || height < 60) throw ApiException('正面图尺寸不可读');
      final box = await _figureBox(img, width, height);
      final top = (box.top - (height * 0.02).round()).clamp(0, height - 1);
      final chest = (box.top + ((box.bottom - box.top) * 0.46).round()).clamp(top + 1, height);
      final cropH = chest - top;
      final cropW = ((cropH * 3) ~/ 4).clamp(1, width);
      final left = (box.centerX - cropW ~/ 2).clamp(0, width - cropW);
      final recorder = ui.PictureRecorder();
      final canvas = ui.Canvas(recorder);
      canvas.drawImageRect(
        img,
        ui.Rect.fromLTWH(left.toDouble(), top.toDouble(), cropW.toDouble(), cropH.toDouble()),
        ui.Rect.fromLTWH(0, 0, cropW.toDouble(), cropH.toDouble()),
        ui.Paint(),
      );
      final picture = recorder.endRecording();
      final part = await picture.toImage(cropW, cropH);
      final data = await part.toByteData(format: ui.ImageByteFormat.png);
      part.dispose();
      picture.dispose();
      if (data == null) throw ApiException('证件照裁剪失败');
      return _uploadBytes(data.buffer.asUint8List(), '$slug-idphoto.png');
    } finally {
      img.dispose();
    }
  }

  Future<ui.Image> _decodeImage(String url) async {
    final resolved = AppConfig.resolveAssetUrl(url);
    if (resolved.isEmpty) throw ApiException('图片地址为空');
    final resp = await _api.dio.get<Uint8List>(
      resolved,
      options: Options(responseType: ResponseType.bytes),
    );
    final bytes = resp.data;
    if (bytes == null || bytes.isEmpty) throw ApiException('读取图片失败');
    final codec = await ui.instantiateImageCodec(bytes);
    final frame = await codec.getNextFrame();
    return frame.image;
  }

  /// 在 200px 宽缩略图上按非白像素（阈值同 PC）找人体上下缘与躯干水平质心。
  Future<_FigureBox> _figureBox(ui.Image img, int width, int height) async {
    const sw = 200;
    final sh = (sw * height / width).round().clamp(1, 4096);
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder);
    canvas.drawImageRect(
      img,
      ui.Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
      ui.Rect.fromLTWH(0, 0, sw.toDouble(), sh.toDouble()),
      ui.Paint(),
    );
    final picture = recorder.endRecording();
    final thumb = await picture.toImage(sw, sh);
    final data = await thumb.toByteData(format: ui.ImageByteFormat.rawRgba);
    thumb.dispose();
    picture.dispose();
    if (data == null) return _FigureBox(0, sh - 1, width ~/ 2);
    final px = data.buffer.asUint8List();
    bool solid(int x, int y) {
      final i = (y * sw + x) * 4;
      return px[i] < 232 || px[i + 1] < 232 || px[i + 2] < 232;
    }

    double rowRatio(int y) {
      var n = 0;
      for (var x = 0; x < sw; x++) {
        if (solid(x, y)) n++;
      }
      return n / sw;
    }

    var top = 0;
    var bottom = sh - 1;
    while (top < sh - 1 && rowRatio(top) < 0.02) {
      top++;
    }
    while (bottom > top && rowRatio(bottom) < 0.02) {
      bottom--;
    }
    final mid = (top + ((bottom - top) * 0.34).round()).clamp(0, sh - 1);
    var leftEdge = -1;
    var rightEdge = -1;
    for (var y = mid; y < (mid + 3).clamp(0, sh); y++) {
      for (var x = 0; x < sw; x++) {
        if (solid(x, y)) {
          leftEdge = leftEdge < 0 ? x : (x < leftEdge ? x : leftEdge);
          break;
        }
      }
      for (var x = sw - 1; x >= 0; x--) {
        if (solid(x, y)) {
          if (x > rightEdge) rightEdge = x;
          break;
        }
      }
    }
    final centerX = leftEdge >= 0 && rightEdge > leftEdge
        ? (((leftEdge + rightEdge) / 2) * (width / sw)).round()
        : width ~/ 2;
    return _FigureBox(
      (top * (height / sh)).round(),
      (bottom * (height / sh)).round(),
      centerX,
    );
  }

  // ================================================================
  // 资料回写：图片地址合并进 blueprint 会话
  // ================================================================

  /// 人物图片写回资料：threeViewUrls 为 {front, side, back}，portraitUrl 可空。
  Future<void> saveCharacterMedia(
    int sessionId, {
    required String key,
    required String name,
    required String role,
    required Map<String, String> threeViewUrls,
    String portraitUrl = '',
  }) async {
    if (sessionId <= 0) throw ApiException('缺少作品资料会话，无法保存生成图');
    await _api.put<Map<String, dynamic>>(
      ApiEndpoints.aiBlueprintMedia(sessionId),
      data: _characterMediaBody(key, name, role, threeViewUrls, portraitUrl),
      parser: _mapParser,
    );
  }

  /// 无 AI 起稿会话作品的人物图片写回（后端以台账为准还原资料后合并）。
  Future<void> saveCharacterMediaForWork(
    int workId, {
    required String key,
    required String name,
    required String role,
    required Map<String, String> threeViewUrls,
    String portraitUrl = '',
  }) async {
    if (workId <= 0) throw ApiException('缺少作品，无法保存生成图');
    await _api.put<Map<String, dynamic>>(
      ApiEndpoints.aiWorkBlueprintMedia(workId),
      data: _characterMediaBody(key, name, role, threeViewUrls, portraitUrl),
      parser: _mapParser,
    );
  }

  static Map<String, dynamic> _characterMediaBody(
    String key,
    String name,
    String role,
    Map<String, String> threeViewUrls,
    String portraitUrl,
  ) =>
      <String, dynamic>{
        'characters': <String, dynamic>{
          key: <String, dynamic>{
            'name': name,
            'role': role,
            'threeViewUrls': threeViewUrls,
            if (portraitUrl.isNotEmpty) 'portraitUrl': portraitUrl,
          },
        },
      };

  /// 物品图片写回资料：imageUrl 取主视图，threeViewUrls 为 {front, side, back}。
  Future<void> saveItemMedia(
    int sessionId, {
    required String key,
    required String name,
    required Map<String, String> threeViewUrls,
  }) async {
    if (sessionId <= 0) throw ApiException('缺少作品资料会话，无法保存生成图');
    await _api.put<Map<String, dynamic>>(
      ApiEndpoints.aiBlueprintMedia(sessionId),
      data: _itemMediaBody(key, name, threeViewUrls),
      parser: _mapParser,
    );
  }

  /// 无 AI 起稿会话作品的物品图片写回。
  Future<void> saveItemMediaForWork(
    int workId, {
    required String key,
    required String name,
    required Map<String, String> threeViewUrls,
  }) async {
    if (workId <= 0) throw ApiException('缺少作品，无法保存生成图');
    await _api.put<Map<String, dynamic>>(
      ApiEndpoints.aiWorkBlueprintMedia(workId),
      data: _itemMediaBody(key, name, threeViewUrls),
      parser: _mapParser,
    );
  }

  static Map<String, dynamic> _itemMediaBody(
    String key,
    String name,
    Map<String, String> threeViewUrls,
  ) =>
      <String, dynamic>{
        'items': <String, dynamic>{
          key: <String, dynamic>{
            'name': name,
            'imageUrl': threeViewUrls['front'] ?? '',
            'threeViewUrls': threeViewUrls,
          },
        },
      };

  // ================================================================
  // 内部
  // ================================================================

  static Map<String, dynamic> _mapParser(dynamic raw) {
    if (raw is Map<String, dynamic>) return raw;
    if (raw is Map) return raw.map((key, value) => MapEntry('$key', value));
    return <String, dynamic>{};
  }

  static List<Map<String, dynamic>> _listParser(dynamic raw) {
    if (raw is! List) return const [];
    return raw
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
  }
}
