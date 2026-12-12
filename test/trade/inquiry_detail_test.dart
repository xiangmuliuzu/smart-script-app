import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:script_app/core/providers/auth_providers.dart';
import 'package:script_app/core/theme/app_theme.dart';
import 'package:script_app/features/chat/data/chat_models.dart';
import 'package:script_app/features/chat/data/chat_providers.dart';
import 'package:script_app/features/chat/data/chat_repository.dart';
import 'package:script_app/features/trade/data/trade_models.dart';
import 'package:script_app/features/trade/data/trade_providers.dart';
import 'package:script_app/features/trade/data/trade_repository.dart';
import 'package:script_app/features/trade/pages/inquiry_detail_page.dart';
import 'package:script_app/models/user.dart';

void main() {
  final chatButton = find.ancestor(
    of: find.byIcon(Icons.chat_bubble_outline),
    matching: find.byWidgetPredicate((widget) => widget is FilledButton),
  );

  testWidgets('buyer closes the inquiry from a compact top-right menu',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 680);
    addTearDown(tester.view.reset);
    final repository = await _openInquiry(tester);
    final more = find.byTooltip('更多操作');
    final trigger = tester.getRect(more);
    expect(find.text('关闭询盘'), findsNothing);
    expect(find.text('等待对方接受询盘'), findsOneWidget);
    expect(tester.widget<FilledButton>(chatButton).onPressed, isNull);
    expect(
      tester.getRect(find.byType(AppBar)).contains(tester.getCenter(more)),
      isTrue,
    );

    final closeItem = find.byType(PopupMenuItem<bool>);
    Future<void> openMenu() async {
      await tester.tap(more);
      await tester.pumpAndSettle();
      expect(closeItem, findsOneWidget);
      expect(find.byType(Drawer), findsNothing);
      final item = tester.getRect(closeItem);
      expect(item.width, lessThan(220));
      expect(item.height, lessThan(60));
      expect(item.top, greaterThanOrEqualTo(trigger.bottom - 8));
      expect(item.right, greaterThan(trigger.left));
    }

    await openMenu();
    await tester.tapAt(const Offset(24, 200));
    await tester.pumpAndSettle();
    expect(closeItem, findsNothing);

    Future<void> askToClose() async {
      await openMenu();
      await tester.tap(find.text('关闭询盘'));
      await tester.pumpAndSettle();
      expect(closeItem, findsNothing);
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(repository.closedIds, isEmpty);
    }

    await askToClose();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(find.text('询盘详情'), findsOneWidget);
    expect(repository.closedIds, isEmpty);

    await askToClose();
    await tester.tap(find.widgetWithText(TextButton, '确认关闭'));
    await tester.pumpAndSettle();
    expect(repository.closedIds, [12]);
    expect(find.text('打开询盘'), findsOneWidget);
  });

  for (final status in [
    InquiryStatus.quoted,
    InquiryStatus.rejected,
    InquiryStatus.deal,
    InquiryStatus.closed,
  ]) {
    testWidgets('buyer menu follows inquiry status $status', (tester) async {
      await _openInquiry(tester, status: status);
      final canClose =
          status == InquiryStatus.quoted || status == InquiryStatus.rejected;
      expect(
        find.byTooltip('更多操作'),
        canClose ? findsOneWidget : findsNothing,
      );
      expect(find.text('关闭询盘'), findsNothing);
      final canChat =
          status == InquiryStatus.quoted || status == InquiryStatus.deal;
      expect(
        tester.widget<FilledButton>(chatButton).onPressed,
        canChat ? isNotNull : isNull,
      );
    });
  }

  testWidgets('seller actions stay above the full-width contact button',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 480);
    addTearDown(tester.view.reset);
    await _openInquiry(tester, userId: 2);
    expect(find.byTooltip('更多操作'), findsNothing);
    expect(find.text('关闭询盘'), findsNothing);
    expect(find.text('接受询盘后可联系对方'), findsOneWidget);
    expect(tester.widget<FilledButton>(chatButton).onPressed, isNull);
    final reject = find.widgetWithText(OutlinedButton, '拒绝');
    final accept = find.widgetWithText(FilledButton, '接受');
    final chatRect = tester.getRect(chatButton);
    final rejectRect = tester.getRect(reject);
    final acceptRect = tester.getRect(accept);
    expect(rejectRect.right, lessThan(acceptRect.left));
    expect(rejectRect.center.dy, acceptRect.center.dy);
    expect(chatRect.top, greaterThan(acceptRect.bottom));
    expect(chatRect.left, rejectRect.left);
    expect(chatRect.right, acceptRect.right);
    await tester.drag(
        find.byType(SingleChildScrollView), const Offset(0, -240));
    await tester.pumpAndSettle();
    expect(tester.getRect(chatButton), chatRect);
    expect(tester.getRect(reject), rejectRect);
    expect(tester.getRect(accept), acceptRect);
  });

  testWidgets('the contact button opens the trade chat when available',
      (tester) async {
    final chatRepository = _ChatRepository();
    await _openInquiry(
      tester,
      status: InquiryStatus.quoted,
      chatRepository: chatRepository,
    );
    expect(find.text('联系对方'), findsOneWidget);
    expect(tester.widget<FilledButton>(chatButton).onPressed, isNotNull);
    await tester.tap(chatButton);
    await tester.pumpAndSettle();
    expect(chatRepository.inquiryIds, [12]);
    expect(find.text('交易会话 31'), findsOneWidget);
  });
}

Future<_TradeRepository> _openInquiry(
  WidgetTester tester, {
  int userId = 1,
  String status = InquiryStatus.pending,
  _ChatRepository? chatRepository,
}) async {
  final repository = _TradeRepository(status);
  final router = GoRouter(routes: [
    GoRoute(
      path: '/',
      builder: (context, _) => Scaffold(
        body: TextButton(
          onPressed: () => context.push('/inquiry'),
          child: const Text('打开询盘'),
        ),
      ),
    ),
    GoRoute(
      path: '/inquiry',
      builder: (_, __) => const InquiryDetailPage(inquiryId: 12),
    ),
    GoRoute(
      path: '/chat/:sessionId',
      builder: (_, state) => Scaffold(
        body: Text('交易会话 ${state.pathParameters['sessionId']}'),
      ),
    ),
  ]);
  addTearDown(router.dispose);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        authControllerProvider.overrideWith((ref) => _AuthController(userId)),
        tradeRepositoryProvider.overrideWithValue(repository),
        if (chatRepository != null)
          chatRepositoryProvider.overrideWithValue(chatRepository),
      ],
      child: MaterialApp.router(routerConfig: router, theme: AppTheme.light),
    ),
  );
  await tester.tap(find.text('打开询盘'));
  await tester.pumpAndSettle();
  return repository;
}

class _ChatRepository extends Fake implements ChatRepository {
  final inquiryIds = <int>[];

  @override
  Future<ChatSessionWithPeer> createTradeSession(int inquiryId) async {
    inquiryIds.add(inquiryId);
    return const ChatSessionWithPeer(
      session: ChatSession(sessionId: 31, user1Id: 1, user2Id: 2),
      peerId: 2,
    );
  }
}

class _AuthController extends StateNotifier<AuthState>
    implements AuthController {
  _AuthController(int userId)
      : super(AuthState(
          AuthStatus.authenticated,
          user: User(userId: userId, userType: UserType.user),
        ));

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _TradeRepository extends Fake implements TradeRepository {
  _TradeRepository(this.status);

  final String status;
  final closedIds = <int>[];

  @override
  Future<Inquiry> inquiryDetail(int inquiryId) async => Inquiry(
        inquiryId: inquiryId,
        buyerId: 1,
        sellerId: 2,
        workTitle: '测试作品',
        status: status,
      );

  @override
  Future<void> closeInquiry(int inquiryId) async => closedIds.add(inquiryId);
}
