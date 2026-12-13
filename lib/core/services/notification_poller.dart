import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../features/chat/data/chat_providers.dart';
import '../../features/message/data/notification_landing.dart';
import '../../features/user_center/data/user_center_providers.dart';
import '../providers/auth_providers.dart';
import '../utils/app_time.dart';
import 'local_notifier.dart';
import 'realtime_socket.dart';

/// 会话期的消息通知轮询。
///
/// 登录后启动一个定时器，周期拉取最新一页消息，把「未读且上次未见过的消息」通过
/// [LocalNotifier] 弹成系统通知；退出登录即停止。仅 App 进程存活时有效（本地通知，
/// 非离线推送），与消息页的前台轮询是两套独立机制、互不影响。
class NotificationPoller {
  NotificationPoller(this._ref);

  final Ref _ref;
  Timer? _timer;
  bool _polling = false;

  /// 已经处理过（弹过或已读）的消息 id；重登后由 [start] 重置，避免补弹历史未读。
  final Set<int> _seen = {};

  static const Duration _interval = Duration(seconds: 30);

  /// 长连接可用时的兜底周期。事件帧已经能即时触发拉取，轮询只负责防漏。
  static const Duration _idleInterval = Duration(minutes: 5);

  static const int _pageSize = 10;

  /// 只有近 7 天内产生的通知才弹系统通知；更早的未读只留在消息中心。
  ///
  /// 长时间未登录后回来，积压的历史未读不该一次性涌进通知栏。
  static const Duration _popWindow = Duration(days: 7);

  StreamSubscription<RealtimeEvent>? _realtime;
  Duration _cadence = _interval;

  void start() {
    if (_timer != null) return;
    // 测试环境（flutter test 注入 FLUTTER_TEST=true）不启动周期性轮询，
    // 否则挂起的 Timer 会让 widget 测试报 "A Timer is still pending" 失败。
    if (Platform.environment['FLUTTER_TEST'] == 'true') return;
    _seen.clear();
    // 登录后申请一次通知权限（Android 13+）；已授权或低版本为无副作用调用。
    LocalNotifier.ensurePermission();
    _cadence = _interval;
    _timer = Timer.periodic(_cadence, (_) => _poll());
    // 启动后稍等再首拉，避开登录瞬间的多请求并发。
    Future<void>.delayed(const Duration(seconds: 3), _poll);
    _realtime ??= _ref.read(realtimeSocketProvider).events.listen(_onRealtime);
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
    _realtime?.cancel();
    _realtime = null;
  }

  /// 实时事件驱动：新消息立刻拉一次；链路状态变化时调整兜底轮询频率。
  void _onRealtime(RealtimeEvent event) {
    switch (event.type) {
      case 'connected':
        _applyCadence(connected: true);
        break;
      case 'disconnected':
        _applyCadence(connected: false);
        break;
      case 'reconnect':
        // 断线期间可能已经积压了消息，补拉而不是干等下一轮
        _applyCadence(connected: _ref.read(realtimeSocketProvider).isConnected);
        _poll();
        break;
      case 'notification':
        // 站内信/公告红点与弹通知同源，事件到达即刷新计数，不等下一轮兜底轮询
        _ref.invalidate(unreadCountProvider);
        _poll();
        break;
      case 'chat':
        // 会话未读只在聊天页刷新过，底部导航/会话列表的红点靠这里联动；
        // 聊天帧无需重拉站内信/公告列表。
        _ref.invalidate(chatUnreadCountProvider);
        break;
    }
  }

  void _applyCadence({required bool connected}) {
    final target = connected ? _idleInterval : _interval;
    if (_cadence == target || _timer == null) return;
    _cadence = target;
    _timer!.cancel();
    _timer = Timer.periodic(target, (_) => _poll());
  }

  /// 是否落在可弹窗的时间窗内。时间缺失或解析失败一律按「不弹」处理，
  /// 宁可少弹也不能把历史积压当成新消息弹出来。
  bool _withinPopWindow(String? createdAt) {
    final created = AppTime.parse(createdAt);
    if (created == null) return false;
    final age = DateTime.now().toUtc().difference(created.toUtc());
    return age <= _popWindow;
  }

  Future<void> _poll() async {
    if (_polling) return;
    if (!_ref.read(authControllerProvider).isAuthenticated) return;
    _polling = true;
    try {
      final page = await _ref.read(messageRepositoryProvider).list(
            pageNum: 1,
            pageSize: _pageSize,
            includeAnnouncements: true,
          );
      for (final item in page.list) {
        final id = item.messageId;
        final firstSeen = _seen.add(id);
        // 首拉只登记基线，对已存在的未读不补弹；之后仅对「新未读」弹窗。
        if (!firstSeen) continue;
        if (item.read) continue;
        if (!_withinPopWindow(item.createdAt)) continue;
        await LocalNotifier.show(
          id: id,
          title: item.title.isEmpty ? '新消息' : item.title,
          body: item.summary.isNotEmpty ? item.summary : (item.content ?? ''),
          // 点击横幅直达业务页；无落点的消息（公告等）只把 App 拉到前台。
          route: notificationLandingOf(item)?.location,
        );
      }
    } catch (_) {
      // 网络异常静默跳过，下一轮重试
    } finally {
      _polling = false;
    }
  }
}

/// 会话级单例：auth 变为已登录时启动轮询、退出时停止。
final notificationPollerProvider = Provider<NotificationPoller>((ref) {
  final poller = NotificationPoller(ref);
  ref.listen<bool>(
    authControllerProvider.select((s) => s.isAuthenticated),
    (previous, next) {
      if (next) {
        poller.start();
      } else {
        poller.stop();
      }
    },
  );
  ref.onDispose(poller.stop);
  return poller;
});
