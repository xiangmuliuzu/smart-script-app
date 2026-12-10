// 推广支付页：沙箱不可用时的「跳过支付」测试通道。
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import 'package:script_app/features/promotion/pages/promotion_pay_page.dart';

import '../support/scripted_api.dart';

const String _applyDetail = '/content/promotion/applications/66';
const String _createPay = '/trade/promotion/66/pay';
const String _directPay = '/trade/promotion/66/pay/direct-pay';

Map<String, dynamic> _applyJson() => <String, dynamic>{
      'applyId': 66,
      'applyNo': 'PR20261210142942808',
      'workId': 216,
      'workTitle': '深夜便利店的第七位客人',
      'slotType': 'hot',
      'slotNo': 2,
      'days': 7,
      'amount': 490,
      'status': 'approved',
      'payStatus': 'unpaid',
      'statusLabel': '待支付',
      'exclusive': 1,
    };

Future<GoRouter> _pumpPayPage(WidgetTester tester, ScriptedApi api) async {
  final router = GoRouter(
    initialLocation: '/',
    routes: [
      GoRoute(path: '/', builder: (_, __) => const Scaffold(body: Text('home'))),
      GoRoute(
        path: '/promotion/pay',
        builder: (_, __) => const PromotionPayPage(applyId: 66),
      ),
    ],
  );
  await tester.pumpWidget(
    ProviderScope(
      overrides: [api.override],
      child: MaterialApp.router(routerConfig: router),
    ),
  );
  router.push('/promotion/pay');
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
  return router;
}

void main() {
  testWidgets('沙箱未配置时不报沙箱提示，直接给出跳过支付入口', (tester) async {
    final api = ScriptedApi();
    api.reply(_applyDetail, Envelope.ok(_applyJson()));
    api.reply(_directPay, Envelope.ok(<String, dynamic>{'paid': true, 'direct': true}));
    api.reply(_createPay, Envelope.fail(400, '支付宝沙箱尚未配置'));
    await _pumpPayPage(tester, api);

    expect(find.text('扫码支付暂不可用'), findsOneWidget);
    expect(find.textContaining('支付宝沙箱'), findsNothing);
    expect(find.text('¥490'), findsOneWidget);
    expect(find.text('跳过支付（测试直付）'), findsOneWidget);
    expect(api.countOf(_directPay), 0);

    await tester.tap(find.text('跳过支付（测试直付）'));
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(api.countOf(_directPay), 1);
    expect(find.text('已跳过支付，推广已生效'), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 700));
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.byType(PromotionPayPage), findsNothing);
    expect(find.text('home'), findsOneWidget);
    await tester.pumpAndSettle();
  });

  testWidgets('沙箱可用时二维码与跳过支付入口并存', (tester) async {
    final api = ScriptedApi();
    api.reply(_applyDetail, Envelope.ok(_applyJson()));
    api.reply(_createPay, Envelope.ok(<String, dynamic>{
      'qrCode': 'https://qr.alipay.com/bax06551test',
      'sandbox': true,
    }));
    await _pumpPayPage(tester, api);

    expect(find.text('支付宝沙箱环境，请使用沙箱钱包扫码支付'), findsOneWidget);
    expect(find.text('跳过支付（测试直付）'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

  testWidgets('业务拒绝（锁坑失效）仍按错误展示，不出现跳过入口', (tester) async {
    final api = ScriptedApi();
    api.reply(_applyDetail, Envelope.ok(_applyJson()));
    api.reply(_createPay, Envelope.fail(400, '锁坑已失效，请重新提交推广申请'));
    await _pumpPayPage(tester, api);

    expect(find.text('锁坑已失效，请重新提交推广申请'), findsOneWidget);
    expect(find.text('跳过支付（测试直付）'), findsNothing);
  });
}
