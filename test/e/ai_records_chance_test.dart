// E 模块 阶段3：AI 记录页 + AI 机会页（含大纲记录增量）。
//
// 覆盖：
//   - AI 机会页：可用次数、累计获得/消耗/补偿、兑换比例、流水正负号；
//   - AI 机会页：加载失败显示重试；
//   - AI 记录页：大纲/写作/润色列表、类型筛选、展开详情；
//   - AI 记录页：空态与失败提示。
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:script_app/core/network/api_exception.dart';
import 'package:script_app/features/welfare/retired_quota_page.dart';
import 'package:script_app/features/ai/ai_record_page.dart';
import 'package:script_app/features/ai/data/ai_models.dart';
import 'package:script_app/features/ai/data/ai_providers.dart';
import 'package:script_app/features/ai/data/ai_repository.dart';

const _balance = AiQuotaBalance(
  available: 7,
  totalEarned: 12,
  totalConsumed: 5,
  totalRefunded: 2,
  rate: 10,
  records: [
    AiQuotaRecord(
      changeType: 'consume',
      changeAmount: 1,
      balanceAfter: 7,
      businessType: 'capability',
      createTime: '2026-10-14 09:30:46',
    ),
    AiQuotaRecord(
      changeType: 'earn',
      changeAmount: 5,
      balanceAfter: 8,
      source: 'EXCHANGE',
      createTime: '2026-10-14 09:30:40',
    ),
    AiQuotaRecord(
      changeType: 'refund',
      changeAmount: 1,
      balanceAfter: 7,
      createTime: '2026-10-13 16:32:00',
    ),
  ],
);

const _writeRecords = [
  AiWriteRecord(
    recordId: 1,
    title: '都市夜景提示词',
    writeType: 'write',
    inputPrompt: '请写一段都市夜景',
    outputContent: '夜色里，霓虹闪烁，风穿过空荡的街道。',
    wordCount: 20,
    aiModel: 'deepseek-flash',
    tokensUsed: 500,
    status: 'success',
    createdAt: '2026-10-14 09:30',
  ),
  AiWriteRecord(
    recordId: 2,
    title: '润色一段对话',
    writeType: 'polish',
    inputPrompt: '他很生气地走了。',
    outputContent: '他攥紧拳头，转身离去。',
    wordCount: 12,
    aiModel: 'deepseek-flash',
    status: 'success',
    createdAt: '2026-10-13 16:32',
  ),
  AiWriteRecord(
    recordId: 3,
    title: '大纲测试主题',
    writeType: 'outline',
    inputPrompt: '灵感：废土世界重建\n类型：科幻',
    outputContent: '第一幕：废土求生',
    wordCount: 8,
    aiModel: 'deepseek-flash',
    status: 'success',
    createdAt: '2026-10-14 15:10:16',
  ),
];

/// 可控假仓库：实现 writeRecords（支持真实分页断言）与批量删除。
class _FakeRecordsRepo implements AiRepository {
  _FakeRecordsRepo({
    this.records = const [],
    this.fail = false,
  });

  final List<AiWriteRecord> records;
  final bool fail;
  final List<(int page, int pageSize)> calls = [];
  final List<List<int>> deletedBatches = [];

  @override
  Future<AiPageResult<AiWriteRecord>> writeRecords({
    int page = 1,
    int pageSize = 20,
  }) async {
    calls.add((page, pageSize));
    if (fail) throw ApiException('加载失败');
    final start = (page - 1) * pageSize;
    if (start >= records.length) {
      return AiPageResult(total: records.length, list: const []);
    }
    final end = (start + pageSize).clamp(0, records.length);
    return AiPageResult(
      total: records.length,
      list: records.sublist(start, end),
    );
  }

  @override
  Future<int> deleteWriteRecords(List<int> recordIds) async {
    deletedBatches.add(List<int>.of(recordIds));
    records.removeWhere((r) => recordIds.contains(r.recordId));
    return recordIds.length;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError(invocation.memberName.toString());
}

/// 同一作品（work_id=216）的三次调用 + 一条无作品归属的润色记录。
List<AiWriteRecord> _oneWorkCreation() => [
      AiWriteRecord(
        recordId: 1899,
        title: '《深夜便利店的第七位客人》第2章',
        writeType: 'chapter-meta',
        inputPrompt: '提取第2章元信息',
        outputContent: '{"roles":["林深"]}',
        workId: 216,
        tokensUsed: 300,
        status: 'success',
        createdAt: '2026-12-10 11:53:10',
      ),
      AiWriteRecord(
        recordId: 1892,
        title: '第2集：账册与火',
        writeType: 'chapter-summary',
        inputPrompt: '生成本集简介',
        outputContent: '老人留下的账册牵出旧案。',
        workId: 216,
        tokensUsed: 200,
        status: 'success',
        createdAt: '2026-12-10 11:53:06',
      ),
      AiWriteRecord(
        recordId: 1888,
        title: '[起稿]《深夜便利店的第七位客人》',
        writeType: 'blueprint',
        inputPrompt: '灵感：深夜便利店与穿门老人',
        outputContent:
            '{"status":"confirmed","workId":216,"storySummary":"每晚十点，老人推门而来。"}',
        workId: 216,
        tokensUsed: 1500,
        status: 'confirmed',
        createdAt: '2026-12-10 11:50:31',
      ),
      AiWriteRecord(
        recordId: 900,
        title: '润色一段对话',
        writeType: 'polish',
        inputPrompt: '他很生气地走了。',
        outputContent: '他攥紧拳头，转身离去。',
        tokensUsed: 120,
        status: 'success',
        createdAt: '2026-12-10 10:00:00',
      ),
    ];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // ================================================================
  group('E 阶段3-A AI 机会页（去次数化后已下线）', () {
    testWidgets('显示下线提示页，不再展示次数余额/兑换比例', (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            aiBalanceProvider.overrideWith((ref) async => _balance),
          ],
          child: const MaterialApp(home: RetiredQuotaPage.chance()),
        ),
      );
      await tester.pumpAndSettle();

      // 下线提示
      expect(find.text('该功能已下线'), findsOneWidget);
      expect(find.textContaining('按实际消耗的 token 直接从积分中扣减'),
          findsOneWidget);
      // 不再展示旧次数资产
      expect(find.text('可用 AI 机会'), findsNothing);
      expect(find.text('10 积分 = 1 次，只能积分换次数'), findsNothing);
    });
  });

  // ================================================================
  group('E 阶段3-B AI 记录页', () {
    testWidgets('列表显示 + 类型标签 + 展开输入输出', (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final fake = _FakeRecordsRepo(
        records: _writeRecords,
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [aiRepositoryProvider.overrideWithValue(fake)],
          child: const MaterialApp(home: AiRecordPage()),
        ),
      );
      await tester.pumpAndSettle();

      // 三类记录标题
      expect(find.text('大纲测试主题'), findsOneWidget);
      expect(find.text('都市夜景提示词'), findsOneWidget);
      expect(find.text('润色一段对话'), findsOneWidget);
      expect(find.text('AI 剧本'), findsWidgets);
      expect(find.text('AI 续写'), findsWidgets);
      expect(find.text('AI 润色'), findsWidgets);

      // 展开写作卡片
      await tester.tap(find.text('都市夜景提示词'));
      await tester.pumpAndSettle();
      expect(find.text('输入'), findsOneWidget);
      expect(find.text('请写一段都市夜景'), findsOneWidget);
      expect(find.text('输出'), findsOneWidget);
      expect(find.text('夜色里，霓虹闪烁，风穿过空荡的街道。'), findsOneWidget);
      expect(find.text('字数 20'), findsOneWidget);
      expect(find.text('消耗 500 token'), findsOneWidget);
      expect(find.text('模型 deepseek-flash'), findsNothing);
    });

    testWidgets('大纲筛选：只显示大纲并展开输入输出', (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final fake = _FakeRecordsRepo(
        records: _writeRecords,
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [aiRepositoryProvider.overrideWithValue(fake)],
          child: const MaterialApp(home: AiRecordPage()),
        ),
      );
      await tester.pumpAndSettle();

      // 筛 AI 剧本（.first 为筛选条 chip）
      await tester.tap(find.text('AI 剧本').first);
      await tester.pumpAndSettle();
      expect(find.text('大纲测试主题'), findsOneWidget);
      expect(find.text('都市夜景提示词'), findsNothing);
      expect(find.text('润色一段对话'), findsNothing);

      // 展开大纲卡片：与写作/润色一致展示输入/输出，不展示模型
      await tester.tap(find.text('大纲测试主题'));
      await tester.pumpAndSettle();
      expect(find.text('输入'), findsOneWidget);
      expect(find.text('灵感：废土世界重建\n类型：科幻'), findsOneWidget);
      expect(find.text('输出'), findsOneWidget);
      expect(find.text('第一幕：废土求生'), findsOneWidget);
      expect(find.text('字数 8'), findsOneWidget);
      expect(find.text('模型 deepseek-flash'), findsNothing);
    });

    testWidgets('类型筛选：只显示写作或润色', (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final fake = _FakeRecordsRepo(
        records: _writeRecords,
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [aiRepositoryProvider.overrideWithValue(fake)],
          child: const MaterialApp(home: AiRecordPage()),
        ),
      );
      await tester.pumpAndSettle();

      // 筛 AI 续写（.first 为筛选条 chip）
      await tester.tap(find.text('AI 续写').first);
      await tester.pumpAndSettle();
      expect(find.text('都市夜景提示词'), findsOneWidget);
      expect(find.text('润色一段对话'), findsNothing);
      expect(find.text('AI 大纲请求'), findsNothing);

      // 改筛 AI 润色
      await tester.tap(find.text('AI 润色').first);
      await tester.pumpAndSettle();
      expect(find.text('都市夜景提示词'), findsNothing);
      expect(find.text('润色一段对话'), findsOneWidget);
    });

    testWidgets('展开后一键复制输出按钮与提示', (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final fake = _FakeRecordsRepo(
        records: _writeRecords,
      );

      // mock 剪贴板平台通道
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async => null,
      );
      addTearDown(() => tester.binding.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null));

      await tester.pumpWidget(
        ProviderScope(
          overrides: [aiRepositoryProvider.overrideWithValue(fake)],
          child: const MaterialApp(home: AiRecordPage()),
        ),
      );
      await tester.pumpAndSettle();

      // 展开写作卡片
      await tester.tap(find.text('都市夜景提示词'));
      await tester.pumpAndSettle();

      // 应存在「复制输出」按钮
      expect(find.text('复制输出'), findsOneWidget);

      // 点击复制：出现成功提示
      await tester.tap(find.text('复制输出'));
      await tester.pumpAndSettle();
      expect(find.text('已复制输出'), findsOneWidget);
    });

    testWidgets('输出为空时复制提示', (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final fake = _FakeRecordsRepo(
        records: [
          const AiWriteRecord(
            recordId: 9,
            title: '空输出',
            writeType: 'outline',
            inputPrompt: '灵感：空',
            outputContent: '',
            wordCount: 0,
            aiModel: 'deepseek-flash',
            status: 'success',
            createdAt: '2026-10-14 09:00',
          ),
        ],
      );

      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async => null,
      );
      addTearDown(() => tester.binding.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null));

      await tester.pumpWidget(
        ProviderScope(
          overrides: [aiRepositoryProvider.overrideWithValue(fake)],
          child: const MaterialApp(home: AiRecordPage()),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('空输出'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('复制输出'));
      await tester.pumpAndSettle();
      expect(find.text('输出为空，无法复制'), findsOneWidget);
    });

    testWidgets('空态提示', (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            aiRepositoryProvider
                .overrideWithValue(_FakeRecordsRepo()),
          ],
          child: const MaterialApp(home: AiRecordPage()),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('暂无记录'), findsOneWidget);
    });

    testWidgets('失败提示', (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            aiRepositoryProvider
                .overrideWithValue(_FakeRecordsRepo(fail: true)),
          ],
          child: const MaterialApp(home: AiRecordPage()),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('记录加载失败'), findsOneWidget);
    });

    testWidgets('首屏仅加载前 20 条，下滑到底部才加载下一页', (tester) async {
      tester.view.physicalSize = const Size(412, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final allRecords = List<AiWriteRecord>.generate(
        25,
        (i) => AiWriteRecord(
          recordId: 100 - i,
          title: '第 ${i + 1} 条创作记录',
          writeType: 'write',
          inputPrompt: '输入 ${i + 1}',
          outputContent: '输出 ${i + 1}',
          wordCount: 100,
          createdAt: '2026-11-25 10:${(59 - i).toString().padLeft(2, '0')}',
        ),
      );
      final fake = _FakeRecordsRepo(records: allRecords);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [aiRepositoryProvider.overrideWithValue(fake)],
          child: const MaterialApp(home: AiRecordPage()),
        ),
      );
      await tester.pumpAndSettle();

      // 首屏只发一次请求且 pageSize = 20，不显示左上角「已加载 X / Y 条」
      expect(fake.calls, [(1, 20)]);
      expect(find.text('第 1 条创作记录'), findsOneWidget);
      expect(find.textContaining('已加载 20'), findsNothing);

      // 下滑到底部触发加载第 2 页
      await tester.drag(find.byType(ListView), const Offset(0, -3000));
      await tester.pumpAndSettle();

      expect(fake.calls, [(1, 20), (2, 20)]);
      await tester.drag(find.byType(ListView), const Offset(0, -1500));
      await tester.pumpAndSettle();
      expect(find.text('第 25 条创作记录'), findsOneWidget);
      expect(find.text('已加载全部记录'), findsOneWidget);
    });

    testWidgets('记录管理模式下选择框与记录标题不重合且点击可勾选', (tester) async {
      tester.view.physicalSize = const Size(412, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final fake = _FakeRecordsRepo(records: _writeRecords);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [aiRepositoryProvider.overrideWithValue(fake)],
          child: const MaterialApp(home: AiRecordPage()),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('记录管理'));
      await tester.pumpAndSettle();

      final firstCheckbox = find.byType(Checkbox).first;
      final firstTitle = find.text('大纲测试主题');
      final checkboxRect = tester.getRect(firstCheckbox);
      final titleRect = tester.getRect(firstTitle);

      // 选择框完全位于标题左侧，不重叠
      expect(checkboxRect.right, lessThanOrEqualTo(titleRect.left));

      await tester.tap(firstCheckbox);
      await tester.pumpAndSettle();
      expect(find.text('删除所选 1'), findsOneWidget);
    });

    testWidgets('「全部」按 work_id 合并：同一作品的多次调用算一条创作记录',
        (tester) async {
      tester.view.physicalSize = const Size(412, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final fake = _FakeRecordsRepo(records: _oneWorkCreation());

      await tester.pumpWidget(
        ProviderScope(
          overrides: [aiRepositoryProvider.overrideWithValue(fake)],
          child: const MaterialApp(home: AiRecordPage()),
        ),
      );
      await tester.pumpAndSettle();

      // 三条 work_id=216 的记录合成一条，成员标题折叠时不出现
      expect(find.text('一次创作'), findsOneWidget);
      expect(find.text('3 次调用'), findsOneWidget);
      expect(find.text('《深夜便利店的第七位客人》第2章'), findsNothing);
      expect(find.text('第2集：账册与火'), findsNothing);
      // 无作品归属的润色记录仍按单条展示
      expect(find.text('润色一段对话'), findsOneWidget);

      // 展开合并条目：调用构成 + 每次调用的标题 + 作品资料入口
      await tester.tap(find.text('深夜便利店的第七位客人'));
      await tester.pumpAndSettle();
      expect(find.text('调用构成'), findsOneWidget);
      expect(find.text('章节元信息 1 次 · 章节摘要 1 次 · 作品资料 1 次'),
          findsOneWidget);
      expect(find.text('《深夜便利店的第七位客人》第2章'), findsOneWidget);
      expect(find.text('第2集：账册与火'), findsOneWidget);
      expect(find.text('查看作品资料'), findsOneWidget);
      expect(find.text('消耗 2000 token'), findsOneWidget);

      // 按类型筛选时不再合并，逐条展示原始记录
      await tester.tap(find.text('AI 润色').first);
      await tester.pumpAndSettle();
      expect(find.text('一次创作'), findsNothing);
      expect(find.text('润色一段对话'), findsOneWidget);
    });

    testWidgets('记录管理：勾选作品合并条目即整组删除全部成员记录',
        (tester) async {
      tester.view.physicalSize = const Size(412, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final fake = _FakeRecordsRepo(records: _oneWorkCreation());

      await tester.pumpWidget(
        ProviderScope(
          overrides: [aiRepositoryProvider.overrideWithValue(fake)],
          child: const MaterialApp(home: AiRecordPage()),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('记录管理'));
      await tester.pumpAndSettle();

      // 第一项是作品合并条目，勾选后计数仍按「项」，删除条数按成员记录数
      await tester.tap(find.byType(Checkbox).first);
      await tester.pumpAndSettle();
      expect(find.text('删除所选 1'), findsOneWidget);

      await tester.tap(find.text('删除所选 1'));
      await tester.pumpAndSettle();
      expect(find.textContaining('删除选中的 1 项记录（共 3 条）'), findsOneWidget);
      await tester.tap(find.text('删除'));
      await tester.pumpAndSettle();

      expect(fake.deletedBatches, [
        [1899, 1892, 1888]
      ]);
      expect(find.text('已删除 3 条记录'), findsOneWidget);
      expect(find.text('一次创作'), findsNothing);
      expect(find.text('润色一段对话'), findsOneWidget);
    });
  });
}
