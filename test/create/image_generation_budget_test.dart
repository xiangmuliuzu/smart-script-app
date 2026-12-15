// 生图额度口径：三视图一张一次调用、单视角重出只打一张、失败保住已出图、同一对象不许并发。
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:script_app/core/network/api_client.dart';
import 'package:script_app/features/create/data/blueprint_image_service.dart';
import 'package:script_app/features/create/data/blueprint_models.dart';
import 'package:script_app/features/create/widgets/blueprint_images_panel.dart';

import '../support/scripted_api.dart';

const String _generatePath = '/generate-image';
const String _blueprintMediaPath = '/blueprint/7/media';

/// 空提示词组：全部走内置默认文案，本测试只关心「打了几次生图、带了什么参考图」。
BlueprintImageService _service(ScriptedApi api) {
  api.reply('/image-prompts', Envelope.ok(<Map<String, dynamic>>[]));
  return BlueprintImageService(ApiClient(api.buildDio()));
}

Envelope _image(String name) =>
    Envelope.ok(<String, dynamic>{'url': '/p/$name.png', 'arkUrl': 'https://ark/$name'});

List<RequestOptions> _generations(ScriptedApi api) => api.requests
    .where((request) => request.path.contains(_generatePath))
    .toList();

/// 正面那次不带 refs 键（客户端只在有参考图时下发），所以这里要容错 null。
List<String> _refsOf(ScriptedApi api, int index) {
  final refs = (_generations(api)[index].data as Map)['refs'];
  return refs == null ? <String>[] : (refs as List).cast<String>();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const character =
      BlueprintCharacter(key: 'c1', name: '林九', appearance: '瘦高，黑色劲装');
  const item = BlueprintItem(key: 'i1', name: '铜印', desc: '方形铜印');

  group('生图额度', () {
    test('完整三视图串行三次调用，侧背共用正面参考图', () async {
      final api = ScriptedApi();
      api.handle(_generatePath, (_) => _image('v${api.countOf(_generatePath)}'));
      final urls = await _service(api).generateCharacterViews(character);
      expect(api.countOf(_generatePath), 3);
      expect(urls.keys, <String>['front', 'side', 'back']);
      expect(_refsOf(api, 0), isEmpty);
      expect(_refsOf(api, 1), _refsOf(api, 2),
          reason: '侧面与背面共用同一张正面参考图');
    });

    test('只重出一个视角只打一次，参考图沿用已入库的正面图', () async {
      final api = ScriptedApi()..handle(_generatePath, (_) => _image('side'));
      final withViews = BlueprintCharacter(
        key: character.key,
        name: character.name,
        threeViewUrls: const {'front': '/profile/front-keep.png'},
      );
      final urls = await _service(api)
          .generateCharacterViews(withViews, only: const ['side']);
      expect(api.countOf(_generatePath), 1);
      expect(urls.keys, <String>['side']);
      expect(_refsOf(api, 0), <String>['/profile/front-keep.png']);
      expect(_generations(api).first.data['prompt'],
          contains('机位与景别保持与参考图一致或更远'));
    });

    test('没有正面图时拒绝只重出其他视角，且不产生调用', () async {
      final api = ScriptedApi()..handle(_generatePath, (_) => _image('x'));
      await expectLater(
        _service(api).generateItemViews(item, only: const ['back']),
        throwsA(isA<Exception>()),
      );
      expect(api.countOf(_generatePath), 0);
    });

    test('每张出图立刻回调交出，后续视角失败也不丢成品', () async {
      final api = ScriptedApi();
      api.handle(_generatePath,
          (_) => api.countOf(_generatePath) == 3
              ? Envelope.http(503, '出图超时')
              : _image('v${api.countOf(_generatePath)}'));
      final billed = <String, String>{};
      await expectLater(
        _service(api).generateCharacterViews(character,
            onViewReady: (key, url) => billed[key] = url),
        throwsA(isA<Exception>()),
      );
      expect(billed.keys, <String>['front', 'side'], reason: '前两张已扣费，必须交出去');
      expect(api.countOf(_generatePath), 3, reason: '失败后不再补打第四次');
    });

    test('同一对象生成中不许再次触发，不同对象不受影响', () async {
      final api = ScriptedApi()..handle(_generatePath, (_) => _image('busy'));
      final service = _service(api);
      await service.ensureTemplates();
      api.gate();
      final first = service.generateCharacterViews(character);
      await Future<void>.delayed(Duration.zero);
      expect(service.isViewsBusy('character:c1'), isTrue);
      await expectLater(
        service.generateCharacterViews(character),
        throwsA(isA<Exception>()),
      );
      expect(service.isViewsBusy('item:i1'), isFalse,
          reason: '不同对象不该共用一把锁');
      api.release();
      await first;
      expect(service.isViewsBusy('character:c1'), isFalse, reason: '完成后释放锁');
      expect(api.countOf(_generatePath), 3,
          reason: '被挡住的第二次触发不该产生任何计费请求');
    });
  });

  testWidgets('面板「只重出」单个视角只打一张图，并立刻写回资料', (tester) async {
    final api = ScriptedApi()
      ..reply('/image-prompts', Envelope.ok(<Map<String, dynamic>>[]))
      ..reply(_blueprintMediaPath, Envelope.ok(<String, dynamic>{}));
    api.handle(_generatePath, (_) => _image('side'));
    const stored = BlueprintItem(
      key: 'i1',
      name: '铜印',
      threeViewUrls: {'front': '/profile/front.png'},
    );
    await tester.pumpWidget(ProviderScope(
      overrides: [api.override],
      child: MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: BlueprintImagesPanel(
              workId: 9,
              sessionId: 7,
              artStyle: '',
              item: stored,
            ),
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.text('只重出'), findsOneWidget);
    await tester.tap(find.widgetWithText(OutlinedButton, '侧视'));
    await tester.pumpAndSettle();
    expect(api.countOf(_generatePath), 0, reason: '点生图按钮只弹提示词输入框，不扣费');

    await tester.enterText(find.byType(TextField).last, '侧面要看到磨损的铜绿');
    await tester.tap(find.widgetWithText(ChoiceChip, '整套三视图（3 张）'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ChoiceChip, '只出侧视'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(TextField, '侧面要看到磨损的铜绿'), findsOneWidget,
        reason: '切换生图类型不该清空已写的要求');

    await tester.tap(find.text('开始生图'));
    await tester.pumpAndSettle();
    expect(api.countOf(_generatePath), 1, reason: '按了开始生图才补一张侧视图');
    expect(api.countOf(_blueprintMediaPath), 1, reason: '出图后立刻写回资料会话');
  });
}
