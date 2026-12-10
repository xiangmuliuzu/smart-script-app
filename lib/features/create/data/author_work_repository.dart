import '../../../core/constants/api_endpoints.dart';
import '../../../core/network/api_client.dart';
import '../../../core/network/api_exception.dart';
import '../../user_center/data/paged_data.dart';
import 'author_work_models.dart';
import 'work_character_models.dart';
import 'work_gen_job_models.dart';

/// B 模块「我的作品」写作链路数据层。
///
/// 只做三件事：拼请求、解析 App 信封里的 `data`、把 JSON 映射成页面模型。
/// 归属与鉴权由服务端身份上下文处理，页面绝不上送 userId。
///
/// 接口分工：
///   - 作品列表 / 详情 / 基本信息 / 提交审核 / 审核记录走 A 套 `/users/me/works/**`；
///   - 章节增删改走 B 套 `/content/**`（A 套章节写死 isFree="0" 且不接收 status，
///     无法实现「试读章节」，故写入统一切到支持 isFree/status 的 B 套）；
///   - 章节列表读取仍随 A 套作品详情一次下发（含正文，供编辑器回填）。
class AuthorWorkRepository {
  AuthorWorkRepository(this._api);

  final ApiClient _api;

  Future<PagedData<AuthorWorkItem>> pageWorks({
    required String status,
    required int page,
    int pageSize = 12,
    String? keyword,
    String? shelfStatus,
  }) async {
    final data = await _api.get<Map<String, dynamic>>(
      ApiEndpoints.authorWorks,
      query: {
        'status': status,
        'pageNum': page,
        'pageSize': pageSize,
        if (keyword != null && keyword.isNotEmpty) 'keyword': keyword,
        if (shelfStatus != null) 'shelfStatus': shelfStatus,
      },
      parser: _mapParser,
    );
    return PagedData.parse(data ?? {}, AuthorWorkItem.fromJson);
  }

  /// 作品详情（含章节目录与最近审核意见；A 套一次拿全）。
  Future<AuthorWorkDetail> workDetail(int workId,
      {bool includeChapterContent = true, int? editorChapterId}) async {
    final data = await _api.get<Map<String, dynamic>>(
      ApiEndpoints.authorWorkById(workId),
      query: {
        if (!includeChapterContent) 'includeChapterContent': false,
        if (editorChapterId != null) 'editorChapterId': editorChapterId,
      },
      parser: _mapParser,
    );
    if (data == null || data.isEmpty) throw ApiException('获取作品详情失败');
    return AuthorWorkDetail.fromJson(data);
  }

  Future<AuthorChapterItem> getChapter(int workId, int chapterId) async {
    final data = await _api.get<Map<String, dynamic>>(
      ApiEndpoints.authorWorkChapterUpdate(workId, chapterId),
      parser: _mapParser,
    );
    if (data == null || data.isEmpty) throw ApiException('获取章节正文失败');
    return AuthorChapterItem.fromJson(data);
  }

  /// 修改作品基本信息（标题 / 简介 / 封面 / 标签）。
  ///
  /// 标签墙体系下作品不再设置分类（后端也不再接收 genreId）。
  /// 空值字段不下发（后端按「字段缺失 = 不更新」处理）；仅审核中锁定，
  /// 其余状态（含审核通过）可改，否则后端按 400 拒绝并在 message 中说明当前状态。
  ///
  /// [tagIds] 按接口文档 2.3.3 为**全量覆盖**语义（主分类 1 + 主题 2 + 角色 2 + 情节 2，最多 7 个）：
  /// 传 null 表示不改标签，传空列表表示清空标签（因此不能被 [_compact] 过滤掉）。
  ///
  /// [summary] 为唯一豁免空串过滤的字段：后端 SQL 为 `summary != null 即更新`，
  /// 空串用于把简介**清空**；传 null 才表示不更新简介。
  Future<void> updateWorkBase(
    int workId, {
    String? title,
    String? summary,
    String? cover,
    List<int>? tagIds,
    int? channelId,
    /// 未确权作品的单一售价（后端 updateWorkBase 的 price 字段）。
    double? price,
    double? priceNonExclusive,
    double? priceExclusive,
    double? priceAdaptation,
    List<Map<String, dynamic>>? licensePrices,
  }) async {
    final body = _compact({
      'title': title,
      'summary': summary,
      'cover': cover,
      'tagIds': tagIds,
      'channelId': channelId,
      'price': price,
      'priceNonExclusive': priceNonExclusive,
      'priceExclusive': priceExclusive,
      'priceAdaptation': priceAdaptation,
      'licensePrices': licensePrices,
    });
    // 重新写回 summary：_compact 会丢弃空串，但后端支持把 summary 置空，
    // 故只要调用方显式传了 summary（含空串）就必须下发；其它字段语义不变。
    if (summary != null) body['summary'] = summary;
    await _api.put<Map<String, dynamic>>(
      ApiEndpoints.authorWorkById(workId),
      data: body,
      parser: _mapParser,
    );
  }

  /// 提交审核（draft/revision/rejected/published → reviewing）。
  ///
  /// 审核通过作品改动后重新提交也走此接口；审核中重复提交由后端按 400 拒绝。
  Future<void> submitReview(int workId) async {
    await _api.post<Map<String, dynamic>>(
      ApiEndpoints.authorWorkSubmit(workId),
      parser: _mapParser,
    );
  }

  /// 上架/下架作品（作者自主控制）。
  ///
  /// [status] 取 on_shelf / off_shelf；仅已通过审核的作品可操作，否则后端按 400 拒绝。
  Future<void> changeShelfStatus(int workId, String status) async {
    await _api.put<Map<String, dynamic>>(
      ApiEndpoints.authorWorkShelf(workId, status),
      parser: _mapParser,
    );
  }

  /// 新增章节（B 套 POST /content/works/{workId}/chapters）。
  ///
  /// [chapterNo] 为作品内唯一正整数，由调用方按当前最大序号 +1 计算；
  /// [isFree] 为 true 时标记为免费试读章节（后端落 is_free="1"）。
  /// [summary] 只在调用方显式给出字符串时下发（新建章节时即写概要草稿；
  /// 不传 = 后端按空摘要建章）。
  /// 返回新建章节的 chapterId；序号重复或标题非法时后端按 400 拒绝。
  Future<int> addChapter(
    int workId, {
    required int chapterNo,
    required String chapterTitle,
    String? content,
    String? summary,
    bool isFree = false,
  }) async {
    final body = _compact({
      'chapterNo': chapterNo,
      'chapterTitle': chapterTitle,
      'content': content,
      'summary': summary,
      'isFree': isFree ? '1' : '0',
    });
    // 摘要：空串表示「本章概要清空」，不能被 _compact 丢掉。
    if (summary != null) body['summary'] = summary;
    // 正文：后端 content 列为 NOT NULL 且无默认值，空章也必须显式下发空串，
    // 否则 _compact 会省略该字段，后端插入时报 "Field 'content' doesn't have a default value"。
    body['content'] = content ?? '';
    final data = await _api.post<Map<String, dynamic>>(
      ApiEndpoints.contentAuthorChapterCreate(workId),
      data: body,
      parser: _mapParser,
    );
    final chapterId = _intOrNull(data?['chapterId']);
    if (chapterId == null) throw ApiException('新增章节失败');
    return chapterId;
  }

  /// 更新章节。
  ///
  /// - 传 [workId]：走 A 套 `PUT /users/me/works/{workId}/chapters/{chapterId}`，
  ///   支持「摘要 null=不改、空串=清空」的完整语义；
  /// - 不传 [workId]：走 B 套 `PUT /content/chapters/{chapterId}`（兼容旧调用点）。
  ///
  /// 标题 / 正文 / 摘要 / 试读标记均可选，null 表示不更新；wordCount 由后端重算。
  /// [summary] 与其它字段语义不同：只有调用方显式传字符串时才下发（编辑正文时不会误清空概要）。
  /// 至少需提供一个待更新字段，否则后端按 400 拒绝。
  Future<void> updateChapter(
    int chapterId, {
    int? workId,
    String? chapterTitle,
    String? content,
    String? summary,
    bool? isFree,
    String? status,
  }) async {
    final body = _compact({
      'chapterTitle': chapterTitle,
      'content': content,
      'isFree': isFree == null ? null : (isFree ? '1' : '0'),
      'status': status,
    });
    if (summary != null) body['summary'] = summary;
    final useAuthorPath = workId != null && workId > 0;
    await _api.put<Map<String, dynamic>>(
      useAuthorPath
          ? ApiEndpoints.authorWorkChapterUpdate(workId, chapterId)
          : ApiEndpoints.contentAuthorChapterById(chapterId),
      data: body,
      parser: _mapParser,
    );
  }

  /// 删除章节（B 套 DELETE /content/chapters/{chapterId}，物理删除）。
  Future<void> deleteChapter(int chapterId) async {
    await _api.delete<Map<String, dynamic>>(
      ApiEndpoints.contentAuthorChapterById(chapterId),
      parser: _mapParser,
    );
  }

  /// 审核记录列表（审核历史 + 管理员意见）。
  Future<List<ReviewRecordItem>> reviewRecords(int workId) async {
    final data = await _api.get<List<dynamic>>(
      ApiEndpoints.authorWorkReviewRecords(workId),
      parser: _listParser,
    );
    return _mapItems(data, ReviewRecordItem.fromJson);
  }

  /// 作品角色列表（B 套 GET /content/works/{workId}/characters）。
  ///
  /// 首次调用时后端会从 AI 台账「主要人物」惰性导入，返回的列表即当前角色表。
  Future<List<WorkCharacter>> listCharacters(int workId) async {
    final data = await _api.get<List<dynamic>>(
      ApiEndpoints.contentWorkCharacters(workId),
      parser: _listParser,
    );
    return _mapItems(data, WorkCharacter.fromJson);
  }

  /// 手动新增人物（台账未收录的角色）。
  Future<WorkCharacter> addCharacter(int workId, {required String name}) async {
    final data = await _api.post<Map<String, dynamic>>(
      ApiEndpoints.contentWorkCharacters(workId),
      data: {'name': name},
      parser: _mapParser,
    );
    if (data == null || data.isEmpty) throw ApiException('新增人物失败');
    return WorkCharacter.fromJson(data);
  }

  /// 修改人物资料（姓名 / 别名 / 身份 / 简介）。
  Future<WorkCharacter> updateCharacter(
    int workId,
    int characterId, {
    required String name,
    String alias = '',
    String roleType = '',
    String intro = '',
  }) async {
    final data = await _api.put<Map<String, dynamic>>(
      ApiEndpoints.contentWorkCharacter(workId, characterId),
      data: {
        'name': name,
        'alias': alias,
        'roleType': roleType,
        'intro': intro,
      },
      parser: _mapParser,
    );
    if (data == null || data.isEmpty) throw ApiException('保存人物资料失败');
    return WorkCharacter.fromJson(data);
  }

  /// 绑定预置头像。
  Future<WorkCharacter> bindPresetAvatar(
    int workId,
    int characterId,
    int presetId,
  ) async {
    final data = await _api.put<Map<String, dynamic>>(
      ApiEndpoints.contentWorkCharacterAvatar(workId, characterId),
      data: {'presetId': presetId},
      parser: _mapParser,
    );
    if (data == null || data.isEmpty) throw ApiException('头像设置失败');
    return WorkCharacter.fromJson(data);
  }

  /// 绑定作者上传的头像（url 来自 contentUpload）。
  Future<WorkCharacter> bindUploadAvatar(
    int workId,
    int characterId,
    String url,
  ) async {
    final data = await _api.put<Map<String, dynamic>>(
      ApiEndpoints.contentWorkCharacterAvatar(workId, characterId),
      data: {'url': url},
      parser: _mapParser,
    );
    if (data == null || data.isEmpty) throw ApiException('头像设置失败');
    return WorkCharacter.fromJson(data);
  }

  /// 移除人物头像。
  Future<WorkCharacter> clearAvatar(int workId, int characterId) async {
    final data = await _api.delete<Map<String, dynamic>>(
      ApiEndpoints.contentWorkCharacterAvatar(workId, characterId),
      parser: _mapParser,
    );
    if (data == null || data.isEmpty) throw ApiException('移除头像失败');
    return WorkCharacter.fromJson(data);
  }

  /// 预置动漫头像库（公开只读）。
  Future<List<AvatarPreset>> listAvatarPresets() async {
    final data = await _api.get<List<dynamic>>(
      ApiEndpoints.contentAvatarPresets,
      parser: _listParser,
    );
    return _mapItems(data, AvatarPreset.fromJson);
  }

  /// 资料确认后一键生成整季（1–50 集），返回后台任务进度。
  Future<WorkGenJob> kickoffGenJob(int workId, {required int episodes}) async {
    final data = await _api.post<Map<String, dynamic>>(
      ApiEndpoints.contentWorkGenKickoff(workId),
      data: <String, dynamic>{'episodes': episodes},
      parser: _mapParser,
    );
    if (data == null || data['jobId'] == null) {
      throw ApiException('一键生成任务提交失败');
    }
    return WorkGenJob.fromJson(data);
  }

  /// 最近一条批量生成任务；没有任务返回 null。
  Future<WorkGenJob?> latestGenJob(int workId) async {
    final data = await _api.get<Map<String, dynamic>>(
      ApiEndpoints.contentWorkGenLatest(workId),
      parser: _mapParser,
    );
    if (data == null || data['jobId'] == null) return null;
    return WorkGenJob.fromJson(data);
  }

  static List<dynamic> _listParser(dynamic raw) =>
      raw is List ? raw : const <dynamic>[];

  static Map<String, dynamic> _mapParser(dynamic raw) {
    if (raw is Map) return Map<String, dynamic>.from(raw);
    return <String, dynamic>{};
  }

  static List<T> _mapItems<T>(
    List<dynamic>? raw,
    T Function(Map<String, dynamic> item) parser,
  ) {
    if (raw == null) return <T>[];
    return raw
        .whereType<Map>()
        .map((e) => parser(Map<String, dynamic>.from(e)))
        .toList();
  }

  /// 去掉空值字段：后端按「字段缺失 = 不更新」处理，传空串会变成无效条件。
  static Map<String, dynamic> _compact(Map<String, dynamic> raw) {
    final body = <String, dynamic>{};
    raw.forEach((key, value) {
      if (value == null) return;
      if (value is String && value.trim().isEmpty) return;
      body[key] = value;
    });
    return body;
  }

  static int? _intOrNull(dynamic value) {
    if (value is num) return value.toInt();
    if (value is String && value.isNotEmpty) return int.tryParse(value);
    return null;
  }
}
