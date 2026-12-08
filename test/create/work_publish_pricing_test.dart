// 上架定价前置：与后端 WorkShelfPricingGuard 同口径。
// 定价不完整时先显示原因并拦住请求，定价完整才走确认弹窗。
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:script_app/core/network/api_client.dart';
import 'package:script_app/features/create/data/author_work_models.dart';
import 'package:script_app/features/create/data/author_work_providers.dart';
import 'package:script_app/features/create/data/author_work_repository.dart';
import 'package:script_app/features/create/widgets/work_publish_tab.dart';

class _RecordingRepository extends AuthorWorkRepository {
  _RecordingRepository() : super(ApiClient(Dio()));

  final List<(int, String)> calls = <(int, String)>[];

  @override
  Future<void> changeShelfStatus(int workId, String status) async {
    calls.add((workId, status));
  }
}

AuthorWorkDetail _detail(AuthorWorkItem work) => AuthorWorkDetail(
      work: work,
      shelfStatus: 'off_shelf',
      chapters: const [
        AuthorChapterItem(chapterId: 1, chapterNo: 1, chapterTitle: '第一章'),
      ],
    );

Widget _host(AuthorWorkDetail detail, _RecordingRepository repo) => ProviderScope(
      overrides: [
        authorWorkRepositoryProvider.overrideWithValue(repo),
        authorReviewRecordsProvider
            .overrideWith((ref, workId) => Future<List<ReviewRecordItem>>.value(const [])),
      ],
      child: MaterialApp(
        home: Scaffold(body: WorkPublishTab(workId: 7, detail: detail)),
      ),
    );

void main() {
  test('模型层：三种定价缺口对应固定文案', () {
    const unregistered = AuthorWorkItem(workId: 7, status: 'published');
    expect(unregistered.publishPricingBlockReason, '该作品尚未登记版权，上架前请先设置标价');
    expect(const AuthorWorkItem(workId: 7, status: 'published', price: 0)
        .publishPricingBlockReason, '该作品尚未登记版权，上架前请先设置标价');
    expect(const AuthorWorkItem(workId: 7, status: 'published', price: 199)
        .publishPricingBlockReason, isNull);

    const registeredNoTier = AuthorWorkItem(
        workId: 7, status: 'published', copyrightRegistrationStatus: 'registered');
    expect(registeredNoTier.publishPricingBlockReason,
        '该作品已登记版权，上架前请至少设置一种合作方式及其标价');

    const registeredHalfPriced = AuthorWorkItem(
      workId: 7,
      status: 'published',
      copyrightRegistrationStatus: 'registered',
      priceNonExclusive: 499,
      priceExclusive: 0,
    );
    expect(registeredHalfPriced.publishPricingBlockReason,
        '已登记版权的作品上架前须设置「独家授权」的标价');

    const registeredReady = AuthorWorkItem(
      workId: 7,
      status: 'published',
      copyrightRegistrationStatus: 'registered',
      priceNonExclusive: 499,
      priceExclusive: 899,
    );
    expect(registeredReady.publishPricingBlockReason, isNull);
  });

  testWidgets('未确权无标价：上架按钮给出原因且不发请求', (tester) async {
    final repo = _RecordingRepository();
    await tester.pumpWidget(_host(
      _detail(const AuthorWorkItem(workId: 7, status: 'published')),
      repo,
    ));
    await tester.pumpAndSettle();

    const reason = '该作品尚未登记版权，上架前请先设置标价';
    expect(find.text(reason), findsOneWidget);

    await tester.tap(find.text('上架到书城'));
    await tester.pump();

    expect(find.byType(SnackBar), findsOneWidget);
    expect(repo.calls, isEmpty);
  });

  testWidgets('定价完整：确认后按 on_shelf 上架', (tester) async {
    final repo = _RecordingRepository();
    await tester.pumpWidget(_host(
      _detail(const AuthorWorkItem(workId: 7, status: 'published', price: 199)),
      repo,
    ));
    await tester.pumpAndSettle();

    await tester.tap(find.text('上架到书城'));
    await tester.pumpAndSettle();
    expect(find.text('上架到书城'), findsNWidgets(2)); // 按钮 + 确认弹窗标题

    await tester.tap(find.widgetWithText(FilledButton, '确认'));
    await tester.pumpAndSettle();

    expect(repo.calls, [(7, 'on_shelf')]);
  });
}
