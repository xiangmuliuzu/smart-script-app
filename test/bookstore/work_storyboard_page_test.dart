import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:script_app/features/bookstore/data/content_providers.dart';
import 'package:script_app/features/bookstore/pages/work_storyboard_page.dart';

void main() {
  testWidgets('可试读分镜进入独立阅读页，未开放分镜留在目录', (tester) async {
    var readCount = 0;
    await tester.pumpWidget(ProviderScope(
      overrides: [
        workStoryboardsProvider(1).overrideWith((ref) async => [
              {
                'storyboardId': 10,
                'chapterTitle': '第一集分镜',
                'readable': true,
                'trialEnabled': true,
              },
              {
                'storyboardId': 11,
                'chapterTitle': '第二集分镜',
                'readable': false,
              },
            ]),
        storyboardReadProvider((workId: 1, storyboardId: 10)).overrideWith((ref) async {
          readCount++;
          return [{
            'storyboardId': 10,
            'chapterTitle': '第一集分镜',
            'readable': true,
            'trialEnabled': true,
            'content': '镜头一：火车进站',
          }];
        }),
      ],
      child: const MaterialApp(home: WorkStoryboardPage(workId: 1)),
    ));
    await tester.pumpAndSettle();
    expect(find.text('镜头一：火车进站'), findsNothing);
    await tester.tap(find.text('第二集分镜'));
    await tester.pumpAndSettle();
    expect(find.textContaining('暂未开放试读'), findsOneWidget);
    expect(find.byType(StoryboardReadPage), findsNothing);
    expect(find.text('不应展示的正文'), findsNothing);
    expect(readCount, 0);
    await tester.tap(find.text('第一集分镜'));
    await tester.pumpAndSettle();
    expect(find.byType(StoryboardReadPage), findsOneWidget);
    expect(find.text('分镜阅读'), findsOneWidget);
    expect(find.text('镜头一：火车进站'), findsOneWidget);
    expect(readCount, 1);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('分镜目录'), findsOneWidget);
    expect(find.text('镜头一：火车进站'), findsNothing);
  });

  group('parseStoryboardShots 分镜逐镜解析', () {
    test('镜头N 分段 + 字段行：景别/运镜进 meta，其余字段与正文分开', () {
      final parsed = parseStoryboardShots('''
本集分镜共两场。
镜头1
景别：特写
运镜：缓慢推近
画面：火车缓缓进站，蒸汽弥漫。
台词：站台广播响起。
镜头2
画面：沈默站在月台边回望。
''');
      expect(parsed.intro, ['本集分镜共两场。']);
      expect(parsed.shots.length, 2);
      expect(parsed.shots[0].no, 1);
      expect(parsed.shots[0].meta, '特写 · 缓慢推近');
      expect(parsed.shots[0].fields.map((f) => f.label), ['画面', '台词']);
      expect(parsed.shots[0].fields.first.value, '火车缓缓进站，蒸汽弥漫。');
      expect(parsed.shots[1].fields.single.value, '沈默站在月台边回望。');
    });

    test('PC 单行格式「镜号. 景别｜画面｜台词」拆出镜号、meta 与正文', () {
      final parsed = parseStoryboardShots(
          '1. 特写｜火车进站｜广播响起\n2. 中景｜沈默回望月台｜无台词');
      expect(parsed.shots.length, 2);
      expect(parsed.shots[0].no, 1);
      expect(parsed.shots[0].meta, '特写');
      expect(parsed.shots[0].body, '火车进站 · 广播响起');
      expect(parsed.shots[1].meta, '中景');
      expect(parsed.shots[1].body, '沈默回望月台 · 无台词');
    });

    test('无镜号的普通段落只进 intro（回退整段展示口径）', () {
      final parsed = parseStoryboardShots('镜头一：火车进站\n第二段慢慢写。');
      expect(parsed.shots, isEmpty);
      expect(parsed.intro.length, 2);
    });
  });

  testWidgets('逐镜卡片渲染：镜号与景别、字段值分开展示', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: StoryboardShotList(content: '''
镜头1
画面：火车缓缓进站。
镜头2
景别：中景
画面：沈默回望月台。
'''),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.text('镜头 1'), findsOneWidget);
    expect(find.text('镜头 2'), findsOneWidget);
    expect(find.text('中景'), findsOneWidget);
    expect(find.text('火车缓缓进站。'), findsOneWidget);
    expect(find.text('沈默回望月台。'), findsOneWidget);
  });
}
