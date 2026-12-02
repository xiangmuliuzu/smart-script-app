import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:script_app/features/seal/data/seal_models.dart';
import 'package:script_app/features/seal/data/seal_providers.dart';
import 'package:script_app/features/seal/data/seal_repository.dart';
import 'package:script_app/features/seal/seal_detail_page.dart';

void main() {
  testWidgets('seal actions stay at the bottom when the details scroll', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 480);
    tester.view.padding = const FakeViewPadding(bottom: 24);
    addTearDown(tester.view.reset);
    final repository = _SealRepository();
    await _openDetail(tester, repository);

    final edit = find.byTooltip('编辑印章');
    final delete = find.byTooltip('删除印章');
    final enable = find.byWidgetPredicate((widget) => widget is FilledButton);
    expect(find.text('启用印章'), findsOneWidget);
    final editRect = tester.getRect(edit);
    final deleteRect = tester.getRect(delete);
    final enableRect = tester.getRect(enable);
    expect(find.text('编辑印章'), findsNothing);
    expect(find.text('删除印章'), findsNothing);
    expect(find.bySemanticsLabel('编辑印章'), findsOneWidget);
    expect(find.bySemanticsLabel('删除印章'), findsOneWidget);
    expect(editRect.right, lessThan(deleteRect.left));
    expect(deleteRect.right, lessThan(enableRect.left));
    expect(enableRect.width, greaterThan(editRect.width + deleteRect.width));
    expect(enableRect.bottom, lessThan(480 - 24));
    expect(editRect.center.dy, enableRect.center.dy);
    expect(deleteRect.center.dy, enableRect.center.dy);

    await tester.drag(find.byType(ListView), const Offset(0, -250));
    await tester.pumpAndSettle();
    final scrollable = tester.state<ScrollableState>(find.byType(Scrollable));
    expect(scrollable.position.pixels, greaterThan(0));
    expect(tester.getRect(enable), enableRect);
    expect(tester.getRect(edit), editRect);
    expect(tester.getRect(delete), deleteRect);

    await tester.tap(enable);
    await tester.pumpAndSettle();
    expect(repository.enableCount, 0);
    await tester.tap(find.text('确认启用').last);
    await tester.pumpAndSettle();
    expect(repository.enableCount, 1);
    expect(find.text('停用印章'), findsOneWidget);

    await tester.tap(edit);
    await tester.pumpAndSettle();
    expect(find.text('请先停用印章'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    await tester.tap(delete);
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(repository.deleteCount, 0);
  });

  testWidgets('pending review keeps the enable action disabled',
      (tester) async {
    final repository = _SealRepository(reviewStatus: 'pending');
    await _openDetail(tester, repository);

    expect(find.byTooltip('编辑印章'), findsOneWidget);
    expect(find.byTooltip('删除印章'), findsOneWidget);
    final enable = find.byWidgetPredicate((widget) => widget is FilledButton);
    expect(find.text('启用印章'), findsOneWidget);
    expect(tester.widget<FilledButton>(enable).onPressed, isNull);
  });
}

Future<void> _openDetail(
  WidgetTester tester,
  _SealRepository repository,
) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        sealDetailProvider(1).overrideWith((ref) async => repository.detail),
        sealRepositoryProvider.overrideWithValue(repository),
      ],
      child: const MaterialApp(home: SealDetailPage(sealId: 1)),
    ),
  );
  await tester.pumpAndSettle();
}

class _SealRepository extends Fake implements SealRepository {
  _SealRepository({this.reviewStatus = 'approved'});

  final String reviewStatus;
  String sealStatus = 'disabled';
  int enableCount = 0;
  int deleteCount = 0;

  SealDetail get detail => SealDetail(
        sealId: 1,
        sealName: '测试印章',
        sealImageUrl: 'https://example.invalid/seal.png',
        reviewStatus: reviewStatus,
        sealStatus: sealStatus,
      );

  @override
  Future<void> enableSeal(int sealId) async {
    enableCount++;
    sealStatus = 'enabled';
  }

  @override
  Future<void> deleteSeal(int sealId) async {
    deleteCount++;
  }
}
