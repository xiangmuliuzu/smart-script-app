import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import 'package:script_app/core/network/api_client.dart';
import 'package:script_app/core/router/route_paths.dart';
import 'package:script_app/features/create/ai_create_page.dart';
import 'package:script_app/features/create/data/author_work_repository.dart';
import 'package:script_app/features/create/data/blueprint_models.dart';
import 'package:script_app/features/create/data/blueprint_providers.dart';
import 'package:script_app/features/create/data/blueprint_repository.dart';
import 'package:script_app/features/create/data/create_repository.dart';
import 'package:script_app/features/create/widgets/blueprint_setup_form.dart';
import 'package:script_app/features/welfare/data/welfare_models.dart';
import 'package:script_app/features/welfare/data/welfare_providers.dart';

/// AI 创作页（v3）：作品设定 → 生成中 → 资料确认。
///
/// 覆盖：
///   - 设定页三页轮播（作品 / 题材与集数 / 创作要求）逐页字段与底部上一步/下一步；
///   - 展示剩余积分；最后一页才显示「生成作品资料」主按钮；
///   - 分页校验（书名必填、灵感至少 10 字）不过不翻页、不生成；
///   - 从 AI 记录恢复时预填书名与故事灵感。
/// 生成流：只按 stage 回调并返回会话，不发真实网络请求。
class _GeneratingRepository extends BlueprintRepository {
  _GeneratingRepository()
      : super(
          ApiClient(Dio()),
          AuthorWorkRepository(ApiClient(Dio())),
          CreateRepository(ApiClient(Dio())),
        );

  final List<String> stages = <String>[];

  @override
  Future<BlueprintSession> generate({
    required String title,
    required String inspiration,
    int? episodes,
    String? genre,
    String? prompt,
    int? skillId,
    String? model,
    int? sessionId,
    void Function(String stage)? onStage,
    void Function(String delta)? onDelta,
  }) async {
    for (final stage in const ['story', 'world', 'characters', 'items', 'outline']) {
      stages.add(stage);
      onStage?.call(stage);
    }
    return BlueprintSession(
      sessionId: 88,
      title: title,
      blueprint: StoryBlueprint.fromJson({
        'storyCore': {'summary': '简介'},
        'characters': [
          {'key': 'c-1', 'name': '沈默'},
        ],
      }),
    );
  }
}

void main() {
  Future<void> pumpPage(
    WidgetTester tester, {
    AiCreateDraft? draft,
    int balance = 76,
  }) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          welfareAssetProvider.overrideWith(
              (ref) async => (points: PointsBalance(balance: balance), aiAvailable: 0)),
        ],
        child: MaterialApp(home: AiCreatePage(draft: draft)),
      ),
    );
    await tester.pump();
  }

  /// 按 hintText 定位输入框（分页后 TextField 序号不稳定）。
  Finder fieldByHint(String hint) => find.byWidgetPredicate(
        (w) =>
            w is TextField && (w.decoration?.hintText ?? '').contains(hint),
        description: 'hint:$hint',
      );

  Future<void> fillWorksPage(WidgetTester tester) async {
    await tester.enterText(fieldByHint('例如：深夜频率'), '深夜频率');
    await tester.enterText(
        fieldByHint('一句话讲清'), '深夜电台主播在听众留言里听到了十年前的自己。');
  }

  Future<void> tapNext(WidgetTester tester) async {
    await tester.tap(find.text('下一步'));
    await tester.pumpAndSettle();
  }

  testWidgets('设定页三页轮播：逐页字段、页码按钮与剩余积分', (tester) async {
    await pumpPage(tester);

    // 第 1 页：作品
    expect(find.text('1 · 作品'), findsOneWidget);
    expect(find.text('书名'), findsOneWidget);
    expect(find.text('故事灵感'), findsOneWidget);
    expect(find.text('剩余 76 积分'), findsOneWidget);
    expect(find.text('下一步'), findsOneWidget);
    expect(find.text('上一步'), findsOneWidget);
    expect(find.text('生成作品资料'), findsNothing);

    await fillWorksPage(tester);
    await tapNext(tester);

    // 第 2 页：题材与计划集数
    expect(find.text('2 · 题材'), findsOneWidget);
    expect(find.text('计划集数'), findsOneWidget);

    await tapNext(tester);

    // 第 3 页：创作要求、模型与高级参数
    expect(find.text('3 · 创作要求'), findsOneWidget);
    expect(find.text('你的要求'), findsOneWidget);
    expect(find.text('高级参数：导演 Skill'), findsOneWidget);
    expect(find.text('生成作品资料'), findsOneWidget);
    // 资料口径说明必须与后端一致：资料阶段只产作品级内容，确认后可批量生成。
    expect(
      find.textContaining('资料确认后可一次生成 1–50 集'),
      findsOneWidget,
    );
  });

  testWidgets('第 2 页题材下拉可单选并回显', (tester) async {
    await pumpPage(tester);
    await fillWorksPage(tester);
    await tapNext(tester);

    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('都市悬疑').last);
    await tester.pumpAndSettle();
    expect(find.text('都市悬疑'), findsOneWidget);
  });

  testWidgets('书名为空时点下一步只提示，不翻页', (tester) async {
    await pumpPage(tester);
    await tester.enterText(
        fieldByHint('一句话讲清'), '深夜电台主播听见十年前的自己');
    await tester.tap(find.text('下一步'));
    await tester.pump();
    // 仍在第 1 页（翻到第 2 页会显示题材标题）。
    expect(find.text('1 · 作品'), findsOneWidget);
    expect(find.text('故事灵感'), findsOneWidget);
  });

  testWidgets('故事灵感不足 10 字时不进入生成中', (tester) async {
    await pumpPage(tester);
    await tester.enterText(fieldByHint('例如：深夜频率'), '深夜频率');
    await tester.enterText(fieldByHint('一句话讲清'), '太短');
    await tester.tap(find.text('下一步'));
    await tester.pump();
    expect(find.text('1 · 作品'), findsOneWidget);
  });

  testWidgets('从 AI 记录恢复时预填书名与灵感', (tester) async {
    await pumpPage(
      tester,
      draft: const AiCreateDraft(
        title: '深夜频率',
        idea: '深夜电台主播在听众留言里听到十年前的自己。',
        genre: '都市悬疑',
      ),
    );
    expect(find.text('深夜频率'), findsOneWidget);
    expect(
      find.text('深夜电台主播在听众留言里听到十年前的自己。'),
      findsOneWidget,
    );
  });

  testWidgets('生成中按 stage 推进 5 项进度，完成后可查看作品资料', (tester) async {
    final repo = _GeneratingRepository();
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final router = GoRouter(
      initialLocation: RoutePath.aiCreate,
      routes: [
        GoRoute(
          path: RoutePath.aiCreate,
          builder: (_, __) => const AiCreatePage(),
        ),
        GoRoute(
          path: RoutePath.aiBlueprint,
          builder: (_, state) => Scaffold(
            body: Text('资料确认 ${state.uri.queryParameters['sessionId']}'),
          ),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          welfareAssetProvider.overrideWith(
              (ref) async => (points: const PointsBalance(balance: 76), aiAvailable: 0)),
          blueprintRepositoryProvider.overrideWithValue(repo),
        ],
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await tester.pump();

    await fillWorksPage(tester);
    await tapNext(tester);
    await tapNext(tester);
    await tester.tap(find.text('生成作品资料'));
    await tester.pumpAndSettle();

    expect(repo.stages, ['story', 'world', 'characters', 'items', 'outline']);
    expect(find.text('生成完成'), findsOneWidget);
    expect(find.text('《深夜频率》的资料已生成'), findsOneWidget);
    expect(find.text('故事核心'), findsOneWidget);
    expect(find.text('人物关系'), findsOneWidget);
    expect(find.text('查看作品资料'), findsOneWidget);

    await tester.tap(find.text('查看作品资料'));
    await tester.pumpAndSettle();
    expect(find.text('资料确认 88'), findsOneWidget);
  });

  test('题材选项与 PC v3 一致', () {
    expect(BlueprintSetupForm.genres, contains('都市悬疑'));
    expect(BlueprintSetupForm.genres.length, 6);
    expect(BlueprintSetupForm.ideaMinLength, 10);
  });
}
