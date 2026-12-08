/// 「我的作品」写作链路页面模型（A 套接口 /api/v1/users/me/works）。
///
/// 字段与后端一一对应，不自行拼装：
///   - [AuthorWorkItem]    ← GET /users/me/works 列表元素
///   - [AuthorWorkDetail]  ← GET /users/me/works/{workId}（work + tags + chapters + latestReview）
///   - [AuthorChapterItem] ← 章节元素（含正文 content）
///   - [ReviewRecordItem]  ← GET /users/me/works/{workId}/review-records 元素
///
/// 作品状态口径（A 套由最新审核记录派生，服务端下发）：
///   draft（无记录）/ reviewing（pending、ai_reviewing）/ revision（待修改）
///   rejected（已驳回）/ published（approved，审核通过；是否上架由 shelfStatus 决定）。
/// 前端将 published 展示为「审核通过」，不将其当作发布状态；是否进入书城只由 shelfStatus 决定。
/// 编辑闸门：仅 reviewing（审核中）锁定，其余状态均可编辑；审核通过作品改动后需重新提交审核。
library;

import '../../bookstore/data/bookstore_models.dart';

bool _flag(dynamic value) => value == '1' || value == 1 || value == true;

String _text(dynamic value) => value == null ? '' : value.toString();

String? _textOrNull(dynamic value) => value?.toString();

int _int(dynamic value) {
  if (value is num) return value.toInt();
  return int.tryParse(value?.toString() ?? '') ?? 0;
}

int? _intOrNull(dynamic value) {
  if (value is num) return value.toInt();
  return int.tryParse(value?.toString() ?? '');
}

double? _doubleOrNull(dynamic value) {
  if (value is num) return value.toDouble();
  if (value is String && value.isNotEmpty) return double.tryParse(value);
  return null;
}

/// 授权档位数组解析：按 sort 升序，非数组按空集合处理。
List<LicensePrice> _licensePrices(dynamic value) {
  if (value is! List) return const <LicensePrice>[];
  final list = value
      .whereType<Map>()
      .map((e) => LicensePrice.fromJson(Map<String, dynamic>.from(e)))
      .toList()
    ..sort((a, b) => a.sort.compareTo(b.sort));
  return list;
}

/// 作品状态中文标签（A 套口径）。
///
/// 未知取值原样返回，避免后端新增枚举时前端丢信息。
String workStatusLabel(String status) {
  switch (status) {
    case 'draft':
      return '草稿';
    case 'reviewing':
      return '审核中';
    case 'revision':
      return '待修改';
    case 'rejected':
      return '已驳回';
    case 'published':
      return '审核通过';
    default:
      return status;
  }
}

/// 审核记录状态中文标签；未知取值原样返回。
String reviewStatusLabel(String status) {
  switch (status) {
    case 'pending':
      return '待审核';
    case 'ai_reviewing':
      return 'AI 审核中';
    case 'revision':
      return '待修改';
    case 'rejected':
      return '已驳回';
    case 'approved':
      return '已通过';
    default:
      return status;
  }
}

/// 我的作品列表条目（A 套 GET /users/me/works）。
class AuthorWorkItem {
  const AuthorWorkItem({
    required this.workId,
    this.title = '',
    this.cover,
    this.summary,
    this.workType,
    this.wordCount = 0,
    this.price,
    this.priceNonExclusive,
    this.priceExclusive,
    this.priceAdaptation,
    this.licensePrices = const <LicensePrice>[],
    this.status = 'draft',
    this.shelfStatus = '',
    this.copyrightRegistrationStatus,
    this.channelId,
    this.createTime,
    this.updateTime,
  });

  final int workId;
  final String title;

  /// 封面地址：列表接口不下发（恒为 null），详情接口下发。
  final String? cover;
  final String? summary;
  final String? workType;
  final int wordCount;

  /// 定价（后端下发，A 套列表/详情均携带；三档最低价同步写此列）。
  final double? price;

  /// 三档授权标价（元）：非独家 / 独家 / 改编；旧数据为 null。
  final double? priceNonExclusive;
  final double? priceExclusive;
  final double? priceAdaptation;

  /// 作者自定义授权档位（作品设置回填与保存）。
  final List<LicensePrice> licensePrices;

  /// 可编辑的授权档位：优先自定义档位，旧数据回落三档内置价格。
  List<LicensePrice> get effectiveLicensePrices {
    if (licensePrices.isNotEmpty) return licensePrices;
    final tiers = <LicensePrice>[];
    if (priceNonExclusive != null) {
      tiers.add(LicensePrice(
          licenseKey: 'non_exclusive', licenseName: '非独家授权', price: priceNonExclusive!, sort: 1));
    }
    if (priceExclusive != null) {
      tiers.add(LicensePrice(
          licenseKey: 'exclusive', licenseName: '独家授权', price: priceExclusive!, sort: 2));
    }
    if (priceAdaptation != null) {
      tiers.add(LicensePrice(
          licenseKey: 'adaptation', licenseName: '改编授权', price: priceAdaptation!, sort: 3));
    }
    return tiers;
  }

  /// 是否已配置三档授权价（三档齐全才视为三档定价作品）。
  bool get hasTierPricing =>
      priceNonExclusive != null && priceExclusive != null && priceAdaptation != null;

  /// 上架定价前置（与后端 WorkShelfPricingGuard 同口径）：null 表示定价完整可上架。
  /// 未登记版权只能单一标价直售；已登记版权要把已配置的合作方式标价填齐且都大于 0。
  String? get publishPricingBlockReason {
    if (copyrightRegistrationStatus != 'registered') {
      return (price ?? 0) > 0 ? null : '该作品尚未登记版权，上架前请先设置标价';
    }
    final tiers = effectiveLicensePrices;
    if (tiers.isEmpty) {
      return '该作品已登记版权，上架前请至少设置一种合作方式及其标价';
    }
    for (final tier in tiers) {
      if (tier.price <= 0) {
        final name = tier.licenseName.isEmpty ? tier.licenseKey : tier.licenseName;
        return '已登记版权的作品上架前须设置「$name」的标价';
      }
    }
    return null;
  }

  /// 审核派生状态（见库文档头注释）。
  final String status;

  /// 上架开关（后端 sys_work.status：on_shelf / off_shelf）。
  /// 列表接口未下发时为空字符串，调用方按审核状态兜底。
  final String shelfStatus;
  final String? copyrightRegistrationStatus;

  String? get copyrightRegistrationLabel => switch (copyrightRegistrationStatus) {
        'registered' => '已登记',
        'unregistered' => '未登记',
        _ => null,
      };

  /// 所属频道（146 男频 / 147 女频）；后端未设置时为 null。
  final int? channelId;
  final String? createTime;
  final String? updateTime;

  /// 状态中文标签。
  String get statusLabel => workStatusLabel(status);

  /// 仅「审核中」锁定，其余状态（含审核通过）均可编辑；
  /// 审核通过作品改动后需重新提交审核（与后端 requireEditable 一致）。
  bool get editable => status != 'reviewing';

  factory AuthorWorkItem.fromJson(Map<String, dynamic> json) => AuthorWorkItem(
        workId: _int(json['workId']),
        title: _text(json['title']),
        cover: _textOrNull(json['cover']),
        summary: _textOrNull(json['summary']),
        workType: _textOrNull(json['workType']),
        wordCount: _int(json['wordCount']),
        price: _doubleOrNull(json['price']),
        priceNonExclusive: _doubleOrNull(json['priceNonExclusive']),
        priceExclusive: _doubleOrNull(json['priceExclusive']),
        priceAdaptation: _doubleOrNull(json['priceAdaptation']),
        licensePrices: _licensePrices(json['licensePrices']),
        status: _text(json['status']).isEmpty ? 'draft' : _text(json['status']),
        shelfStatus: _text(json['shelfStatus']),
        copyrightRegistrationStatus: _textOrNull(json['copyrightRegistrationStatus']),
        channelId: _intOrNull(json['channelId']),
        createTime: _textOrNull(json['createTime']),
        updateTime: _textOrNull(json['updateTime']),
      );
}

/// 作者视角章节条目（A 套章节接口，含正文全文）。
///
/// isFree/status 为 tinyint，契约以字符串状态值下发（若依字典风格）。
class AuthorChapterItem {
  const AuthorChapterItem({
    required this.chapterId,
    this.chapterNo = 0,
    this.chapterTitle = '',
    this.content = '',
    this.summary = '',
    this.wordCount = 0,
    this.isFree = false,
    this.status = '1',
  });

  final int chapterId;
  final int chapterNo;
  final String chapterTitle;
  final String content;

  /// 本章摘要（AI「本章摘要」接口落库，供后续章节续写注入前情）。
  final String summary;
  final int wordCount;
  final bool isFree;

  /// 章节状态："0"=审核通过，"1"=草稿，"2"=未通过审核。
  final String status;

  /// 未通过审核的章节不对读者展示。
  bool get isApproved => status == '0';
  bool get isHidden => !isApproved;

  String get statusLabel {
    switch (status) {
      case '0':
        return '审核通过';
      case '2':
        return '未通过审核';
      default:
        return '草稿';
    }
  }

  factory AuthorChapterItem.fromJson(Map<String, dynamic> json) =>
      AuthorChapterItem(
        chapterId: _int(json['chapterId']),
        chapterNo: _int(json['chapterNo']),
        chapterTitle: _text(json['chapterTitle']),
        content: _text(json['content']),
        summary: _text(json['summary']),
        wordCount: _int(json['wordCount']),
        isFree: _flag(json['isFree']),
        status: _text(json['status']).isEmpty ? '1' : _text(json['status']),
      );
}

/// 审核记录条目（A 套 GET /users/me/works/{workId}/review-records）。
class ReviewRecordItem {
  const ReviewRecordItem({
    required this.reviewId,
    this.reviewNo = '',
    this.status = '',
    this.reviewResult,
    this.reviewOpinion,
    this.createdAt,
  });

  final int reviewId;
  final String reviewNo;

  /// 审核状态（pending/ai_reviewing/revision/rejected/approved）。
  final String status;

  /// 审核结果（approved/rejected/revision 等），未出结论时为 null。
  final String? reviewResult;

  /// 审核意见，可为空。
  final String? reviewOpinion;

  /// 提交时间（"yyyy-MM-dd HH:mm:ss"）。
  final String? createdAt;

  String get statusLabel => reviewStatusLabel(status);

  factory ReviewRecordItem.fromJson(Map<String, dynamic> json) =>
      ReviewRecordItem(
        reviewId: _int(json['reviewId']),
        reviewNo: _text(json['reviewNo']),
        status: _text(json['status']),
        reviewResult: _textOrNull(json['reviewResult']),
        reviewOpinion: _textOrNull(json['reviewOpinion']),
        createdAt: _textOrNull(json['createdAt']),
      );
}

/// 作品工作台详情（A 套 GET /users/me/works/{workId}，一次拿全）。
class AuthorWorkDetail {
  const AuthorWorkDetail({
    required this.work,
    this.tags = const [],
    this.chapters = const [],
    this.latestReview,
    this.shelfStatus,
  });

  final AuthorWorkItem work;

  /// 上架状态（on_shelf / off_shelf），供上下架按钮使用；null 表示未知。
  final String? shelfStatus;

  /// 作品标签（A 套详情 tags 字段，复用书城 TagItem）；
  /// 设置页据此回填已选标签。
  final List<TagItem> tags;

  final List<AuthorChapterItem> chapters;

  /// 最近一条审核记录；从未提交过审核时为 null。
  final ReviewRecordItem? latestReview;

  /// 章节总字数（各章 wordCount 之和）。
  int get totalWordCount =>
      chapters.fold(0, (sum, chapter) => sum + chapter.wordCount);

  factory AuthorWorkDetail.fromJson(Map<String, dynamic> json) {
    final rawWork = json['work'];
    final rawTags = json['tags'];
    final rawChapters = json['chapters'];
    final rawLatest = json['latestReview'];
    final rawShelfStatus = json['shelfStatus'];
    return AuthorWorkDetail(
      work: rawWork is Map
          ? AuthorWorkItem.fromJson(Map<String, dynamic>.from(rawWork))
          : const AuthorWorkItem(workId: 0),
      tags: rawTags is List
          ? rawTags
              .whereType<Map>()
              .map((e) => TagItem.fromJson(Map<String, dynamic>.from(e)))
              .toList()
          : const [],
      chapters: rawChapters is List
          ? rawChapters
              .whereType<Map>()
              .map((e) =>
                  AuthorChapterItem.fromJson(Map<String, dynamic>.from(e)))
              .toList()
          : const [],
      latestReview: rawLatest is Map
          ? ReviewRecordItem.fromJson(Map<String, dynamic>.from(rawLatest))
          : null,
      shelfStatus: rawShelfStatus?.toString(),
    );
  }
}
