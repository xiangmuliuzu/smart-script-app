import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:script_app/features/create/data/author_work_models.dart';
import 'package:script_app/features/create/widgets/work_settings_tab.dart';

import '../support/scripted_api.dart';

// 三档齐全 + 单一价 price=最低价（后端同步语义）。
const _work = {
  'workId': 7,
  'title': '联调作品',
  'status': 'draft',
  'copyrightRegistrationStatus': 'registered',
  'price': 100,
  'priceNonExclusive': 100,
  'priceExclusive': 200,
  'priceAdaptation': 300,
};

Finder _tierField(int index) => find.byWidgetPredicate(
      (w) => w is TextField && w.decoration?.hintText == '请输入价格',
    ).at(index);

Future<void> _openSettings(WidgetTester tester, ScriptedApi api,
    [Map<String, dynamic>? work]) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  api.reply('/content/categories', Envelope.ok([]));
  api.reply('/content/tags', Envelope.ok([]));
  await tester.pumpWidget(ProviderScope(
    overrides: [api.override],
    child: MaterialApp(
      home: Scaffold(
        body: WorkSettingsTab(
          detail: AuthorWorkDetail.fromJson({'work': work ?? Map.from(_work)}),
        ),
      ),
    ),
  ));
  await tester.scrollUntilVisible(find.text(work == null ? '授权定价' : '作品定价'), 200,
      scrollable: find.byType(Scrollable).first);
  await tester.pumpAndSettle();
}

Future<void> _tapSave(WidgetTester tester) async {
  await tester.scrollUntilVisible(find.text('保存'), 200,
      scrollable: find.byType(Scrollable).first);
  await tester.pumpAndSettle();
  await tester.tap(find.text('保存'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('三档价格从作品详情预填', (tester) async {
    final api = ScriptedApi();
    await _openSettings(tester, api);
    expect(find.text('100'), findsOneWidget);
    expect(find.text('200'), findsOneWidget);
    expect(find.text('300'), findsOneWidget);
  });

  testWidgets('修改档位后保存，A 套 PUT 同时携带三档价格', (tester) async {
    final api = ScriptedApi();
    api.reply('/users/me/works/7', Envelope.ok({}));
    await _openSettings(tester, api);

    await tester.enterText(_tierField(1), '260');
    await _tapSave(tester);

    expect(find.text('保存成功'), findsOneWidget);
    final put = api.requests.singleWhere((r) => r.method == 'PUT');
    expect(put.path, '/users/me/works/7');
    final tiers = put.data['licensePrices'] as List;
    expect(tiers.map((tier) => tier['price']), [100, 260, 300]);
    expect(tiers[1]['licenseName'], '独家授权');
    expect(put.data['title'], '联调作品');
  });

  testWidgets('档位留空拦截保存并提示', (tester) async {
    final api = ScriptedApi();
    await _openSettings(tester, api);
    await tester.enterText(_tierField(1), '');
    await _tapSave(tester);
    expect(find.text('请填写「独家授权」的价格'), findsOneWidget);
    expect(api.requests.where((r) => r.method == 'PUT'), isEmpty);
  });

  testWidgets('档位小数超两位拦截保存并提示', (tester) async {
    final api = ScriptedApi();
    await _openSettings(tester, api);
    await tester.enterText(_tierField(1), '260.999');
    await _tapSave(tester);
    expect(find.text('「独家授权」价格须为 0 到 9999999999.99，最多两位小数'),
        findsOneWidget);
    expect(api.requests.where((r) => r.method == 'PUT'), isEmpty);
  });

  testWidgets('旧单档作品未改动定价时保存基本信息，不下发档位字段',
      (tester) async {
    final api = ScriptedApi();
    api.reply('/users/me/works/7', Envelope.ok({}));
    await _openSettings(tester, api, {
      'workId': 7,
      'title': '联调作品',
      'status': 'draft',
      'price': 100,
    });

    // 独家/改编两档初始为空，只动标题不算改动定价。
    final titleField = find.byWidgetPredicate(
        (w) => w is TextField && w.decoration?.hintText == '请输入作品名称');
    await tester.scrollUntilVisible(titleField, -200,
        scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();
    await tester.enterText(titleField, '新标题');
    await _tapSave(tester);

    expect(find.text('保存成功'), findsOneWidget);
    final put = api.requests.singleWhere((r) => r.method == 'PUT');
    expect(put.data['title'], '新标题');
    expect(put.data.containsKey('licensePrices'), false);
    expect(put.data.containsKey('priceNonExclusive'), false);
    expect(put.data.containsKey('priceExclusive'), false);
    expect(put.data.containsKey('priceAdaptation'), false);
  });
}
