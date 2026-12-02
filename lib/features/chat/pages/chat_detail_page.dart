import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/providers/auth_providers.dart';
import '../../../core/router/route_paths.dart';
import '../../../core/services/realtime_socket.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/utils/avatar_url.dart';
import '../../../core/widgets/app_toast.dart';
import '../../../shared/widgets/common_views.dart';
import '../../trade/data/trade_models.dart';
import '../../trade/data/trade_providers.dart';
import '../../user_center/data/paged_data.dart';
import '../data/chat_models.dart';
import '../data/chat_providers.dart';
import '../widgets/negotiation_status_bar.dart';
import '../widgets/order_message_bubble.dart';
import '../widgets/quote_input_card.dart';
import '../widgets/quote_message_bubble.dart';
import '../widgets/trade_template_sheet.dart';

/// 聊天详情页（分工条目 7）
///
/// 顶部 AppBar 显示对方昵称 + 业务信息。
/// 消息列表：我方右侧蓝色气泡，对方左侧灰色气泡，系统消息居中灰色小字。
/// 底部输入区：文本输入框 + 发送按钮。
/// 已结束会话显示"会话已结束" + "重新打开"按钮。
class ChatDetailPage extends ConsumerStatefulWidget {
  const ChatDetailPage({super.key, required this.sessionId});

  final int sessionId;

  @override
  ConsumerState<ChatDetailPage> createState() => _ChatDetailPageState();
}

class _ChatDetailPageState extends ConsumerState<ChatDetailPage> {
  final _inputController = TextEditingController();
  final _amountController = TextEditingController();
  final _scrollController = ScrollController();
  bool _isSending = false;
  int? _lastSentAmount; // 上次发送的报价金额（分），用于判断金额是否变化
  _TradeContext? _tradeContext; // 交易会话上下文
  Quote? _latestQuote; // 最新报价（顶部议价栏展示的金额来源）
  ChatMessage? _quotedMessage; // 待引用的消息（输入框上方引用条展示）
  StreamSubscription<RealtimeEvent>? _realtimeSub;

  @override
  void initState() {
    super.initState();
    // 输入文字或修改金额后立即刷新发送按钮可用态
    _inputController.addListener(_onInputChanged);
    _amountController.addListener(_onInputChanged);
    // 长连接 chat 帧到达即刷新消息并标记已读，页面停留时无需手动重进
    _realtimeSub = ref.read(realtimeSocketProvider).events.listen((event) {
      if (!mounted) return;
      // 重连补拉：断线期间积压的报价变化与消息不能靠下一轮手动重进兜底
      if (event.type != 'chat' && event.type != 'reconnect') return;
      if (event.type == 'chat') {
        final sessionId = event.payload['sessionId'];
        if (sessionId is! num || sessionId.toInt() != widget.sessionId) return;
      }
      ref.invalidate(messagesProvider(widget.sessionId));
      // 报价/议价/接受都随 [报价]/[议价]/[订单] 系统消息推 chat 帧，
      // 顶部议价栏（latestQuoteProvider）必须同帧刷新，否则横幅停在旧状态
      final inquiryId = _tradeContext?.inquiryId;
      if (inquiryId != null) {
        ref.invalidate(latestQuoteProvider(inquiryId));
      }
      _markAsRead();
    });
    // 进入页面时标记已读
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _markAsRead();
    });
  }

  void _onInputChanged() {
    if (!mounted) return;
    // QuoteInputCard 会在自身 build 中回填最新报价金额，同步触发的监听不能直接 setState
    final phase = SchedulerBinding.instance.schedulerPhase;
    if (phase == SchedulerPhase.persistentCallbacks ||
        phase == SchedulerPhase.midFrameMicrotasks) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() {});
      });
      return;
    }
    setState(() {});
  }

  @override
  void dispose() {
    _realtimeSub?.cancel();
    _inputController.removeListener(_onInputChanged);
    _amountController.removeListener(_onInputChanged);
    _inputController.dispose();
    _amountController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _markAsRead() async {
    try {
      final repo = ref.read(chatRepositoryProvider);
      await repo.markRead(widget.sessionId);
      // 刷新未读计数
      ref.invalidate(chatUnreadCountProvider);
    } catch (_) {
      // 静默处理
    }
  }

  /// 长按消息在按点浮出 QQ/微信式气泡菜单：引用（任意未撤回普通消息）+ 撤回（本人 2 分钟内文本）。
  /// 撤回窗口客户端预判，最终以后端裁决为准。
  Future<void> _showMessageMenu(Offset position, ChatMessage message) async {
    final createdAt = message.createdAt;
    final within = createdAt != null &&
        DateTime.now().difference(createdAt) <= const Duration(minutes: 2);
    final canRecall = message.isMine(_currentUserId()) &&
        message.msgType == MessageType.text &&
        !message.recalled;
    final Size screen = MediaQuery.of(context).size;
    final selected = await showMenu<String>(
      context: context,
      position: RelativeRect.fromLTRB(
        position.dx,
        position.dy - 12,
        screen.width - position.dx,
        screen.height - position.dy,
      ),
      items: [
        const PopupMenuItem<String>(
          value: 'quote',
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.reply, size: 18),
              SizedBox(width: 8),
              Text('引用'),
            ],
          ),
        ),
        if (canRecall)
          PopupMenuItem<String>(
            value: within ? 'recall' : null,
            enabled: within,
            child: Text(within ? '撤回' : '撤回(超2分钟)'),
          ),
      ],
    );
    if (!mounted || selected == null) return;
    if (selected == 'quote') {
      setState(() => _quotedMessage = message);
    } else if (selected == 'recall') {
      _recallMessage(message);
    }
  }

  int _currentUserId() =>
      ref.read(authControllerProvider).user?.userId ?? 0;

  Future<void> _recallMessage(ChatMessage message) async {
    try {
      await ref
          .read(chatRepositoryProvider)
          .recallMessage(widget.sessionId, message.messageId);
      ref.invalidate(messagesProvider(widget.sessionId));
      if (mounted) showAppToast(context, '消息已撤回');
    } catch (e) {
      if (mounted) showAppToast(context, '撤回失败：$e');
    }
  }

  /// 发送按钮可用条件：有文字，或（TRADE 会话）金额与顶部价格不同可单独发起报价/议价。
  bool get _canSendMessage {
    if (_isSending) return false;
    if (_inputController.text.trim().isNotEmpty) return true;
    final ctx = _tradeContext;
    if (ctx == null) return false;
    // 已成交后不再允许改价
    if (_latestQuote?.status == 'accepted') return false;
    final int? amountFen = _parseAmountFen(_amountController.text.trim());
    if (amountFen == null) return false;
    return amountFen != _quoteBaseline(ctx);
  }

  /// 金额变化基准：优先取顶部议价栏的最新报价，无报价时取询盘预算。
  int? _quoteBaseline(_TradeContext ctx) =>
      _latestQuote?.amount ?? _lastSentAmount ?? ctx.budget;

  Future<void> _sendMessage() async {
    if (_isSending) return;
    final ctx = _tradeContext;
    final content = _inputController.text.trim();
    final int? newAmountFen = _parseAmountFen(_amountController.text.trim());
    final bool amountChanged = ctx != null &&
        _latestQuote?.status != 'accepted' &&
        newAmountFen != null &&
        newAmountFen != _quoteBaseline(ctx);

    // 既没有文字、金额也没变化：无可发送内容
    if (content.isEmpty && !amountChanged) {
      showAppToast(context, '请输入消息内容，或修改上方金额后发送议价');
      return;
    }

    setState(() => _isSending = true);
    try {
      // 金额变化时先发送报价/议价；此时即使没有文字，也单独完成一次议价
      if (amountChanged) {
        final repo = ref.read(tradeRepositoryProvider);
        final quote = Quote(
          inquiryId: ctx.inquiryId,
          amount: newAmountFen,
          // 无版权询盘不带授权类型：直接透传空值，后端沿用询盘口径，不注入默认脏数据
          licenseType: ctx.licenseType,
          role: ctx.isSeller ? 'seller' : 'buyer',
        );
        if (ctx.isSeller) {
          await repo.appCreateQuote(quote);
        } else {
          await repo.appCounterOffer(quote);
        }
        _lastSentAmount = newAmountFen;
        ref.invalidate(latestQuoteProvider(ctx.inquiryId));
        // 报价接口会生成 [报价]/[议价] 系统消息卡片，刷新列表
        ref.invalidate(messagesProvider(widget.sessionId));
      }

      if (content.isNotEmpty) {
        final chatRepo = ref.read(chatRepositoryProvider);
        await chatRepo.sendMessage(widget.sessionId, content,
            quoteMessageId: _quotedMessage?.messageId);
        _inputController.clear();
        if (_quotedMessage != null) setState(() => _quotedMessage = null);
        // 刷新消息列表
        ref.invalidate(messagesProvider(widget.sessionId));
        // 标记已读
        await _markAsRead();
      } else if (ctx != null && mounted) {
        showAppToast(context, ctx.isSeller ? '报价已发送' : '议价已发送');
      }
    } catch (e) {
      if (mounted) {
        showAppToast(context, '发送失败：$e');
      }
    } finally {
      if (mounted) setState(() => _isSending = false);
    }
  }

  int? _parseAmountFen(String text) {
    if (text.isEmpty) return null;
    final yuan = double.tryParse(text);
    if (yuan == null || yuan <= 0) return null;
    return (yuan * 100).round();
  }

  Future<void> _reopenSession() async {
    try {
      final repo = ref.read(chatRepositoryProvider);
      await repo.reopenSession(widget.sessionId);
      // 刷新消息列表与会话状态（重开后顶部状态须同步为正常会话）
      ref.invalidate(messagesProvider(widget.sessionId));
      ref.invalidate(sessionDetailProvider(widget.sessionId));
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('操作失败：$e')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final authState = ref.watch(authControllerProvider);
    final currentUserId = authState.user?.userId ?? 0;
    final messagesAsync = ref.watch(messagesProvider(widget.sessionId));
    final sessionAsync = ref.watch(sessionDetailProvider(widget.sessionId));

    // 提取会话信息
    final isTrade = sessionAsync.whenOrNull(
      data: (s) => s.session.sessionType == SessionType.trade,
    ) ?? false;
    final isDemand = sessionAsync.whenOrNull(
      data: (s) => s.session.sessionType == SessionType.demand,
    ) ?? false;
    final demandId = sessionAsync.whenOrNull(
      data: (s) => s.session.businessId,
    );
    final inquiryId = sessionAsync.whenOrNull(
      data: (s) => s.session.inquiryId,
    );

    // 顶部议价栏展示的金额来源：最新报价，无报价时回退询盘预算
    Quote? latestQuote;
    if (isTrade && inquiryId != null) {
      latestQuote = ref.watch(latestQuoteProvider(inquiryId)).valueOrNull;
    }
    _latestQuote = latestQuote;

    // 对 TRADE 会话，加载询盘以确定买卖角色 + 预算/授权类型
    bool isBuyer = false;
    bool isSeller = false;
    int? budget;
    String? licenseType;
    if (isTrade && inquiryId != null) {
      final inquiryAsync = ref.watch(inquiryDetailProvider(inquiryId));
      inquiryAsync.whenOrNull(
        data: (inquiry) {
          isBuyer = inquiry.buyerId == currentUserId;
          isSeller = inquiry.sellerId == currentUserId;
          budget = inquiry.budget;
          licenseType = inquiry.licenseType;
          // 缓存交易上下文供发送消息时使用
          _tradeContext = _TradeContext(
            inquiryId: inquiryId,
            isBuyer: isBuyer,
            isSeller: isSeller,
            licenseType: licenseType,
            budget: budget,
          );
        },
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: _buildTitle(sessionAsync),
        backgroundColor: Colors.white,
        foregroundColor: Colors.black,
        elevation: 0.5,
        actions: [
          // 任务会话：右上角跳转任务详情
          if (isDemand && demandId != null)
            IconButton(
              icon: const Icon(Icons.assignment_outlined),
              tooltip: '查看任务详情',
              onPressed: () => context.push(RoutePath.demandDetailUrl(demandId)),
            ),
          // 交易会话：右上角跳转询盘详情
          if (isTrade && inquiryId != null)
            IconButton(
              icon: const Icon(Icons.receipt_long_outlined),
              tooltip: '查看询盘详情',
              onPressed: () => context.push('${RoutePath.inquiryDetail}?id=$inquiryId'),
            ),
        ],
      ),
      body: Column(
        children: [
          // 顶部议价状态栏（仅 TRADE 会话显示）
          if (isTrade && inquiryId != null)
            NegotiationStatusBar(
              inquiryId: inquiryId,
              currentUserId: currentUserId,
              isBuyer: isBuyer,
              isSeller: isSeller,
              budget: budget,
            ),
          // 消息列表
          Expanded(child: _buildMessageList(messagesAsync, currentUserId)),
          // 底部报价输入卡片（仅 TRADE 会话显示）
          if (isTrade && inquiryId != null)
            QuoteInputCard(
              inquiryId: inquiryId,
              amountController: _amountController,
              budget: budget,
            ),
          // 输入区（TRADE 会话用定型文按钮，ADMIN 会话用文本输入）
          _buildInputArea(sessionAsync, messagesAsync, isTrade, inquiryId, isBuyer, isSeller, licenseType),
        ],
      ),
    );
  }

  Widget _buildTitle(AsyncValue<ChatSessionWithPeer> sessionAsync) {
    final peerName = sessionAsync.whenOrNull(data: (s) => s.peerName);
    final subtitle = sessionAsync.whenOrNull(
      data: (s) => _sessionSourceLabel(s.session),
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(peerName ?? '聊天', style: const TextStyle(fontSize: 17)),
        if (subtitle != null)
          Text(subtitle,
              style: const TextStyle(fontSize: 11, color: Colors.grey),
              maxLines: 1, overflow: TextOverflow.ellipsis),
      ],
    );
  }

  /// 根据会话类型与业务名称生成来源描述小字，显示具体是哪个交易/任务。
  String _sessionSourceLabel(ChatSession session) {
    final name = session.businessName;
    switch (session.sessionType) {
      case SessionType.trade:
        if (name != null && name.isNotEmpty) return '交易：《$name》';
        return '交易沟通';
      case SessionType.demand:
        if (name != null && name.isNotEmpty) return '任务：《$name》';
        return '任务沟通';
      case SessionType.admin:
      case SessionType.chat:
        if (name != null && name.isNotEmpty) return name;
        return '平台客服';
      default:
        if (name != null && name.isNotEmpty) return name;
        return '会话沟通';
    }
  }

  Widget _buildMessageList(
    AsyncValue<PagedData<ChatMessage>> messagesAsync,
    int currentUserId,
  ) {
    return messagesAsync.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text('加载失败：$e', style: const TextStyle(color: AppColors.text3)),
            const SizedBox(height: 16),
            ElevatedButton(
              onPressed: () => ref.invalidate(messagesProvider(widget.sessionId)),
              child: const Text('重试'),
            ),
          ],
        ),
      ),
      data: (pagedData) {
        if (pagedData.isEmpty) {
          return const EmptyView(message: '暂无消息，开始聊天吧');
        }
        return ListView.builder(
          controller: _scrollController,
          reverse: true, // 最新消息在底部
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 16),
          itemCount: pagedData.list.length,
          itemBuilder: (context, index) {
            // 倒序遍历，让最新消息在最下面
            final message = pagedData.list[pagedData.list.length - 1 - index];
            // 报价/议价类系统消息渲染为卡片
            if (QuoteMessageBubble.isQuoteMessage(message)) {
              return QuoteMessageBubble(message: message);
            }
            // 成交订单系统消息：可点击跳转订单详情（JSON 无效时回落为普通系统消息）
            if (OrderMessageBubble.isOrderMessage(message) &&
                OrderMessageBubble.parse(message) != null) {
              return OrderMessageBubble(message: message);
            }
            final bubble = _MessageBubble(
              message: message,
              isMine: message.isMine(currentUserId),
            );
            // 普通未撤回消息长按可引用；本人文本另含撤回
            if (message.isSystem || message.recalled) {
              return bubble;
            }
            return GestureDetector(
              onLongPressStart: (details) =>
                  _showMessageMenu(details.globalPosition, message),
              child: bubble,
            );
          },
        );
      },
    );
  }

  Widget _buildInputArea(
    AsyncValue<ChatSessionWithPeer> sessionAsync,
    AsyncValue<PagedData<ChatMessage>> messagesAsync,
    bool isTrade,
    int? inquiryId,
    bool isBuyer,
    bool isSeller,
    String? licenseType,
  ) {
    // 从会话详情判断是否已结束
    final isClosed = sessionAsync.whenOrNull(
      data: (s) => s.session.isClosed,
    ) ?? false;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: const BoxDecoration(
        color: AppColors.card,
        border: Border(top: BorderSide(color: AppColors.divider)),
      ),
      child: SafeArea(
        child: isClosed
            ? _buildClosedSessionBar()
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (_quotedMessage != null) _buildQuoteBar(),
                  if (isTrade)
                    _buildTradeInputArea(inquiryId, isBuyer, isSeller, licenseType)
                  else
                    _buildInputRow(),
                ],
              ),
      ),
    );
  }

  /// 输入框上方的引用预览条：展示被引消息摘要，可点 X 取消。
  Widget _buildQuoteBar() {
    final q = _quotedMessage!;
    final who = q.isMine(_currentUserId()) ? '我' : (q.senderName ?? '对方');
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: AppColors.fill,
        borderRadius: BorderRadius.circular(8),
        border: Border(left: BorderSide(color: AppColors.primary, width: 3)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              '$who：${q.content}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12, color: AppColors.text2),
            ),
          ),
          IconButton(
            icon: const Icon(Icons.close, size: 16),
            tooltip: '取消引用',
            onPressed: () => setState(() => _quotedMessage = null),
          ),
        ],
      ),
    );
  }

  /// TRADE 会话输入区：左下角圆角「定型文」按钮（附加功能）+ 自由打字输入行
  Widget _buildTradeInputArea(
    int? inquiryId,
    bool isBuyer,
    bool isSeller,
    String? licenseType,
  ) {
    return Row(
      children: [
        // 左下角圆角「定型文」按钮：打开定型文选择面板（保留为附加功能）
        Padding(
          padding: const EdgeInsets.only(right: 8),
          child: TextButton.icon(
            onPressed: () {
              TradeTemplateSheet.show(
                context,
                sessionId: widget.sessionId,
                inquiryId: inquiryId ?? 0,
                isBuyer: isBuyer,
                isSeller: isSeller,
                licenseType: licenseType,
                onSent: () {
                  // 发送成功后刷新消息列表
                  ref.invalidate(messagesProvider(widget.sessionId));
                },
              );
            },
            icon: const Icon(Icons.notes, size: 18),
            label: const Text('定型文'),
            style: TextButton.styleFrom(
              foregroundColor: AppColors.text1,
              backgroundColor: AppColors.primary.withOpacity(0.08),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(20),
              ),
            ),
          ),
        ),
        // 自由打字输入行（与非交易会话同款：TextField + 发送）
        Expanded(child: _buildInputRow()),
      ],
    );
  }

  Widget _buildClosedSessionBar() {
    return Row(
      children: [
        const Expanded(
          child: Text(
            '会话已结束',
            style: TextStyle(color: AppColors.text3),
          ),
        ),
        TextButton(
          onPressed: _reopenSession,
          child: const Text('重新打开'),
        ),
      ],
    );
  }

  Widget _buildInputRow() {
    return Row(
      children: [
        Expanded(
          child: TextField(
            controller: _inputController,
            decoration: const InputDecoration(
              hintText: '输入消息...',
              border: OutlineInputBorder(
                borderRadius: BorderRadius.all(Radius.circular(20)),
              ),
              contentPadding: EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            ),
            maxLines: 4,
            minLines: 1,
            textInputAction: TextInputAction.send,
            onSubmitted: (_) => _sendMessage(),
          ),
        ),
        const SizedBox(width: 8),
        IconButton(
          // 有文字可发消息；无文字但金额与顶部价格不同则单独发议价
          onPressed: _canSendMessage ? _sendMessage : null,
          tooltip: _canSendMessage ? '发送' : '输入消息，或修改上方金额后发送议价',
          icon: _isSending
              ? const SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Icon(
                  Icons.send,
                  color: _canSendMessage ? AppColors.primary : AppColors.text3,
                ),
        ),
      ],
    );
  }
}

/// 交易会话上下文（缓存询盘ID和角色信息，供发送消息时判断是否需要更新报价）
class _TradeContext {
  final int inquiryId;
  final bool isBuyer;
  final bool isSeller;
  final String? licenseType;
  final int? budget; // 分，无报价时作为顶栏展示金额与议价基准

  const _TradeContext({
    required this.inquiryId,
    required this.isBuyer,
    required this.isSeller,
    this.licenseType,
    this.budget,
  });
}

/// 消息气泡
class _MessageBubble extends StatelessWidget {
  const _MessageBubble({
    required this.message,
    required this.isMine,
  });

  final ChatMessage message;
  final bool isMine;

  @override
  Widget build(BuildContext context) {
    if (message.recalled) {
      return _buildRecalledNotice();
    }
    if (message.isSystem) {
      return _buildSystemMessage();
    }
    return _buildChatBubble(context);
  }

  /// 已撤回消息：双方可见的居中占位提示，不展示原内容
  Widget _buildRecalledNotice() {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Center(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          decoration: BoxDecoration(
            color: AppColors.fill,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Text(
            isMine ? '你撤回了一条消息' : '对方撤回了一条消息',
            style: const TextStyle(fontSize: 12, color: AppColors.text3),
          ),
        ),
      ),
    );
  }

  Widget _buildSystemMessage() {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Center(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          decoration: BoxDecoration(
            color: AppColors.fill,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Text(
            message.content,
            style: const TextStyle(fontSize: 12, color: AppColors.text3),
          ),
        ),
      ),
    );
  }

  Widget _buildChatBubble(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        mainAxisAlignment: isMine ? MainAxisAlignment.end : MainAxisAlignment.start,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (!isMine) _buildAvatar(context),
          const SizedBox(width: 8),
          Flexible(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: isMine ? AppColors.primary : AppColors.fill,
                borderRadius: BorderRadius.only(
                  topLeft: const Radius.circular(12),
                  topRight: const Radius.circular(12),
                  bottomLeft: Radius.circular(isMine ? 12 : 4),
                  bottomRight: Radius.circular(isMine ? 4 : 12),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (message.quoteMessageId != null) _buildQuoteBlock(),
                  if (message.quoteMessageId != null) const SizedBox(height: 6),
                  Text(
                    message.content,
                    style: TextStyle(
                      color: isMine ? Colors.white : AppColors.text1,
                      fontSize: 15,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 8),
          if (isMine) _buildAvatar(context),
        ],
      ),
    );
  }

  /// 气泡内引用块：昵称+摘要一行；被引原文已撤回时只显示占位文案。
  Widget _buildQuoteBlock() {
    final text = message.quoteRecalled
        ? '原消息已撤回'
        : '${message.quoteSender ?? '引用'}：${message.quoteText ?? ''}';
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: (isMine ? Colors.white : AppColors.card).withOpacity(0.25),
        borderRadius: BorderRadius.circular(6),
        border: Border(left: BorderSide(
            color: isMine ? Colors.white70 : AppColors.text3, width: 2)),
      ),
      child: Text(
        text,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 12,
          color: isMine ? Colors.white70 : AppColors.text2,
        ),
      ),
    );
  }

  Widget _buildAvatar(BuildContext context) {
    // 脏数据头像（非 http/相对路径）回退到发送者名字首字符
    final avatarUrlText = avatarUrl(message.senderAvatar);
    final avatar = CircleAvatar(
      radius: 16,
      backgroundColor: AppColors.primary.withOpacity(0.1),
      // foregroundImage 加载失败时不绘制，首字符底衬自然露出
      foregroundImage: avatarUrlText.isEmpty ? null : NetworkImage(avatarUrlText),
      child: Text(
        (message.senderName == null || message.senderName!.isEmpty)
            ? '?'
            : message.senderName!.characters.first,
        style: const TextStyle(fontSize: 12, color: AppColors.text1),
      ),
    );
    if (message.senderId <= 0) return avatar;
    // 点击头像进入发送者个人主页（自己则进入自己的主页）
    return GestureDetector(
      onTap: () => context.push(RoutePath.userProfileUrl(message.senderId)),
      child: avatar,
    );
  }
}
