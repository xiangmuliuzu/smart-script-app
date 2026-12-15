import 'package:dio/dio.dart';

import '../../../core/constants/api_endpoints.dart';
import '../../../core/network/api_client.dart';
import '../../../core/network/api_exception.dart';
import 'video_models.dart';
import 'video_style_templates.dart';

/// 视频模块数据层：只依赖 [ApiClient]，鉴权与统一错误由底层处理。
class VideoRepository {
  VideoRepository(this._api);

  final ApiClient _api;

  static Map<String, dynamic> _mapParser(dynamic raw) {
    if (raw is Map) return Map<String, dynamic>.from(raw);
    return <String, dynamic>{};
  }

  List<Map<String, dynamic>> _listOf(dynamic raw) {
    if (raw is List) {
      return raw
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
    }
    return const <Map<String, dynamic>>[];
  }

  Future<VideoStats> stats() async {
    final data = await _api.get<Map<String, dynamic>>(
      ApiEndpoints.contentVideoStats,
      parser: _mapParser,
    );
    return VideoStats.fromJson(data ?? const <String, dynamic>{});
  }

  Future<List<VideoModelOption>> models() async {
    final raw = await _api.get<dynamic>(
      ApiEndpoints.contentVideoModels,
      parser: (value) => value,
    );
    return _listOf(raw).map(VideoModelOption.fromJson).toList();
  }

  /// 管理端维护的视频风格模板（仅启用项）；调用方失败或为空时回落内置模板。
  Future<List<VideoStyleTemplate>> styleTemplates() async {
    final raw = await _api.get<dynamic>(
      ApiEndpoints.contentVideoStyleTemplates,
      parser: (value) => value,
    );
    return _listOf(raw)
        .map((row) => VideoStyleTemplate(
              id: '${row['templateId']}',
              name: (row['templateName'] ?? '').toString(),
              summary: (row['summary'] ?? '').toString(),
              prompt: (row['prompt'] ?? '').toString(),
            ))
        .where((item) => item.name.isNotEmpty && item.prompt.isNotEmpty)
        .toList();
  }

  Future<List<WorkVideoItem>> listVideos(
      {String? keyword, String? status}) async {
    final query = <String, dynamic>{
      if (keyword != null && keyword.trim().isNotEmpty)
        'keyword': keyword.trim(),
      if (status != null && status.isNotEmpty && status != 'all')
        'status': status,
    };
    final raw = await _api.get<dynamic>(
      ApiEndpoints.contentVideos,
      query: query.isEmpty ? null : query,
      parser: (value) => value,
    );
    return _listOf(raw).map(WorkVideoItem.fromJson).toList();
  }

  Future<List<VideoCollectionItem>> collections({String? keyword}) async {
    final raw = await _api.get<dynamic>(
      ApiEndpoints.contentVideoCollections,
      query: keyword != null && keyword.trim().isNotEmpty
          ? {'keyword': keyword.trim()}
          : null,
      parser: (value) => value,
    );
    return _listOf(raw).map(VideoCollectionItem.fromJson).toList();
  }

  Future<VideoCollectionDetail> collectionDetail(int workId) async {
    final data = await _api.get<Map<String, dynamic>>(
      ApiEndpoints.contentVideoCollection(workId),
      parser: _mapParser,
    );
    if (data == null || data.isEmpty) throw ApiException('加载视频合集失败');
    return VideoCollectionDetail.fromJson(data);
  }

  /// 作品对外公开的视频（审核通过/已发布），游客也可读。
  Future<List<VideoCollectionVideo>> publishedVideos(int workId) async {
    final raw = await _api.get<dynamic>(
      ApiEndpoints.contentWorkVideos(workId),
      parser: (value) => value,
    );
    return _listOf(raw).map(VideoCollectionVideo.fromJson).toList();
  }

  Future<VideoDetailData> detail(int videoId) async {
    final data = await _api.get<Map<String, dynamic>>(
      ApiEndpoints.contentVideoById(videoId),
      parser: _mapParser,
    );
    if (data == null || data.isEmpty) throw ApiException('加载视频详情失败');
    return VideoDetailData.fromJson(data);
  }

  /// 按分镜创建生成任务，返回新视频 ID。
  Future<int> createFromStoryboard({
    required int storyboardId,
    int? shotNo,
    String? model,
    String? prompt,
    String? title,
    List<int>? characterIds,
  }) async {
    final data = await _api.post<Map<String, dynamic>>(
      ApiEndpoints.contentVideos,
      data: {
        'storyboardId': storyboardId,
        if (shotNo != null && shotNo > 0) 'shotNo': shotNo,
        if (model != null && model.isNotEmpty) 'model': model,
        if (prompt != null && prompt.trim().isNotEmpty) 'prompt': prompt.trim(),
        if (title != null && title.trim().isNotEmpty) 'title': title.trim(),
        if (characterIds != null) 'characterIds': characterIds,
      },
      parser: _mapParser,
    );
    final rawVideo = data?['video'];
    final videoId = rawVideo is Map
        ? (rawVideo['videoId'] as num?)?.toInt()
        : (data?['videoId'] as num?)?.toInt();
    if (videoId == null || videoId <= 0) {
      throw ApiException('创建视频任务失败');
    }
    return videoId;
  }

  /// 自由创作：只用提示词生成，不关联剧本、分镜与资产，返回新视频 ID。
  Future<int> createFromPrompt({
    required String prompt,
    String? model,
    String? title,
    String? summary,
  }) async {
    final data = await _api.post<Map<String, dynamic>>(
      ApiEndpoints.contentVideoPrompt,
      data: {
        'prompt': prompt.trim(),
        if (model != null && model.isNotEmpty) 'model': model,
        if (title != null && title.trim().isNotEmpty) 'title': title.trim(),
        if (summary != null && summary.trim().isNotEmpty)
          'summary': summary.trim(),
      },
      parser: _mapParser,
    );
    final rawVideo = data?['video'];
    final videoId = rawVideo is Map
        ? (rawVideo['videoId'] as num?)?.toInt()
        : (data?['videoId'] as num?)?.toInt();
    if (videoId == null || videoId <= 0) {
      throw ApiException('创建视频任务失败');
    }
    return videoId;
  }

  /// 本地视频上传（≤500MB），走 multipart 直接从磁盘读取。
  Future<int> uploadVideo({
    required int workId,
    required String filePath,
    required String fileName,
    String? title,
    int? storyboardId,
    int? chapterId,
  }) async {
    final formData = FormData.fromMap({
      'workId': workId,
      'file': await MultipartFile.fromFile(filePath, filename: fileName),
      if (title != null && title.trim().isNotEmpty) 'title': title.trim(),
      if (storyboardId != null && storyboardId > 0)
        'storyboardId': storyboardId,
      if (chapterId != null && chapterId > 0) 'chapterId': chapterId,
    });
    final data = await _api.upload<Map<String, dynamic>>(
      ApiEndpoints.contentVideoUpload,
      formData: formData,
      parser: _mapParser,
    );
    final rawVideo = data?['video'];
    final videoId = rawVideo is Map
        ? (rawVideo['videoId'] as num?)?.toInt()
        : (data?['videoId'] as num?)?.toInt();
    if (videoId == null || videoId <= 0) {
      throw ApiException('视频上传失败');
    }
    return videoId;
  }

  Future<void> update({
    required int videoId,
    String? title,
    String? summary,
    String? coverUrl,
  }) async {
    await _api.put<Map<String, dynamic>>(
      ApiEndpoints.contentVideoById(videoId),
      data: {
        if (title != null) 'title': title,
        if (summary != null) 'summary': summary,
        if (coverUrl != null) 'coverUrl': coverUrl,
      },
      parser: _mapParser,
    );
  }

  Future<void> remove(int videoId) async {
    await _api.delete<Map<String, dynamic>>(
      ApiEndpoints.contentVideoById(videoId),
      parser: _mapParser,
    );
  }

  Future<void> sync(int videoId) async {
    await _api.post<Map<String, dynamic>>(
      ApiEndpoints.contentVideoSync(videoId),
      data: const <String, dynamic>{},
      parser: _mapParser,
      receiveTimeout: const Duration(seconds: 60),
    );
  }

  Future<void> submitReview(int videoId) async {
    await _api.post<Map<String, dynamic>>(
      ApiEndpoints.contentVideoSubmitReview(videoId),
      data: const <String, dynamic>{},
      parser: _mapParser,
    );
  }

  Future<void> publish(int videoId) async {
    await _api.post<Map<String, dynamic>>(
      ApiEndpoints.contentVideoPublish(videoId),
      data: const <String, dynamic>{},
      parser: _mapParser,
    );
  }

  Future<void> offline(int videoId) async {
    await _api.post<Map<String, dynamic>>(
      ApiEndpoints.contentVideoOffline(videoId),
      data: const <String, dynamic>{},
      parser: _mapParser,
    );
  }
}
