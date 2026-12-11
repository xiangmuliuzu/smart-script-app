/// C 交易域数据模型（询盘/报价/订单/合同/任务征集/收益账单）
///
/// 字段对齐后端 domain：SysInquiry / SysQuote / SysOrder / SysTradeContract /
/// SysDemand 及轮次记录。
/// 金额单位：分（后端 BigDecimal 序列化后为 double，前端展示时 /100）。
library;

import '../../../core/utils/app_time.dart';

// ==================== 时长展示 ====================

/// 时长统一按小时存储/填写，展示时自动折算为「X 天 Y 小时」（兼容历史天+小时数据）。
String formatDurationHours(int totalHours) {
  if (totalHours <= 0) return '-';
  final days = totalHours ~/ 24;
  final hours = totalHours % 24;
  if (days > 0 && hours > 0) return '$days 天 $hours 小时';
  if (days > 0) return '$days 天';
  return '$hours 小时';
}

// ==================== 枚举常量 ====================

/// 询盘状态（对齐后端 TradeInquiryService：accepted 已于 2026-09-29 并入 quoted）
class InquiryStatus {
  static const String pending = 'pending'; // 待处理
  static const String quoted = 'quoted'; // 议价中（有报价在谈）
  static const String rejected = 'rejected'; // 已拒绝
  static const String deal = 'deal'; // 已达成（一方接受报价后，同步生成订单）
  static const String closed = 'closed'; // 已关闭

  static String label(String? status) {
    switch (status) {
      case pending:
        return '待处理';
      case quoted:
        return '议价中';
      case rejected:
        return '已拒绝';
      case deal:
        return '已达成';
      case closed:
        return '已关闭';
      default:
        return '未知';
    }
  }
}

/// 报价状态
class QuoteStatus {
  static const String pending = 'pending'; // 待回复
  static const String pendingSeller = 'pending_seller'; // 待卖方确认
  static const String accepted = 'accepted'; // 已接受
  static const String rejected = 'rejected'; // 已拒绝
  static const String expired = 'expired'; // 已过期

  static String label(String? status) {
    switch (status) {
      case pending:
        return '待回复';
      case pendingSeller:
        return '待卖方确认';
      case accepted:
        return '已接受';
      case rejected:
        return '已拒绝';
      case expired:
        return '已过期';
      default:
        return '未知';
    }
  }
}

/// 订单状态（对齐后端状态机：confirmed(签合同) →双方签完自动→ paying →买方付款→ delivering →买方确认收货→ completed）
class OrderStatus {
  static const String confirmed = 'confirmed'; // 已确认（待双方签署合同）
  static const String paying = 'paying'; // 付款中（合同已签，待买方付款）
  static const String delivering = 'delivering'; // 交割中
  static const String completed = 'completed'; // 已完成（收益入账）
  // 以下为遗留状态，仅历史数据只读展示，不再产生
  static const String escrowPending = 'escrow_pending'; // 已托管
  static const String cancelled = 'cancelled'; // 已取消
  static const String refunded = 'refunded'; // 已退款

  static String label(String? status) {
    switch (status) {
      case confirmed:
        return '待签署';
      case paying:
        return '付款中';
      case delivering:
        return '交割中';
      case completed:
        return '已完成';
      case escrowPending:
        return '已托管';
      case cancelled:
        return '已取消';
      case refunded:
        return '已退款';
      default:
        return '未知';
    }
  }
}

/// 合同签署状态
class ContractStatus {
  static const String pending = 'pending'; // 待签署
  static const String partialSigned = 'partial_signed'; // 部分签署（一方已签）
  static const String completed = 'completed'; // 双方已签署
  static const String cancelled = 'cancelled'; // 已取消

  static String label(String? status) {
    switch (status) {
      case pending:
        return '待签署';
      case partialSigned:
        return '部分签署';
      case completed:
        return '双方已签';
      case cancelled:
        return '已取消';
      default:
        return '未知';
    }
  }
}

/// 授权类型
class LicenseType {
  static const String exclusive = 'exclusive'; // 独家授权
  static const String nonExclusive = 'non_exclusive'; // 非独家授权
  static const String adaptation = 'adaptation'; // 改编授权

  static String label(String? type) {
    // 无版权作品询盘/订单不带授权类型，null 与空串统一显示「未指定」
    if (type == null || type.isEmpty) return '未指定';
    switch (type) {
      case exclusive:
        return '独家授权';
      case nonExclusive:
        return '非独家授权';
      case adaptation:
        return '改编授权';
      default:
        // 作者自定义档位存的是后端生成的 key（以 c 开头），与企业端同口径
        return type.startsWith('c') ? '自定义授权' : type;
    }
  }
}

/// 报价方
class QuoteRole {
  static const String buyer = 'buyer'; // 买方出价
  static const String seller = 'seller'; // 卖方出价

  static String label(String? role) {
    switch (role) {
      case buyer:
        return '买方出价';
      case seller:
        return '卖方出价';
      default:
        return '未知';
    }
  }
}

class Inquiry {
  final int? inquiryId;
  final String? inquiryNo;
  final int? workId;
  final int? buyerId;
  final int? sellerId;
  final String? licenseType;
  final String? intendedUse;
  final int? budget; // 分
  final String? message;
  final String? status;
  final DateTime? expireAt;
  final DateTime? createdAt;
  final DateTime? updatedAt;
  // Transient
  final String? workTitle;
  final String? buyerName;
  final String? sellerName;

  const Inquiry({
    this.inquiryId,
    this.inquiryNo,
    this.workId,
    this.buyerId,
    this.sellerId,
    this.licenseType,
    this.intendedUse,
    this.budget,
    this.message,
    this.status,
    this.expireAt,
    this.createdAt,
    this.updatedAt,
    this.workTitle,
    this.buyerName,
    this.sellerName,
  });

  factory Inquiry.fromJson(Map<String, dynamic> json) {
    return Inquiry(
      inquiryId: json['inquiryId'] as int?,
      inquiryNo: json['inquiryNo'] as String?,
      workId: json['workId'] as int?,
      buyerId: json['buyerId'] as int?,
      sellerId: json['sellerId'] as int?,
      licenseType: json['licenseType'] as String?,
      intendedUse: json['intendedUse'] as String?,
      budget: (json['budget'] as num?)?.toInt(),
      message: json['message'] as String?,
      status: json['status'] as String?,
      expireAt: _parseDateTime(json['expireAt']),
      createdAt: _parseDateTime(json['createdAt']),
      updatedAt: _parseDateTime(json['updatedAt']),
      workTitle: json['workTitle'] as String?,
      buyerName: json['buyerName'] as String?,
      sellerName: json['sellerName'] as String?,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      if (inquiryId != null) 'inquiryId': inquiryId,
      if (inquiryNo != null) 'inquiryNo': inquiryNo,
      if (workId != null) 'workId': workId,
      if (buyerId != null) 'buyerId': buyerId,
      if (sellerId != null) 'sellerId': sellerId,
      if (licenseType != null) 'licenseType': licenseType,
      if (intendedUse != null) 'intendedUse': intendedUse,
      if (budget != null) 'budget': budget,
      if (message != null) 'message': message,
      if (status != null) 'status': status,
    };
  }

  /// 金额展示（分转元）
  String get budgetYuan {
    if (budget == null) return '-';
    return '¥${(budget! / 100).toStringAsFixed(2)}';
  }
}

/// 报价/议价
class Quote {
  final int? quoteId;
  final int? inquiryId;
  final int? workId;
  final String? role; // buyer / seller (quoterRole)
  final int? amount; // 分 (price)
  final String? licenseType;
  final int? validDays; // 有效天数
  final String? message; // description
  final String? status;
  final DateTime? expireAt;
  final DateTime? createdAt;
  // Transient
  final String? inquiryNo;
  final String? workTitle;
  final String? operatorName;

  const Quote({
    this.quoteId,
    this.inquiryId,
    this.workId,
    this.role,
    this.amount,
    this.licenseType,
    this.validDays,
    this.message,
    this.status,
    this.expireAt,
    this.createdAt,
    this.inquiryNo,
    this.workTitle,
    this.operatorName,
  });

  factory Quote.fromJson(Map<String, dynamic> json) {
    return Quote(
      quoteId: json['quoteId'] as int?,
      inquiryId: json['inquiryId'] as int?,
      workId: json['workId'] as int?,
      role: (json['quoterRole'] ?? json['role']) as String?,
      amount: ((json['price'] ?? json['amount']) as num?)?.toInt(),
      licenseType: json['licenseType'] as String?,
      validDays: json['validDays'] as int?,
      message: (json['description'] ?? json['message']) as String?,
      status: json['status'] as String?,
      expireAt: _parseDateTime(json['expireAt']),
      createdAt: _parseDateTime(json['createdAt']),
      inquiryNo: json['inquiryNo'] as String?,
      workTitle: json['workTitle'] as String?,
      operatorName: (json['quoterName'] ?? json['operatorName']) as String?,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      if (quoteId != null) 'quoteId': quoteId,
      if (inquiryId != null) 'inquiryId': inquiryId,
      if (workId != null) 'workId': workId,
      if (role != null) 'quoterRole': role,
      if (amount != null) 'price': amount,
      if (licenseType != null) 'licenseType': licenseType,
      if (validDays != null) 'validDays': validDays,
      if (message != null) 'description': message,
      if (status != null) 'status': status,
    };
  }

  String get amountYuan {
    if (amount == null) return '-';
    return '¥${(amount! / 100).toStringAsFixed(2)}';
  }
}

/// 订单
class Order {
  final int? orderId;
  final String? orderNo;
  final int? inquiryId;
  final int? quoteId;
  final int? workId;
  final int? buyerId;
  final int? sellerId;
  final int? amount; // 分
  final String? licenseType;
  final String? status;
  final String? cancelReason;
  final int? contractId; // 关联合同 ID
  final DateTime? createdAt;
  final DateTime? updatedAt;
  // Transient
  final String? workTitle;
  final String? buyerName;
  final String? sellerName;

  const Order({
    this.orderId,
    this.orderNo,
    this.inquiryId,
    this.quoteId,
    this.workId,
    this.buyerId,
    this.sellerId,
    this.amount,
    this.licenseType,
    this.status,
    this.cancelReason,
    this.contractId,
    this.createdAt,
    this.updatedAt,
    this.workTitle,
    this.buyerName,
    this.sellerName,
  });

  factory Order.fromJson(Map<String, dynamic> json) {
    return Order(
      orderId: json['orderId'] as int?,
      orderNo: json['orderNo'] as String?,
      inquiryId: json['inquiryId'] as int?,
      quoteId: json['quoteId'] as int?,
      workId: json['workId'] as int?,
      buyerId: json['buyerId'] as int?,
      sellerId: json['sellerId'] as int?,
      amount: (json['amount'] as num?)?.toInt(),
      licenseType: json['licenseType'] as String?,
      status: json['status'] as String?,
      cancelReason: json['cancelReason'] as String?,
      contractId: (json['contractId'] as num?)?.toInt(),
      createdAt: _parseDateTime(json['createdAt']),
      updatedAt: _parseDateTime(json['updatedAt']),
      workTitle: json['workTitle'] as String?,
      buyerName: json['buyerName'] as String?,
      sellerName: json['sellerName'] as String?,
    );
  }

  String get amountYuan {
    if (amount == null) return '-';
    return '¥${(amount! / 100).toStringAsFixed(2)}';
  }
}

class BillRecord {
  final int? billId;
  final String? billNo;
  final String? billType;
  final int? amount; // 分
  final int? balanceAfter; // 分
  final String? relatedType;
  final int? relatedId;
  final String? remark;
  final DateTime? createdAt;
  final String? orderNo;
  final String? workTitle;

  /// 验收轮次（仅 relatedType=demand_stage 的任务逐轮放款有值）
  final int? stageOrder;

  BillRecord({
    this.billId,
    this.billNo,
    this.billType,
    this.amount,
    this.balanceAfter,
    this.relatedType,
    this.relatedId,
    this.remark,
    this.createdAt,
    this.orderNo,
    this.workTitle,
    this.stageOrder,
  });

  factory BillRecord.fromJson(Map<String, dynamic> json) {
    return BillRecord(
      billId: json['billId'] as int?,
      billNo: json['billNo'] as String?,
      billType: json['billType'] as String?,
      amount: (json['amount'] as num?)?.toInt(),
      balanceAfter: (json['balanceAfter'] as num?)?.toInt(),
      relatedType: json['relatedType'] as String?,
      relatedId: json['relatedId'] as int?,
      remark: json['remark'] as String?,
      createdAt: _parseDateTime(json['createdAt']),
      orderNo: json['orderNo'] as String?,
      workTitle: json['workTitle'] as String?,
      stageOrder: (json['stageOrder'] as num?)?.toInt(),
    );
  }

  String get amountYuan {
    if (amount == null) return '-';
    final prefix = amount! >= 0 ? '+' : '';
    return '$prefix¥${(amount! / 100).toStringAsFixed(2)}';
  }

  String get typeLabel {
    switch (billType) {
      case 'income':
        return fromDemandStage ? '任务轮次收益' : '订单收入';
      case 'withdraw':
        return '提现支出';
      case 'freeze':
        return '冻结';
      case 'settle':
        return '结算';
      default:
        return '未知';
    }
  }

  /// 该笔收入是否来自征集任务的逐轮放款。
  bool get fromDemandStage => relatedType == 'demand_stage';

  /// 任务轮次副标题片段，例如「第2轮」。
  String? get roundLabel => stageOrder != null ? '第$stageOrder轮' : null;
}

class ContractDetail {
  final int contractId;
  final String? contractNo;
  final String? contractType;
  final double? amount; // 元（DECIMAL，保留小数，不可截断为 int）
  final int? orderId;
  final String? orderNo;
  final int? buyerId;
  final String? buyerName;
  final int? sellerId;
  final String? sellerName;
  final int? buyerSignStatus; // 0=未签, 1=已签
  final int? sellerSignStatus;
  final String? buyerSignTime;
  final String? sellerSignTime;
  final String? buyerSignatureImage;
  final String? buyerSealImage;
  final String? sellerSignatureImage;
  final String? sellerSealImage;
  final String? signedPdfUrl;
  final String? status; // pending / partial_signed / completed
  final String? content; // HTML 合同内容
  final String?
      templateId; // 平台模板：TPL_COPYRIGHT_TRANSFER / TPL_COPYRIGHT_LICENSE
  final String? clausesText; // 可编辑正文条款：富文本标记串或历史纯文本（null=模板默认）
  final String? sourceType; // template 平台模板 / uploaded 用户上传 PDF
  final String? sourcePdfUrl; // 上传合同 PDF 文件 URL（uploaded 时）
  final int? pageCount; // 上传 PDF 页数（uploaded 时）
  final List<String> pageImageUrls; // 上传件分页渲染图 URL（uploaded 时，供拖拽定位）
  final String? workTitle;
  final String? licenseType;
  final String? createdAt;
  final int? contentVersion; // 正文内容版本（内容修改类写操作递增），用于 if-match 与所见非所签防护

  const ContractDetail({
    required this.contractId,
    this.contractNo,
    this.contractType,
    this.amount,
    this.orderId,
    this.orderNo,
    this.buyerId,
    this.buyerName,
    this.sellerId,
    this.sellerName,
    this.buyerSignStatus,
    this.sellerSignStatus,
    this.buyerSignTime,
    this.sellerSignTime,
    this.buyerSignatureImage,
    this.buyerSealImage,
    this.sellerSignatureImage,
    this.sellerSealImage,
    this.signedPdfUrl,
    this.status,
    this.content,
    this.templateId,
    this.clausesText,
    this.sourceType,
    this.sourcePdfUrl,
    this.pageCount,
    this.pageImageUrls = const <String>[],
    this.workTitle,
    this.licenseType,
    this.createdAt,
    this.contentVersion,
  });

  factory ContractDetail.fromJson(Map<String, dynamic> json) {
    return ContractDetail(
      contractId: (json['contractId'] as num?)?.toInt() ?? 0,
      contractNo: json['contractNo'] as String?,
      contractType: json['contractType'] as String?,
      amount: (json['amount'] as num?)?.toDouble(),
      orderId: (json['orderId'] as num?)?.toInt(),
      orderNo: json['orderNo'] as String?,
      buyerId: (json['buyerId'] as num?)?.toInt(),
      buyerName: json['buyerName'] as String?,
      sellerId: (json['sellerId'] as num?)?.toInt(),
      sellerName: json['sellerName'] as String?,
      buyerSignStatus: (json['buyerSignStatus'] as num?)?.toInt(),
      sellerSignStatus: (json['sellerSignStatus'] as num?)?.toInt(),
      buyerSignTime: json['buyerSignTime'] as String?,
      sellerSignTime: json['sellerSignTime'] as String?,
      buyerSignatureImage: json['buyerSignatureImage'] as String?,
      buyerSealImage: json['buyerSealImage'] as String?,
      sellerSignatureImage: json['sellerSignatureImage'] as String?,
      sellerSealImage: json['sellerSealImage'] as String?,
      signedPdfUrl: json['signedPdfUrl'] as String?,
      status: json['status'] as String?,
      content: json['content'] as String?,
      templateId: json['templateId'] as String?,
      clausesText: json['clausesText'] as String?,
      sourceType: json['sourceType'] as String?,
      sourcePdfUrl: json['sourcePdfUrl'] as String?,
      pageCount: (json['pageCount'] as num?)?.toInt(),
      pageImageUrls: (json['pageImageUrls'] as List?)
              ?.map((e) => e?.toString() ?? '')
              .where((e) => e.isNotEmpty)
              .toList() ??
          const <String>[],
      workTitle: json['workTitle'] as String?,
      licenseType: json['licenseType'] as String?,
      createdAt: json['createdAt'] as String?,
      contentVersion: (json['contentVersion'] as num?)?.toInt(),
    );
  }

  /// 买方是否已签署
  bool get isBuyerSigned => buyerSignStatus == 1;

  /// 卖方是否已签署
  bool get isSellerSigned => sellerSignStatus == 1;

  /// 合同是否已完成（双方均已签署）
  bool get isCompleted => status == ContractStatus.completed;

  /// 是否可编辑正文条款：待签署且双方均未签
  bool get isEditable =>
      status == ContractStatus.pending && !isBuyerSigned && !isSellerSigned;

  /// 是否为上传 PDF 件（走拖拽定位签署，不可在线编辑条款）
  bool get isUploaded => sourceType == 'uploaded';

  /// 是否为平台模板件（系统自动落章、可编辑条款）
  bool get isTemplate => !isUploaded;

  /// 合同状态标签
  String get statusLabel => ContractStatus.label(status);

  /// 金额展示（合同金额后端存元，保留两位小数）
  String get amountYuan =>
      amount != null ? '¥${amount!.toStringAsFixed(2)}' : '-';
}

/// 平台合同模板（供切换模板时填充默认条款）。
class ContractTemplate {
  final String templateId;
  final String name;
  final String defaultClausesText;

  const ContractTemplate({
    required this.templateId,
    required this.name,
    this.defaultClausesText = '',
  });

  factory ContractTemplate.fromJson(Map<String, dynamic> json) {
    return ContractTemplate(
      templateId: json['templateId'] as String? ?? '',
      name: json['name'] as String? ?? '',
      defaultClausesText: json['defaultClausesText'] as String? ?? '',
    );
  }
}

// ==================== 任务广场（需求悬赏） ====================

/// 征集状态
class DemandStatus {
  // 审核态：买方建单后先落 pending_review，审核通过才进广场（open），不通过为 rejected。
  static const String pendingReview = 'pending_review';
  static const String rejected = 'rejected';
  static const String open = 'open';
  static const String inProgress = 'in_progress';
  static const String completed = 'completed';
  static const String closed = 'closed';
  static const String selected = 'selected';
  static const String failed = 'failed';

  /// 审核态（未公开）：广场不曝光、只有任务参与方读得到，游客不得发起请求。
  static bool isAuditState(String? status) =>
      status == pendingReview || status == rejected;

  static String label(String? status) {
    switch (status) {
      case pendingReview:
        return '待审核';
      case rejected:
        return '审核未通过';
      case open:
        return '待接单';
      case inProgress:
        return '进行中';
      case completed:
        return '已完成';
      case closed:
        return '已关闭';
      case selected:
        return '已选定';
      case failed:
        return '已失败';
      default:
        return '未知';
    }
  }
}

/// 征集任务模型
class DemandTask {
  final int? demandId;
  final String? demandNo;
  final int? clientId;
  final String? title;
  final int? genreId;
  final String? tags;
  final int? budget; // 分
  final DateTime? deadline;
  final String? requirement;
  final String? contactInfo;
  final int? totalEpisodes;
  final String? status;
  // 任务类型与源剧本（storyboard 类型由平台提供，供接单方评估）
  final String? taskType;
  final int? sourceWorkId;
  final String? sourceScriptUrl;
  final String? sourceScriptName;
  final String? sourceWorkTitle;
  final DateTime? createdAt;
  final String? clientName;
  // 接单制
  final int? acceptedCreatorId;
  final DateTime? acceptedAt;
  final int? durationHours;
  final DateTime? dueAt;
  final int? isOverdue;
  // 当前活动轮：roundPauseAt 非空表示交付审核已冻结本轮计时（dueAt 要等审核结束才补回顺延）
  final String? roundStatus;
  final DateTime? roundPauseAt;
  final String? acceptedCreatorName;
  final String? failReason;
  final DateTime? failAt;
  // 平台审核（买方建单 → 运营审核）：rejected 时 auditRemark 即驳回原因
  final String? auditRemark;
  final DateTime? auditAt;

  const DemandTask({
    this.demandId,
    this.demandNo,
    this.clientId,
    this.title,
    this.genreId,
    this.tags,
    this.budget,
    this.deadline,
    this.requirement,
    this.contactInfo,
    this.totalEpisodes,
    this.status,
    this.createdAt,
    this.clientName,
    this.taskType,
    this.sourceWorkId,
    this.sourceScriptUrl,
    this.sourceScriptName,
    this.sourceWorkTitle,
    this.acceptedCreatorId,
    this.acceptedAt,
    this.durationHours,
    this.dueAt,
    this.isOverdue,
    this.roundStatus,
    this.roundPauseAt,
    this.acceptedCreatorName,
    this.failReason,
    this.failAt,
    this.auditRemark,
    this.auditAt,
  });

  /// 审核态（待审核 / 审核未通过）：不在广场曝光，仅参与方可见。
  bool get isInAudit => DemandStatus.isAuditState(status);

  /// 本轮计时是否处于审核暂停：暂停期间 dueAt 不再走动（审核耗时在恢复时补回），
  /// 因此列表/卡片不能继续按 dueAt 倒数，否则会显示成“已逾期”。
  bool get isTimerPaused => roundPauseAt != null && dueAt != null;

  /// 审核暂停期间的冻结剩余时长（= 暂停那一刻的剩余），未暂停返回 null。
  Duration? get frozenRemaining {
    if (!isTimerPaused) return null;
    final remain = dueAt!.difference(roundPauseAt!);
    return remain.isNegative ? Duration.zero : remain;
  }

  /// 审核暂停文案：区分 AI 审核中与人工验收，供徽章与倒计时条复用。
  String get timerPauseLabel =>
      roundStatus == 'ai_reviewing' ? 'AI审核中·计时已暂停' : '验收中·计时已暂停';

  /// 买方能否编辑重交：仅审核态可改，审核通过后只能走平台（后端同口径再校验）。
  bool get isEditableByPublisher => isInAudit;

  /// 接单制状态文案；审核态优先，其次逾期优先于进行中展示。
  String get statusLabel {
    // 审核态先于逾期判定：未通过审核的单根本没进广场，谈不上逾期
    if (isInAudit) return DemandStatus.label(status);
    if (isOverdue == 1) return '已逾期';
    switch (status) {
      case 'open':
        return '待接单';
      case 'in_progress':
        return '进行中';
      case 'completed':
        return '已完成';
      case 'selected':
        return '已选定';
      case 'closed':
        return '已关闭';
      case 'failed':
        return '已失败';
      default:
        return '未知';
    }
  }

  factory DemandTask.fromJson(Map<String, dynamic> json) {
    return DemandTask(
      demandId: (json['demandId'] as num?)?.toInt(),
      demandNo: json['demandNo'] as String?,
      clientId: (json['clientId'] as num?)?.toInt(),
      title: json['title'] as String?,
      genreId: (json['genreId'] as num?)?.toInt(),
      tags: json['tags'] as String?,
      budget: (json['budget'] as num?)?.toInt(),
      deadline: _parseDateTime(json['deadline']),
      requirement: json['requirement'] as String?,
      contactInfo: json['contactInfo'] as String?,
      totalEpisodes: (json['totalEpisodes'] as num?)?.toInt(),
      status: json['status'] as String?,
      taskType: json['taskType'] as String?,
      sourceWorkId: (json['sourceWorkId'] as num?)?.toInt(),
      sourceScriptUrl: json['sourceScriptUrl'] as String?,
      sourceScriptName: json['sourceScriptName'] as String?,
      sourceWorkTitle: json['sourceWorkTitle'] as String?,
      createdAt: _parseDateTime(json['createdAt']),
      clientName: json['clientName'] as String?,
      acceptedCreatorId: (json['acceptedCreatorId'] as num?)?.toInt(),
      acceptedAt: _parseDateTime(json['acceptedAt']),
      durationHours: (json['durationHours'] as num?)?.toInt(),
      dueAt: _parseDateTime(json['dueAt']),
      isOverdue: (json['overdue'] as num?)?.toInt() ??
          (json['isOverdue'] as num?)?.toInt(),
      roundStatus: json['roundStatus'] as String?,
      roundPauseAt: _parseDateTime(json['roundPauseAt']),
      acceptedCreatorName: json['acceptedCreatorName'] as String?,
      failReason: json['failReason'] as String?,
      failAt: _parseDateTime(json['failAt']),
      auditRemark: json['auditRemark'] as String?,
      auditAt: _parseDateTime(json['auditAt']),
    );
  }

  Map<String, dynamic> toJson() => {
        'title': title,
        'genreId': genreId,
        'budget': budget,
        'deadline': deadline != null ? AppTime.formatDate(deadline) : null,
        'requirement': requirement,
        'contactInfo': contactInfo,
        'tags': tags,
        'totalEpisodes': totalEpisodes,
        'durationHours': durationHours,
      };
}

/// 分镜任务的源剧本（接单前评估用）：作品源给全本章节，文件源给相对地址与文件名，两者可并存。
class SourceScript {
  final int? demandId;
  final String? taskType;
  final String? title;
  final String? authorName;
  final int? episodeCount;
  final int? wordCount;
  final String? summary;
  final List<DeliverableChapter> chapters;
  final String? fileUrl;
  final String? fileName;

  const SourceScript({
    this.demandId,
    this.taskType,
    this.title,
    this.authorName,
    this.episodeCount,
    this.wordCount,
    this.summary,
    this.chapters = const [],
    this.fileUrl,
    this.fileName,
  });

  bool get hasWork => title != null || chapters.isNotEmpty;
  bool get hasFile => (fileUrl?.isNotEmpty ?? false);

  factory SourceScript.fromMap(Map<String, dynamic> m) {
    final work = m['work'];
    final rows = m['chapters'];
    final chapters = <DeliverableChapter>[];
    if (rows is List) {
      for (final r in rows) {
        if (r is Map<String, dynamic>)
          chapters.add(DeliverableChapter.fromJson(r));
      }
    }
    final wm = work is Map<String, dynamic> ? work : const <String, dynamic>{};
    return SourceScript(
      demandId: (m['demandId'] as num?)?.toInt(),
      taskType: m['taskType'] as String?,
      title: wm['title'] as String?,
      authorName: wm['authorName'] as String?,
      episodeCount: (wm['episodeCount'] as num?)?.toInt(),
      wordCount: (wm['wordCount'] as num?)?.toInt(),
      summary: wm['summary'] as String?,
      chapters: chapters,
      fileUrl: m['fileUrl'] as String?,
      fileName: m['fileName'] as String?,
    );
  }
}

// ==================== 工具函数 ====================

DateTime? _parseDateTime(dynamic value) => AppTime.parse(value);

/// 格式化日期
String formatDate(DateTime? dt) => AppTime.formatDate(dt);

/// 格式化日期时间
String formatDateTime(DateTime? dt) => AppTime.formatDateTime(dt);

// ==================== 验收轮次模型 ====================

class DemandStage {
  final int? stageId;
  final int? demandId;
  final int? stageOrder;
  final int? episodeTo;
  final int? amount; // 分
  final String? status; // pending/ai_reviewing/submitted/approved/rejected
  final String? deliverableDesc;
  final String? deliverableUrl;
  final DateTime? submittedAt;
  final DateTime? reviewedAt;
  final String? rejectReason;
  final int? releaseFlag;
  // 逐轮独立计时
  final int? durationDays;
  final int? durationHours;
  final DateTime? startedAt;
  final DateTime? dueAt;
  final int? isOverdue;
  // 交付作品与延期
  final int? workId;
  final String? workTitle;

  /// 关联作品的书城状态；任务验收不会修改该状态。
  final String? workShelfStatus;
  // AI 审核（提交后、人工验收前的自动前置门）
  final int? aiScore;
  final String? aiResult;
  final DateTime? aiReviewedAt;
  final String?
      extendStatus; // null=无申请 / pending / approved / rejected（最近一次快照）
  final int? extendDays;
  final int? extendHours;
  final String? extendReason;
  final DateTime? extendAppliedAt;

  const DemandStage({
    this.stageId,
    this.demandId,
    this.stageOrder,
    this.episodeTo,
    this.amount,
    this.status,
    this.deliverableDesc,
    this.deliverableUrl,
    this.submittedAt,
    this.reviewedAt,
    this.rejectReason,
    this.releaseFlag,
    this.durationDays,
    this.durationHours,
    this.startedAt,
    this.dueAt,
    this.isOverdue,
    this.workId,
    this.workTitle,
    this.workShelfStatus,
    this.extendStatus,
    this.extendDays,
    this.extendHours,
    this.extendReason,
    this.extendAppliedAt,
    this.aiScore,
    this.aiResult,
    this.aiReviewedAt,
  });

  factory DemandStage.fromJson(Map<String, dynamic> json) {
    return DemandStage(
      stageId: (json['stageId'] as num?)?.toInt(),
      demandId: (json['demandId'] as num?)?.toInt(),
      stageOrder: (json['stageOrder'] as num?)?.toInt(),
      episodeTo: (json['episodeTo'] as num?)?.toInt(),
      amount: (json['amount'] as num?)?.toInt(),
      status: json['status'] as String?,
      deliverableDesc: json['deliverableDesc'] as String?,
      deliverableUrl: json['deliverableUrl'] as String?,
      submittedAt: _parseDateTime(json['submittedAt']),
      reviewedAt: _parseDateTime(json['reviewedAt']),
      rejectReason: json['rejectReason'] as String?,
      releaseFlag: (json['releaseFlag'] as num?)?.toInt(),
      durationDays: (json['durationDays'] as num?)?.toInt(),
      durationHours: (json['durationHours'] as num?)?.toInt(),
      startedAt: _parseDateTime(json['startedAt']),
      dueAt: _parseDateTime(json['dueAt']),
      isOverdue: (json['overdue'] as num?)?.toInt() ??
          (json['isOverdue'] as num?)?.toInt(),
      workId: (json['workId'] as num?)?.toInt(),
      workTitle: json['workTitle'] as String?,
      workShelfStatus: json['workShelfStatus'] as String?,
      aiScore: (json['aiScore'] as num?)?.toInt(),
      aiResult: json['aiResult'] as String?,
      aiReviewedAt: _parseDateTime(json['aiReviewedAt']),
      extendStatus: json['extendStatus'] as String?,
      extendDays: (json['extendDays'] as num?)?.toInt(),
      extendHours: (json['extendHours'] as num?)?.toInt(),
      extendReason: json['extendReason'] as String?,
      extendAppliedAt: _parseDateTime(json['extendAppliedAt']),
    );
  }

  /// 状态标签文本
  String get statusLabel {
    switch (status) {
      case 'pending':
        return '待交付';
      case 'ai_reviewing':
        return 'AI审核中';
      case 'submitted':
        return '待审核';
      case 'approved':
        return '任务验收通过';
      case 'rejected':
        return '已驳回';
      default:
        return status ?? '';
    }
  }

  /// 本轮时限文案：按总小时数自动折算天数后展示。
  String get durationText {
    final total = (durationDays ?? 0) * 24 + (durationHours ?? 0);
    return formatDurationHours(total);
  }

  /// 绝对截止文案：“X月X日 HH:mm”；未激活返回 null。
  String? get absoluteDueText {
    if (dueAt == null) return null;
    final dt = AppTime.beijing(dueAt!);
    return '${dt.month}月${dt.day}日 '
        '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
  }

  /// 本轮是否处于审核暂停计时（AI审核中/待人工验收，审核耗时均不计入时限）。
  bool get isPausedForReview =>
      status == 'submitted' || status == 'ai_reviewing';

  /// 审核暂停期间的冻结剩余时长：剩余 = 本轮截止 − 计时冻结的那一刻。
  /// AI 审核中用提交时刻（dueAt 未动）；转人工验收时后端已把 AI 耗时补回 dueAt，
  /// 故用 aiReviewedAt，两段相加即整段审核时长，结果与提交那一刻的剩余一致。
  Duration? get frozenRemaining {
    if (!isPausedForReview || dueAt == null) return null;
    final pauseAt = status == 'ai_reviewing'
        ? (submittedAt ?? aiReviewedAt)
        : (aiReviewedAt ?? submittedAt);
    if (pauseAt == null) return null;
    final remain = dueAt!.difference(pauseAt);
    return remain.isNegative ? Duration.zero : remain;
  }

  /// 是否处于 AI 审核中（后台跑完前不可交付/不可验收/不可延期）。
  bool get isAiReviewing => status == 'ai_reviewing';

  /// AI 审核结论一行文案：分数 + 结果；未审核返回 null。
  String? get aiVerdictText {
    if (aiScore == null && aiReviewedAt == null) return null;
    if (aiScore == null) return 'AI审核：未评分（已转人工验收）';
    final pass = aiScore! >= 60;
    return 'AI审核：$aiScore分 · ${pass ? '通过，待平台验收' : '未通过，已自动打回'}';
  }

  /// 是否有待处理的延时申请（轮次行上的最近一次快照；完整历史见 DemandExtendApply）。
  bool get hasPendingExtend => extendStatus == 'pending';

  /// 延时申请量文案：统一按总小时数折算展示（兼容历史天+小时数据）。
  String get extendAskText =>
      formatDurationHours((extendDays ?? 0) * 24 + (extendHours ?? 0));

  /// 本轮是否已逾期（活动轮且当前时间超过 dueAt；待审核期间计时暂停不算逾期）。
  bool get isOverdueNow {
    if (isPausedForReview) return false;
    if (isOverdue == 1) return true;
    if (status == 'approved' || dueAt == null) return false;
    return DateTime.now().isAfter(dueAt!);
  }
}

/// 延时历史记录（一条动作一行，通过/驳回均保留）。
/// [applyType] 区分来源：request=创作者申请延时（待平台裁决），self=平台自主延时（写入即生效）。
class DemandExtendApply {
  final int? applyId;
  final int? demandId;
  final int? stageId;
  final int? stageOrder;
  final int? days;
  final int? hours;
  final String? reason;
  final String? status; // pending / approved / rejected
  final String? applyType; // request / self
  final DateTime? appliedAt;
  final DateTime? decidedAt;

  /// 本次动作生效后的轮次截止时间：自主延时/申请通过时有值，待处理与驳回为空
  final DateTime? dueAfter;

  const DemandExtendApply({
    this.applyId,
    this.demandId,
    this.stageId,
    this.stageOrder,
    this.days,
    this.hours,
    this.reason,
    this.status,
    this.applyType,
    this.appliedAt,
    this.decidedAt,
    this.dueAfter,
  });

  factory DemandExtendApply.fromJson(Map<String, dynamic> json) {
    return DemandExtendApply(
      applyId: (json['applyId'] as num?)?.toInt(),
      demandId: (json['demandId'] as num?)?.toInt(),
      stageId: (json['stageId'] as num?)?.toInt(),
      stageOrder: (json['stageOrder'] as num?)?.toInt(),
      days: (json['days'] as num?)?.toInt(),
      hours: (json['hours'] as num?)?.toInt(),
      reason: json['reason'] as String?,
      status: json['status'] as String?,
      applyType: json['applyType'] as String?,
      appliedAt: _parseDateTime(json['appliedAt']),
      decidedAt: _parseDateTime(json['decidedAt']),
      dueAfter: _parseDateTime(json['dueAfter']),
    );
  }

  bool get isPending => status == 'pending';

  /// 是否平台自主延时（无需审核，落记录即已生效）。
  bool get isSelf => applyType == 'self';

  /// 记录行前缀文案：自主延时 / 申请延时。
  String get sourceLabel => isSelf ? '自主延时' : '申请延时';

  /// 处理结果文案（自主延时没有审核环节，直接标已生效）。
  String get statusLabel {
    if (isSelf) return '已生效';
    switch (status) {
      case 'pending':
        return '待处理';
      case 'approved':
        return '已同意';
      case 'rejected':
        return '已拒绝';
      default:
        return status ?? '';
    }
  }

  /// 申请量文案：统一按总小时数折算展示（兼容历史天+小时数据）。
  String get askText => formatDurationHours((days ?? 0) * 24 + (hours ?? 0));

  /// 申请时间文案“X月X日 HH:mm”。
  String get appliedText {
    final dt = appliedAt != null ? AppTime.beijing(appliedAt!) : null;
    if (dt == null) return '';
    return '${dt.month}月${dt.day}日 '
        '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
  }

  /// 顺延后新截止文案“X月X日 HH:mm”（待处理/驳回无值，返回空串）。
  String get dueAfterText {
    final dt = dueAfter != null ? AppTime.beijing(dueAfter!) : null;
    if (dt == null) return '';
    return '${dt.month}月${dt.day}日 '
        '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
  }
}

/// 可交付作品（任务交付选择器：本人、明确未上架作品）。
class DeliverableWork {
  final int workId;
  final String? title;
  final String? status;
  final DateTime? updateTime;

  const DeliverableWork({
    required this.workId,
    this.title,
    this.status,
    this.updateTime,
  });

  factory DeliverableWork.fromJson(Map<String, dynamic> json) {
    return DeliverableWork(
      workId: (json['workId'] as num?)?.toInt() ?? 0,
      title: json['title'] as String?,
      status: json['status'] as String?,
      updateTime: _parseDateTime(json['updateTime']),
    );
  }

  /// 状态展示文案（交付选择器只展示 off_shelf 作品）。
  String get statusLabel {
    switch (status) {
      case 'draft':
        return '草稿';
      case 'reviewing':
        return '审核中';
      case 'rejected':
        return '审核驳回';
      case 'off_shelf':
        return '已下架';
      default:
        return status ?? '';
    }
  }
}

/// 源剧本与交付正文共用的一集（一章即一集，后端 episode_count 就是本表行数）。
///
/// readable=false 表示该集超出本轮 episodeTo、还没交上来，后端不下发正文；
/// 保留标题是为了让读者知道后面还剩几集。
class DeliverableChapter {
  final int chapterId;
  final int? chapterNo;
  final String? chapterTitle;
  final int? wordCount;
  final bool readable;
  final String? content;

  const DeliverableChapter({
    required this.chapterId,
    this.chapterNo,
    this.chapterTitle,
    this.wordCount,
    required this.readable,
    this.content,
  });

  factory DeliverableChapter.fromJson(Map<String, dynamic> json) {
    final raw = json['readable'];
    return DeliverableChapter(
      chapterId: (json['chapterId'] as num?)?.toInt() ?? 0,
      chapterNo: (json['chapterNo'] as num?)?.toInt(),
      chapterTitle: json['chapterTitle'] as String?,
      wordCount: (json['wordCount'] as num?)?.toInt(),
      // 后端下发布尔，这里同时兼容网关把 true 变成 1/'1'/'true' 的情况
      readable: raw == true || raw == 1 || raw == '1' || raw == 'true',
      content: json['content'] as String?,
    );
  }

  String get displayTitle => (chapterTitle?.isNotEmpty ?? false)
      ? chapterTitle!
      : '第${chapterNo ?? '?'}集';
}

/// 最终作品：需求方查看最后一轮交付的作品（正文仍只到本轮 episodeTo）。
///
/// 后端只在 `demand.status == completed` 且查的是最后一轮且该轮已验收通过时下发，
/// 其余情况直接报错（文案由页面原样透出，不在端上另编一套规则）。
class StageDeliverableView {
  final int workId;
  final String? title;
  final String? authorName;
  final int? episodeCount;
  final int? wordCount;
  final String? summary;
  final int? stageOrder;
  final int? episodeTo;
  final String? stageStatus;
  final String? deliverableDesc;
  final String? deliverableUrl;
  final int? aiScore;
  final List<DeliverableChapter> chapters;

  const StageDeliverableView({
    required this.workId,
    this.title,
    this.authorName,
    this.episodeCount,
    this.wordCount,
    this.summary,
    this.stageOrder,
    this.episodeTo,
    this.stageStatus,
    this.deliverableDesc,
    this.deliverableUrl,
    this.aiScore,
    this.chapters = const [],
  });

  factory StageDeliverableView.fromJson(Map<String, dynamic> json) {
    final raw = json['chapters'];
    return StageDeliverableView(
      workId: (json['workId'] as num?)?.toInt() ?? 0,
      title: json['title'] as String?,
      authorName: json['authorName'] as String?,
      episodeCount: (json['episodeCount'] as num?)?.toInt(),
      wordCount: (json['wordCount'] as num?)?.toInt(),
      summary: json['summary'] as String?,
      stageOrder: (json['stageOrder'] as num?)?.toInt(),
      episodeTo: (json['episodeTo'] as num?)?.toInt(),
      stageStatus: json['stageStatus'] as String?,
      deliverableDesc: json['deliverableDesc'] as String?,
      deliverableUrl: json['deliverableUrl'] as String?,
      aiScore: (json['aiScore'] as num?)?.toInt(),
      chapters: raw is List
          ? raw
              .whereType<Map>()
              .map(
                  (e) => DeliverableChapter.fromJson(Map<String, dynamic>.from(e)))
              .toList()
          : const [],
    );
  }

  /// 可见（已下发正文）的集数。
  int get readableCount => chapters.where((c) => c.readable).length;
}
