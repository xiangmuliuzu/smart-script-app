import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:script_app/core/providers/auth_providers.dart';
import 'package:script_app/core/theme/app_theme.dart';
import 'package:script_app/features/bookstore/data/bookstore_models.dart';
import 'package:script_app/features/bookstore/data/content_providers.dart';
import 'package:script_app/features/bookstore/pages/work_detail_page.dart';
import 'package:script_app/features/trade/data/trade_providers.dart';
import 'package:script_app/features/trade/data/trade_repository.dart';
import 'package:script_app/models/user.dart';
import 'package:script_app/core/network/api_exception.dart';

/// 作品详情页「立即购买」（按标价直购）入口与选档下单。
void main() {
  testWidgets('三档标价作品展示立即购买，选档后按标价直购并跳订单详情',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);

    final repo = await _open(
      tester,
      work: _tieredWork(),
      userId: 106,
      copyrighted: true,
    );

    expect(find.text('立即购买'), findsOneWidget);
    await tester.tap(find.text('立即购买'));
    await tester.pumpAndSettle();

    // 弹层：三档合作方式 + 各档标价
    expect(find.text('按标价购买'), findsOneWidget);
    expect(find.text('非独家授权'), findsOneWidget);
    expect(find.text('独家授权'), findsOneWidget);
    expect(find.text('改编授权'), findsOneWidget);
    expect(find.text('¥3000'), findsOneWidget);
    expect(find.text('¥12000'), findsOneWidget);

    // 选独家 → 确认按钮金额跟随所选档
    await tester.tap(find.text('独家授权'));
    await tester.pumpAndSettle();
    final confirm = find.widgetWithText(FilledButton, '立即购买 ¥12000');
    expect(confirm, findsOneWidget);
    await tester.tap(confirm);
    await tester.pumpAndSettle();

    expect(repo.calls, [const (42, 'exclusive')]);
    expect(find.text('订单详情 #888'), findsOneWidget);
  });

  testWidgets('自己的作品不展示询盘与直购入口', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);

    await _open(
      tester,
      work: _tieredWork(authorId: 106),
      userId: 106,
      copyrighted: true,
    );

    expect(find.text('发起询盘'), findsNothing);
    expect(find.text('立即购买'), findsNothing);
  });

  testWidgets('未登记版权的作品不选合作方式，按作者标价直购', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);

    final repo = await _open(
      tester,
      work: _tieredWork(),
      userId: 106,
      copyrighted: false,
    );

    expect(find.text('立即购买'), findsOneWidget);
    await tester.tap(find.text('立即购买'));
    await tester.pumpAndSettle();

    expect(find.text('按标价购买'), findsOneWidget);
    // 授权档不出现，服务端同样忽略授权类型按 sys_work.price 建单
    expect(find.text('非独家授权'), findsNothing);
    expect(find.text('独家授权'), findsNothing);
    expect(find.text('改编授权'), findsNothing);
    expect(find.text('作者标价'), findsOneWidget);
    expect(find.text('¥8000'), findsOneWidget);

    await tester.tap(find.widgetWithText(FilledButton, '立即购买 ¥8000'));
    await tester.pumpAndSettle();

    expect(repo.calls, [const (42, '')]);
    expect(find.text('订单详情 #888'), findsOneWidget);
  });

  testWidgets('未配置授权档标价的作品同样开放直购', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);

    final repo = await _open(
      tester,
      work: _tieredWork(
        priceNonExclusive: null,
        priceExclusive: null,
        priceAdaptation: null,
      ),
      userId: 106,
      copyrighted: true,
    );

    expect(find.text('立即购买'), findsOneWidget);
    await tester.tap(find.text('立即购买'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '立即购买 ¥8000'));
    await tester.pumpAndSettle();

    expect(repo.calls, [const (42, 'non_exclusive')]);
  });
}

BookItem _tieredWork({
  int authorId = 1,
  double? priceNonExclusive = 3000,
  double? priceExclusive = 12000,
  double? priceAdaptation = 6000,
}) {
  return BookItem(
    workId: 42,
    title: '测试作品',
    authorId: authorId,
    authorName: '作者甲',
    price: 8000,
    priceNonExclusive: priceNonExclusive,
    priceExclusive: priceExclusive,
    priceAdaptation: priceAdaptation,
    tradeEnabled: true,
  );
}

Future<_TradeRepository> _open(
  WidgetTester tester, {
  required BookItem work,
  required int userId,
  bool copyrighted = true,
}) async {
  final repo = _TradeRepository();
  final router = GoRouter(routes: [
    GoRoute(
      path: '/',
      builder: (context, _) => Scaffold(
        body: TextButton(
          onPressed: () => context.push('/work?id=${work.workId}'),
          child: const Text('打开详情'),
        ),
      ),
    ),
    GoRoute(
      path: '/work',
      builder: (_, state) => WorkDetailPage(
        workId: int.tryParse(state.uri.queryParameters['id'] ?? '') ?? 0,
      ),
    ),
    GoRoute(
      path: '/trade/order/detail',
      builder: (_, state) =>
          Scaffold(body: Text('订单详情 #${state.uri.queryParameters['id']}')),
    ),
  ]);
  addTearDown(router.dispose);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        authControllerProvider.overrideWith((ref) => _AuthController(userId)),
        tradeRepositoryProvider.overrideWithValue(repo),
        workDetailProvider(work.workId).overrideWith((ref) => Future.value(work)),
        copyrightStatusProvider(work.workId).overrideWith((ref) => copyrighted),
      ],
      child: MaterialApp.router(routerConfig: router, theme: AppTheme.light),
    ),
  );
  await tester.tap(find.text('打开详情'));
  await tester.pumpAndSettle();
  return repo;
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
  final calls = <(int, String)>[];

  @override
  Future<Map<String, dynamic>> createDirectOrder(int workId, String licenseType) async {
    if (workId == 0) throw ApiException('作品不存在');
    calls.add((workId, licenseType));
    return <String, dynamic>{'orderId': 888, 'orderNo': 'ORD888', 'status': 'paying'};
  }
}
