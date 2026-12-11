import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:script_app/features/create/widgets/blueprint_setup_form.dart';

/// 宿主页面：像真实页面那样把 onGenreChanged 的新值回灌给表单，
/// 这样才能验证「选中值是否回显」。
class _Host extends StatefulWidget {
  const _Host({required this.onChanged, required this.initial, required this.pageCtrl});

  final ValueChanged<String> onChanged;
  final String initial;
  final PageController pageCtrl;

  @override
  State<_Host> createState() => _HostState();
}

class _HostState extends State<_Host> {
  late String genre = widget.initial;

  @override
  Widget build(BuildContext context) {
    return ProviderScope(
      child: MaterialApp(
        home: Scaffold(
          body: SizedBox(
            height: 1400,
            child: BlueprintSetupForm(
              pageController: widget.pageCtrl,
              titleController: TextEditingController(),
              ideaController: TextEditingController(),
              requirementController: TextEditingController(),
              episodeController: TextEditingController(text: '12'),
              selectedGenre: genre,
              onGenreChanged: (next) => setState(() {
                genre = next;
                widget.onChanged(next);
              }),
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
}

/// 题材是单选下拉：与 PC 用户端 el-select 一致，不接受多选集合。
void main() {
  testWidgets('题材可从预置下拉单选，也可切到自定义输入回填单值', (tester) async {
    var selected = '';
    final pageCtrl = PageController();
    addTearDown(pageCtrl.dispose);
    await tester.pumpWidget(_Host(
      initial: selected,
      onChanged: (next) => selected = next,
      pageCtrl: pageCtrl,
    ));
    await tester.pumpAndSettle();

    // 三页轮播：题材在第 2 页，先翻过去再打开下拉
    pageCtrl.jumpToPage(1);
    await tester.pumpAndSettle();

    // 打开下拉，预置题材可见
    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    expect(find.text('都市悬疑'), findsWidgets);
    expect(find.text('＋ 自定义题材'), findsOneWidget);

    // 点预置题材 → 单选回填并回显
    await tester.tap(find.text('都市悬疑').last);
    await tester.pumpAndSettle();
    expect(selected, '都市悬疑');
    expect(find.text('都市悬疑'), findsOneWidget);

    // 再次打开下拉，切到「＋ 自定义题材」→ 出现内联输入框
    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('＋ 自定义题材').last);
    await tester.pumpAndSettle();
    final field = find.byWidgetPredicate(
      (w) => w is TextField && w.decoration?.hintText == '输入自定义题材，最多 20 字',
      description: '自定义题材输入框',
    );
    expect(field, findsOneWidget);

    // 输入并完成 → 回填为单值（覆盖旧选择），且输入态收起
    await tester.enterText(field, '民国谍战');
    await tester.pumpAndSettle();
    await tester.tap(find.text('完成'));
    await tester.pumpAndSettle();
    expect(selected, '民国谍战');
    expect(find.text('民国谍战'), findsOneWidget);
    expect(field, findsNothing);
  });
}