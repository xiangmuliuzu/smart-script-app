import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:script_app/features/create/widgets/blueprint_setup_form.dart';

Widget _host({
  required Set<String> genres,
  required ValueChanged<Set<String>> onChanged,
}) {
  return ProviderScope(
    child: MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: BlueprintSetupForm(
          titleController: TextEditingController(),
          ideaController: TextEditingController(),
          requirementController: TextEditingController(),
          episodeController: TextEditingController(text: '12'),
          selectedGenres: genres,
          onGenresChanged: onChanged,
          selectedModel: null,
          onModelChanged: (_) {},
          selectedSkillId: null,
          onSkillChanged: (_) {},
        ),
        ),
      ),
    ),
  );
}

void main() {
  testWidgets('题材可从预置选择，也可自定义添加并删除', (tester) async {
    final selected = <String>{};
    await tester.pumpWidget(_host(
      genres: selected,
      onChanged: (next) => selected
        ..clear()
        ..addAll(next),
    ));
    await tester.pumpAndSettle();

    // 预置题材 chip 存在
    expect(find.text('都市悬疑'), findsOneWidget);

    // 点预置 chip 选中
    await tester.tap(find.text('都市悬疑'));
    await tester.pumpAndSettle();
    expect(selected, contains('都市悬疑'));

    // 输入自定义题材并添加
    final field = find.widgetWithText(TextField, '也可自定义题材，如：民国谍战');
    expect(field, findsOneWidget);
    await tester.enterText(field, '民国谍战');
    await tester.tap(find.text('添加'));
    await tester.pumpAndSettle();
    expect(selected, contains('民国谍战'));
    // 自定义项也渲染成 chip，可再点掉
    expect(find.text('民国谍战'), findsWidgets);

    await tester.tap(find.text('民国谍战'));
    await tester.pumpAndSettle();
    expect(selected, isNot(contains('民国谍战')));
  });
}