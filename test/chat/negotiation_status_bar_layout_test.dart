import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:script_app/core/theme/app_theme.dart';
import 'package:script_app/features/chat/widgets/negotiation_status_bar.dart';
import 'package:script_app/features/trade/data/trade_models.dart';
import 'package:script_app/features/trade/data/trade_providers.dart';

void main() {
  testWidgets('已成交议价栏：「查看订单」按钮在 Row 内按全局主题布局不触发无限宽', (tester) async {
    tester.view.physicalSize = const Size(412, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          latestQuoteProvider(67).overrideWith(
            (ref) async => const Quote(
              quoteId: 9,
              inquiryId: 67,
              role: 'seller',
              amount: 60000,
              status: 'accepted',
            ),
          ),
        ],
        child: MaterialApp(
          theme: AppTheme.light,
          home: const Scaffold(
            body: NegotiationStatusBar(
              inquiryId: 67,
              currentUserId: 1,
              isBuyer: true,
              isSeller: false,
              budget: 10000,
            ),
          ),
        ),
      ),
    );
    await tester.pump(); // 等待报价 provider 解析完成

    expect(tester.takeException(), isNull);
    expect(find.text('查看订单'), findsOneWidget);
    expect(find.text('已成交'), findsOneWidget);
  });
}
