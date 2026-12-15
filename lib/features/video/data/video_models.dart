/// App 视频模块数据模型，对应后端 `/api/v1/content/videos`
/// 与 `/api/v1/content/video-collections`。
library;

int _int(dynamic value) {
  if (value is num) return value.toInt();
  return int.tryParse(value?.toString() ?? '') ?? 0;
}

int? _intOrNull(dynamic value) {
  if (value is num) return value.toInt();
  if (value is String && value.isNotEmpty) return int.tryParse(value);
  return null;
}

String _text(dynamic value) => value == null ? '' : value.toString();

String videoStatusLabel(String status) {
  switch (status) {
    case 'draft':
      return '草稿';
    case 'reviewing':
      return '审核中';
    case 'revision':
      return '待修改';
    case 'rejected':
      return '未通过';
    case 'approved':
      return '已通过';
    case 'published':
      return '已发布';
    case 'offline':
      return '已下架';
    default:
      return status.isEmpty ? '未知' : status;
  }
}

String generationStatusLabel(String status) {
  switch (status) {
    case 'submitting':
      return '提交中';
    case 'queued':
      return '排队中';
    case 'running':
      return '生成中';
    case 'succeeded':
      return '已生成';
    case 'failed':
      return '生成失败';
    default:
      return status.isEmpty ? '' : status;
  }
}

class VideoStats {
  const VideoStats({
    this.finishedCount = 0,
    this.producingCount = 0,
    this.reviewingCount = 0,
    this.totalDurationSeconds = 0,
  });

  final int finishedCount;
  final int producingCount;
  final int reviewingCount;
  final int totalDurationSeconds;

  factory VideoStats.fromJson(Map<String, dynamic> json) => VideoStats(
        finishedCount: _int(json['finishedCount']),
        producingCount: _int(json['producingCount']),
        reviewingCount: _int(json['reviewingCount']),
        totalDurationSeconds: _int(json['totalDurationSeconds']),
      );
}

class VideoModelOption {
  const VideoModelOption({
    required this.modelKey,
    required this.displayName,
    this.freeQuota = 0,
    this.priceNote = '',
    this.defaultSize = '',
    this.durationSeconds = 0,
    this.isDefault = false,
  });

  final String modelKey;
  final String displayName;
  final int freeQuota;
  final String priceNote;
  final String defaultSize;
  final int durationSeconds;
  final bool isDefault;

  factory VideoModelOption.fromJson(Map<String, dynamic> json) =>
      VideoModelOption(
        modelKey: _text(json['modelKey']),
        displayName: _text(json['displayName']),
        freeQuota: _int(json['freeQuota']),
        priceNote: _text(json['priceNote']),
        defaultSize: _text(json['defaultSize']),
        durationSeconds: _int(json['durationSeconds']),
        isDefault: json['isDefault'] == true || json['isDefault'] == 1,
      );
}

class WorkVideoItem {
  const WorkVideoItem({
    required this.videoId,
    this.videoNo = '',
    this.workId = 0,
    this.sourceStoryboardId,
    this.sourceChapterId,
    this.title = '',
    this.coverUrl = '',
    this.summary = '',
    this.status = '',
    this.durationSeconds = 0,
    this.totalSize = 0,
    this.videoUrl = '',
    this.generationStatus = '',
    this.generationError = '',
    this.workTitle = '',
    this.chapterTitle = '',
    this.createTime = '',
    this.updateTime = '',
    this.publishedAt = '',
  });

  final int videoId;
  final String videoNo;
  final int workId;
  final int? sourceStoryboardId;
  final int? sourceChapterId;
  final String title;
  final String coverUrl;
  final String summary;
  final String status;
  final int durationSeconds;
  final int totalSize;
  final String videoUrl;
  final String generationStatus;
  final String generationError;
  final String workTitle;
  final String chapterTitle;
  final String createTime;
  final String updateTime;
  final String publishedAt;

  bool get playable => videoUrl.isNotEmpty && generationStatus == 'succeeded';
  String get statusText => videoStatusLabel(status);
  String get generationText => generationStatusLabel(generationStatus);

  factory WorkVideoItem.fromJson(Map<String, dynamic> json) => WorkVideoItem(
        videoId: _int(json['videoId']),
        videoNo: _text(json['videoNo']),
        workId: _int(json['workId']),
        sourceStoryboardId: _intOrNull(json['sourceStoryboardId']),
        sourceChapterId: _intOrNull(json['sourceChapterId']),
        title: _text(json['title']),
        coverUrl: _text(json['coverUrl']),
        summary: _text(json['summary']),
        status: _text(json['status']),
        durationSeconds: _int(json['durationSeconds']),
        totalSize: _int(json['totalSize']),
        videoUrl: _text(json['videoUrl']),
        generationStatus: _text(json['generationStatus']),
        generationError: _text(json['generationError']),
        workTitle: _text(json['workTitle']),
        chapterTitle: _text(json['chapterTitle']),
        createTime: _text(json['createTime']),
        updateTime: _text(json['updateTime']),
        publishedAt: _text(json['publishedAt']),
      );
}

class VideoCollectionItem {
  const VideoCollectionItem({
    required this.workId,
    this.title = '',
    this.cover = '',
    this.summary = '',
    this.videoCount = 0,
    this.totalDurationSeconds = 0,
    this.readyCount = 0,
    this.reviewingCount = 0,
    this.publishedCount = 0,
    this.updateTime = '',
  });

  final int workId;
  final String title;
  final String cover;
  final String summary;
  final int videoCount;
  final int totalDurationSeconds;
  final int readyCount;
  final int reviewingCount;
  final int publishedCount;
  final String updateTime;

  factory VideoCollectionItem.fromJson(Map<String, dynamic> json) =>
      VideoCollectionItem(
        workId: _int(json['workId']),
        title: _text(json['title']),
        cover: _text(json['cover']),
        summary: _text(json['summary']),
        videoCount: _int(json['videoCount']),
        totalDurationSeconds: _int(json['totalDurationSeconds']),
        readyCount: _int(json['readyCount']),
        reviewingCount: _int(json['reviewingCount']),
        publishedCount: _int(json['publishedCount']),
        updateTime: _text(json['updateTime']),
      );
}

class VideoCollectionInfo {
  const VideoCollectionInfo({
    this.workId = 0,
    this.title = '',
    this.videoCount = 0,
    this.totalDurationSeconds = 0,
    this.readyCount = 0,
    this.reviewingCount = 0,
    this.publishedCount = 0,
  });

  final int workId;
  final String title;
  final int videoCount;
  final int totalDurationSeconds;
  final int readyCount;
  final int reviewingCount;
  final int publishedCount;

  factory VideoCollectionInfo.fromJson(Map<String, dynamic> json) =>
      VideoCollectionInfo(
        workId: _int(json['workId']),
        title: _text(json['title']),
        videoCount: _int(json['videoCount']),
        totalDurationSeconds: _int(json['totalDurationSeconds']),
        readyCount: _int(json['readyCount']),
        reviewingCount: _int(json['reviewingCount']),
        publishedCount: _int(json['publishedCount']),
      );
}

class VideoCollectionVideo {
  const VideoCollectionVideo({
    required this.videoId,
    this.videoNo = '',
    this.title = '',
    this.coverUrl = '',
    this.summary = '',
    this.status = '',
    this.durationSeconds = 0,
    this.videoUrl = '',
    this.generationStatus = '',
    this.generationError = '',
    this.chapterTitle = '',
    this.storyboardId = 0,
    this.shotNo = 0,
    this.shotText = '',
    this.createTime = '',
    this.updateTime = '',
  });

  final int videoId;
  final String videoNo;
  final String title;
  final String coverUrl;
  final String summary;
  final String status;
  final int durationSeconds;
  final String videoUrl;
  final String generationStatus;
  final String generationError;
  final String chapterTitle;
  final int storyboardId;
  final int shotNo;
  final String shotText;
  final String createTime;
  final String updateTime;

  factory VideoCollectionVideo.fromJson(Map<String, dynamic> json) =>
      VideoCollectionVideo(
        videoId: _int(json['videoId']),
        videoNo: _text(json['videoNo']),
        title: _text(json['title']),
        coverUrl: _text(json['coverUrl']),
        summary: _text(json['summary']),
        status: _text(json['status']),
        durationSeconds: _int(json['durationSeconds']),
        videoUrl: _text(json['videoUrl']),
        generationStatus: _text(json['generationStatus']),
        generationError: _text(json['generationError']),
        chapterTitle: _text(json['chapterTitle']),
        storyboardId: _int(json['sourceStoryboardId']),
        shotNo: _int(json['shotNo']),
        shotText: _text(json['shotText']),
        createTime: _text(json['createTime']),
        updateTime: _text(json['updateTime']),
      );
}

class VideoStoryboardSummary {
  const VideoStoryboardSummary({
    this.storyboardId = 0,
    this.chapterId = 0,
    this.chapterTitle = '',
    this.status = '',
    this.wordCount = 0,
    this.content = '',
  });

  final int storyboardId;
  final int chapterId;
  final String chapterTitle;
  final String status;
  final int wordCount;
  final String content;

  factory VideoStoryboardSummary.fromJson(Map<String, dynamic> json) =>
      VideoStoryboardSummary(
        storyboardId: _int(json['storyboardId']),
        chapterId: _int(json['chapterId']),
        chapterTitle: _text(json['chapterTitle']),
        status: _text(json['status']),
        wordCount: _int(json['wordCount']),
        content: _text(json['content']),
      );
}

class VideoVersionItem {
  const VideoVersionItem({
    required this.versionId,
    this.versionNo = 0,
    this.note = '',
    this.createdAt = '',
  });

  final int versionId;
  final int versionNo;
  final String note;
  final String createdAt;

  factory VideoVersionItem.fromJson(Map<String, dynamic> json) =>
      VideoVersionItem(
        versionId: _int(json['versionId']),
        versionNo: _int(json['versionNo']),
        note: _text(json['note']),
        createdAt: _text(json['createdAt']),
      );
}

class VideoReviewRecord {
  const VideoReviewRecord({
    required this.reviewId,
    this.reviewNo = '',
    this.status = '',
    this.reviewResult = '',
    this.reviewOpinion = '',
    this.createdAt = '',
  });

  final int reviewId;
  final String reviewNo;
  final String status;
  final String reviewResult;
  final String reviewOpinion;
  final String createdAt;

  factory VideoReviewRecord.fromJson(Map<String, dynamic> json) =>
      VideoReviewRecord(
        reviewId: _int(json['reviewId']),
        reviewNo: _text(json['reviewNo']),
        status: _text(json['status']),
        reviewResult: _text(json['reviewResult']),
        reviewOpinion: _text(json['reviewOpinion']),
        createdAt: _text(json['createdAt']),
      );
}

class VideoDetailData {
  const VideoDetailData({
    required this.video,
    this.storyboard,
    this.collection,
    this.work,
    this.versions = const [],
    this.reviewRecords = const [],
  });

  final WorkVideoItem video;
  final VideoStoryboardSummary? storyboard;
  final VideoCollectionInfo? collection;
  final WorkVideoItem? work;
  final List<VideoVersionItem> versions;
  final List<VideoReviewRecord> reviewRecords;

  factory VideoDetailData.fromJson(Map<String, dynamic> json) {
    final rawVideo = json['video'];
    final rawStoryboard = json['storyboard'];
    final rawCollection = json['collection'];
    final versions = (json['versions'] is List)
        ? (json['versions'] as List)
            .whereType<Map>()
            .map((e) => VideoVersionItem.fromJson(Map<String, dynamic>.from(e)))
            .toList()
        : <VideoVersionItem>[];
    final reviews = (json['reviewRecords'] is List)
        ? (json['reviewRecords'] as List)
            .whereType<Map>()
            .map((e) => VideoReviewRecord.fromJson(Map<String, dynamic>.from(e)))
            .toList()
        : <VideoReviewRecord>[];
    return VideoDetailData(
      video: rawVideo is Map
          ? WorkVideoItem.fromJson(Map<String, dynamic>.from(rawVideo))
          : const WorkVideoItem(videoId: 0),
      storyboard: rawStoryboard is Map
          ? VideoStoryboardSummary.fromJson(
              Map<String, dynamic>.from(rawStoryboard))
          : null,
      collection: rawCollection is Map
          ? VideoCollectionInfo.fromJson(
              Map<String, dynamic>.from(rawCollection))
          : null,
      versions: versions,
      reviewRecords: reviews,
    );
  }
}

class VideoCollectionDetail {
  const VideoCollectionDetail({
    this.workId = 0,
    this.workTitle = '',
    this.stats = const VideoCollectionInfo(),
    this.videos = const [],
  });

  final int workId;
  final String workTitle;
  final VideoCollectionInfo stats;
  final List<VideoCollectionVideo> videos;

  factory VideoCollectionDetail.fromJson(Map<String, dynamic> json) {
    final rawWork = json['work'];
    final rawStats = json['stats'];
    final videos = (json['videos'] is List)
        ? (json['videos'] as List)
            .whereType<Map>()
            .map((e) => VideoCollectionVideo.fromJson(Map<String, dynamic>.from(e)))
            .toList()
        : <VideoCollectionVideo>[];
    return VideoCollectionDetail(
      workId: rawWork is Map ? _int(rawWork['workId']) : 0,
      workTitle: rawWork is Map ? _text(rawWork['title']) : '',
      stats: rawStats is Map
          ? VideoCollectionInfo.fromJson(Map<String, dynamic>.from(rawStats))
          : const VideoCollectionInfo(),
      videos: videos,
    );
  }
}
