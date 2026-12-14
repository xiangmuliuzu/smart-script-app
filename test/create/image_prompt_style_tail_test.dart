// 生图提示词渲染：画风组模板 + 画风/补充要求追加，防止留空时整条提示词被吃掉（服务端报「提示词不能为空」）。
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:script_app/core/network/api_client.dart';
import 'package:script_app/features/create/data/blueprint_image_service.dart';
import 'package:script_app/features/create/data/blueprint_models.dart';

import '../support/scripted_api.dart';

// 管理端「写实」画风组的真实形态：整行正文，旧数据结尾挂一个可空的「补充要求：{{notes}}」。
const String _realisticFront = '真人角色定妆照（character reference photo）：竖幅全身立姿，'
    '画面中必须有且仅有该角色从头到脚的完整身体——{{viewCaption}}。角色：{{name}}{{meta}}。'
    '外观设定：{{appearance}}。视角要求：{{direction}}；双臂自然下垂，自然站姿。'
    '构图：竖幅全身像，头顶与脚下留空白边距，严禁裁切身体。'
    '画面：纯白无缝影棚背景，均匀专业布光。';

const BlueprintCharacter _character = BlueprintCharacter(
  name: '林九',
  role: '镖师',
  age: '28',
  gender: '男',
  appearance: '瘦高，黑色劲装',
);

BlueprintImageService _serviceWithPrompts(Map<String, String> stylePrompts) {
  final api = ScriptedApi();
  api.handle('/image-prompts', (RequestOptions options) {
    // 带 styleId 的是画风组请求；不带的是全局默认组。
    final url = '${options.uri}';
    final styled = url.contains('styleId');
    return Envelope.ok(<Map<String, dynamic>>[
      for (final entry in (styled ? stylePrompts : const <String, String>{}).entries)
        <String, dynamic>{'promptKey': entry.key, 'variables': '', 'content': entry.value},
    ]);
  });
  return BlueprintImageService(ApiClient(api.buildDio()));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('画风组提示词渲染', () {
    test('留空补充说明时正文不丢、也不留残标签', () async {
      final service = _serviceWithPrompts(<String, String>{
        'ai.image.character_front': '$_realisticFront补充要求：{{notes}}',
      });
      await service.ensureTemplates(8);
      final prompt = service.characterViewPrompt(_character, 'front', styleId: 8);
      expect(prompt.length, greaterThan(100));
      expect(prompt, contains('纯白无缝影棚背景'));
      expect(prompt, isNot(contains('补充要求')));
    });

    test('画风与补充要求追加到提示词末尾', () async {
      final service = _serviceWithPrompts(<String, String>{
        'ai.image.character_front': _realisticFront,
      });
      await service.ensureTemplates(8);
      final prompt = service.characterViewPrompt(
        _character,
        'front',
        styleId: 8,
        style: '写实',
        notes: '眼角有一道疤',
      );
      final lines = prompt.split('\n');
      expect(lines[lines.length - 2], '整体画风：写实');
      expect(lines.last, '补充要求：眼角有一道疤');
    });

    test('模板里已写过同名标签时不重复追加', () async {
      final service = _serviceWithPrompts(<String, String>{
        'ai.image.character_front': '$_realisticFront整体画风：{{style}}。补充要求：{{notes}}',
      });
      await service.ensureTemplates(8);
      final prompt = service.characterViewPrompt(
        _character,
        'front',
        styleId: 8,
        style: '水墨',
        notes: '披风',
      );
      expect('整体画风'.allMatches(prompt).length, 1);
      expect('补充要求'.allMatches(prompt).length, 1);
      expect(prompt, contains('整体画风：水墨'));
      expect(prompt, contains('补充要求：披风'));
    });

    test('模板只剩空标签时回落内置文案', () async {
      final service = _serviceWithPrompts(<String, String>{
        'ai.image.character_front': '补充要求：{{notes}}',
      });
      await service.ensureTemplates(8);
      final prompt = service.characterViewPrompt(_character, 'front', styleId: 8);
      expect(prompt, contains('角色设定图（character sheet）'));
      expect(prompt, contains('林九'));
    });

    test('道具模板同样按画风组取词并追加画风', () async {
      final service = _serviceWithPrompts(<String, String>{
        'ai.image.item_front': '道具设定图：{{name}}——{{viewCaption}}。视角要求：{{direction}}',
      });
      await service.ensureTemplates(9);
      final prompt = service.itemViewPrompt(
        const BlueprintItem(name: '青铜铃', desc: '铜身开裂，系红绳'),
        'front',
        styleId: 9,
        style: '半写实',
      );
      expect(prompt, contains('青铜铃'));
      expect(prompt, endsWith('整体画风：半写实'));
    });

    test('内置提示词把远景全身构图要求写在开头并收口', () {
      final service = _serviceWithPrompts(<String, String>{});
      final front = service.characterViewPrompt(_character, 'front');
      expect(front, startsWith('【构图硬要求·最高优先级】'));
      expect(front, contains('远景全身镜头'));
      expect(front, contains('12%'));
      expect(front, contains('最终构图确认'));
      final side = service.characterViewPrompt(_character, 'side');
      expect(side, contains('机位与景别保持与参考图一致或更远'));
      final item = service.itemViewPrompt(
        const BlueprintItem(name: '青铜铃', desc: '铜身开裂，系红绳'),
        'front',
      );
      expect(item, startsWith('【构图硬要求·最高优先级】'));
      expect(item, contains('最终构图确认'));
    });

    test('档案生图备注拼在人物信息之后', () async {
      final service = _serviceWithPrompts(<String, String>{
        'ai.image.character_front': _realisticFront,
      });
      await service.ensureTemplates(8);
      const withNote = BlueprintCharacter(name: '林九', note: '左眼下有一道疤');
      final prompt = service.characterViewPrompt(withNote, 'front', styleId: 8);
      expect(prompt.split('\n').last, '补充要求：左眼下有一道疤');
      // 没写备注的人物不受影响
      expect(
        service.characterViewPrompt(_character, 'front', styleId: 8),
        isNot(contains('补充要求')),
      );
    });

    test('备注与调用方补充说明合成一行、重复只留一次', () async {
      final service = _serviceWithPrompts(<String, String>{
        'ai.image.character_front': '$_realisticFront整体画风：{{style}}。补充要求：{{notes}}',
      });
      await service.ensureTemplates(8);
      const withNote = BlueprintCharacter(name: '林九', note: '披风');
      final merged = service.characterViewPrompt(
        const BlueprintCharacter(name: '林九', note: '眼角有疤'),
        'front',
        styleId: 8,
        notes: '披风',
      );
      expect('补充要求'.allMatches(merged).length, 1);
      expect(merged, contains('补充要求：披风；眼角有疤'));
      final deduped = service.characterViewPrompt(withNote, 'front',
          styleId: 8, notes: '披风');
      expect('补充要求'.allMatches(deduped).length, 1);
      expect('披风'.allMatches(deduped).length, 1);
    });

    test('物品备注进入内置提示词末尾', () {
      final service = _serviceWithPrompts(<String, String>{});
      final prompt = service.itemViewPrompt(
        const BlueprintItem(name: '青铜铃', desc: '铜身开裂', note: '边缘磨损见铜绿'),
        'front',
      );
      expect(prompt.split('\n').last, '补充要求：边缘磨损见铜绿');
    });
  });
}
