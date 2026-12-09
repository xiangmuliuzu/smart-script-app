import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:script_app/features/bookstore/data/content_providers.dart';
import 'package:script_app/features/create/data/author_work_models.dart';
import 'package:script_app/features/create/data/author_work_providers.dart';
import 'package:script_app/features/create/data/work_character_models.dart';
import 'package:script_app/features/user_center/data/paged_data.dart';
import 'package:script_app/features/video/data/video_models.dart';
import 'package:script_app/features/video/data/video_providers.dart';
import 'package:script_app/features/video/data/video_style_templates.dart';
import 'package:script_app/features/video/pages/video_generate_page.dart';

const _query = (status: 'all', page: 1, pageSize: 50);

Widget _harness({
  List<VideoStyleTemplate>? styleTemplates,
}) =>
    ProviderScope(
      overrides: [
        videoStyleTemplatesProvider
            .overrideWith((ref) async => styleTemplates ?? videoStyleTemplates),
        myWorksPageProvider(_query).overrideWith((ref) async => const PagedData(
              total: 1,
              list: [AuthorWorkItem(workId: 4, title: '雨夜列车')],
            )),
        workCharactersProvider(4).overrideWith((ref) async => const [
              WorkCharacter(
                characterId: 71,
                name: '林砚',
                roleType: '男主角',
                avatarUrl: 'https://example.com/lin.png',
              ),
              WorkCharacter(
                characterId: 72,
                name: '沈微',
                roleType: '女主角',
                avatarUrl: 'https://example.com/shen.png',
              ),
              WorkCharacter(characterId: 73, name: '老周', roleType: '配角'),
            ]),
        workStoryboardsProvider(4).overrideWith((ref) async => [
              {
                'storyboardId': 9,
                'title': '一 · 雨夜归人',
                'content': '雨夜，林砚推门而入。',
                'status': 'approved',
              }
            ]),
        videoModelsProvider.overrideWith((ref) async => const [
              VideoModelOption(
                modelKey: 'wan2.2-t2v-plus',
                displayName: '万相 2.2 文生视频 Plus',
                durationSeconds: 5,
                isDefault: true,
              ),
            ]),
      ],
      child: const MaterialApp(home: VideoGeneratePage(workId: 4)),
    );

void main() {
  testWidgets('分镜模式展示风格模板与出镜人物形象', (tester) async {
    await tester.binding.setSurfaceSize(const Size(420, 1500));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(_harness());
    await tester.pumpAndSettle();

    for (final name in ['电影写实', '水墨国风', '日系动画', '3D 动画', '黑色电影', '纪实纪录']) {
      expect(find.text(name), findsOneWidget);
    }

    expect(find.text('林砚'), findsOneWidget);
    expect(find.text('沈微'), findsOneWidget);
    expect(find.text('老周'), findsOneWidget);
    expect(find.byType(Image), findsNWidgets(2));

    await tester.ensureVisible(find.text('水墨国风'));
    await tester.tap(find.text('水墨国风'));
    await tester.pumpAndSettle();
    final prompt = tester.widget<TextField>(find.byType(TextField).last);
    expect(prompt.controller?.text, contains('水墨国风风格'));
  });

  testWidgets('自由创作模式可套用并继续编辑风格模板', (tester) async {
    await tester.binding.setSurfaceSize(const Size(420, 1500));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(_harness());
    await tester.pumpAndSettle();

    await tester.tap(find.text('自己创作'));
    await tester.pumpAndSettle();

    expect(find.text('电影写实'), findsOneWidget);
    expect(find.text('纪实纪录'), findsOneWidget);

    await tester.tap(find.text('纪实纪录'));
    await tester.pumpAndSettle();
    final prompt = tester.widget<TextField>(find.byType(TextField).first);
    expect(prompt.controller?.text, contains('纪实纪录风格'));

    await tester.enterText(find.byType(TextField).first, '${prompt.controller!.text} 夜晚的街道。');
    await tester.pumpAndSettle();
    expect(find.textContaining('夜晚的街道。'), findsOneWidget);
  });

  testWidgets('管理端下发的风格模板优先生效', (tester) async {
    await tester.binding.setSurfaceSize(const Size(420, 1500));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(_harness(styleTemplates: const [
      VideoStyleTemplate(
        id: '101',
        name: '后台模板甲',
        summary: '来自接口的风格',
        prompt: '后台模板甲风格：冷色调，慢镜头。',
      ),
    ]));
    await tester.pumpAndSettle();

    expect(find.text('后台模板甲'), findsOneWidget);
    expect(find.text('电影写实'), findsNothing);

    await tester.tap(find.text('后台模板甲'));
    await tester.pumpAndSettle();
    final prompt = tester.widget<TextField>(find.byType(TextField).last);
    expect(prompt.controller?.text, contains('后台模板甲风格'));
  });
}
