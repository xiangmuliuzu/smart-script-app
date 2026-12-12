import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:script_app/core/providers/auth_providers.dart';
import 'package:script_app/core/theme/app_theme.dart';
import 'package:script_app/features/copyright/data/copyright_models.dart';
import 'package:script_app/features/copyright/data/copyright_providers.dart';
import 'package:script_app/features/trade/data/contract_providers.dart';
import 'package:script_app/features/trade/data/trade_models.dart';
import 'package:script_app/features/trade/data/trade_providers.dart';
import 'package:script_app/features/trade/pages/order_detail_page.dart';
import 'package:script_app/models/user.dart';

void main() {
  final details = find.byType(SingleChildScrollView);
  final pay = find.widgetWithText(FilledButton, '付款 ¥200.00');
  final cancel = find.widgetWithText(OutlinedButton, '取消订单');

  testWidgets('signed order offers payment without cancellation',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 480);
    addTearDown(tester.view.reset);
    await _openOrder(tester, status: OrderStatus.paying);

    for (final label in ['查看合同内容', '查看签署完成 PDF']) {
      expect(find.descendant(of: details, matching: find.text(label)),
          findsOneWidget);
    }
    expect(cancel, findsNothing);
    expect(pay, findsOneWidget);
  });

  testWidgets('unsigned payment is wider than cancel in the fixed footer', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 480);
    addTearDown(tester.view.reset);
    await _openOrder(tester, status: OrderStatus.paying, signed: false);
    final payRect = tester.getRect(pay);
    final cancelRect = tester.getRect(cancel);
    expect(payRect.width, greaterThan(cancelRect.width));
    expect(payRect.left, greaterThan(cancelRect.right));
    expect(payRect.center.dy, cancelRect.center.dy);
    await tester.drag(details, const Offset(0, -240));
    await tester.pumpAndSettle();
    final scroll = tester.state<ScrollableState>(find.byType(Scrollable));
    expect(scroll.position.pixels, greaterThan(0));
    expect(tester.getRect(pay), payRect);
    expect(tester.getRect(cancel), cancelRect);

    await tester.tap(pay);
    await tester.pumpAndSettle();
    expect(find.text('付款确认'), findsOneWidget);
    await tester.tap(find.text('再想想'));
    await tester.pumpAndSettle();
    await tester.tap(cancel);
    await tester.pumpAndSettle();
    expect(find.text('确定取消'), findsOneWidget);
  });

  testWidgets('seller retains contact action while waiting for payment',
      (tester) async {
    await _openOrder(tester, status: OrderStatus.paying, userId: 2);
    expect(pay, findsNothing);
    expect(cancel, findsNothing);
    expect(find.text('联系买方'), findsOneWidget);
  });

  testWidgets('delivery details are accessible from the footer',
      (tester) async {
    await _openOrder(
      tester,
      status: OrderStatus.completed,
      delivery: CopyrightDelivery.fromJson({
        'deliveryId': 7,
        'orderId': 42,
        'status': 'completed',
      }),
    );
    final deliveryAction = find.text('查看交割详情');
    expect(deliveryAction, findsOneWidget);
    expect(
        find.descendant(of: details, matching: deliveryAction), findsNothing);
    expect(tester.getTopLeft(deliveryAction).dy,
        greaterThanOrEqualTo(tester.getBottomLeft(details).dy));
    expect(pay, findsNothing);
    expect(cancel, findsNothing);
  });
}

Future<void> _openOrder(
  WidgetTester tester, {
  required String status,
  int userId = 1,
  bool signed = true,
  CopyrightDelivery? delivery,
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        authControllerProvider.overrideWith((ref) => _AuthController(userId)),
        appOrderDetailProvider(42).overrideWith((ref) async => Order(
              orderId: 42,
              buyerId: 1,
              sellerId: 2,
              contractId: signed ? 15 : null,
              amount: 20000,
              status: status,
              workTitle: '测试作品',
            )),
        contractByOrderProvider(42).overrideWith(
          (ref) async => !signed ? null : const ContractDetail(
            contractId: 15,
            status: ContractStatus.completed,
            content: '<p>合同内容</p>',
            signedPdfUrl: '/profile/contract/15.pdf',
          ),
        ),
        deliveryByOrderProvider(42).overrideWith((ref) async => delivery),
      ],
      child: MaterialApp(
        theme: AppTheme.light,
        home: const OrderDetailPage(orderId: 42),
      ),
    ),
  );
  await tester.pumpAndSettle();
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
