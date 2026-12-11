import 'package:flutter_test/flutter_test.dart';
import 'package:script_app/features/trade/data/trade_models.dart';

/// 交付进入审核后，后端不会实时顺延 due_at（审核耗时在恢复计时时才补回）。
/// 若前端继续按 due_at 倒数，「还在验收」的单会被读成「已逾期」，
/// 因此任务行要按 roundPauseAt 取冻结剩余，轮次行按提交/审核完成时刻取冻结剩余。
void main() {
  DemandTask pausedTask({String roundStatus = 'submitted'}) => DemandTask.fromJson({
        'demandId': 1,
        'status': 'in_progress',
        'dueAt': '2026-12-11 10:00:00',
        'overdue': 0,
        'roundStatus': roundStatus,
        'roundPauseAt': '2026-12-11 08:00:00',
      });

  group('任务行审核暂停计时', () {
    test('带 roundPauseAt 即视为计时暂停，剩余按冻结值计算', () {
      final task = pausedTask();
      expect(task.isTimerPaused, isTrue);
      expect(task.frozenRemaining, const Duration(hours: 2));
      expect(task.timerPauseLabel, '验收中·计时已暂停');
    });

    test('AI 审核中用独立文案，便于与人工验收区分', () {
      expect(pausedTask(roundStatus: 'ai_reviewing').timerPauseLabel, 'AI审核中·计时已暂停');
    });

    test('活动轮仍在计时（无 roundPauseAt）不算暂停', () {
      final task = DemandTask.fromJson({
        'demandId': 2,
        'status': 'in_progress',
        'dueAt': '2026-12-11 10:00:00',
        'roundStatus': 'pending',
      });
      expect(task.isTimerPaused, isFalse);
      expect(task.frozenRemaining, isNull);
    });

    test('提交时限已用完时剩余收敛为 0，不出现负值', () {
      final task = DemandTask.fromJson({
        'demandId': 3,
        'status': 'in_progress',
        'dueAt': '2026-12-11 08:00:00',
        'roundStatus': 'submitted',
        'roundPauseAt': '2026-12-11 10:00:00',
      });
      expect(task.frozenRemaining, Duration.zero);
    });
  });

  group('轮次行审核暂停计时', () {
    /// AI 审核段以 submittedAt 为冻结点；转人工时后端已把 AI 耗时补回 due_at，
    /// 故改用 aiReviewedAt —— 两段必须算出同样的剩余，否则审核中途会“凭空多出”时限。
    test('AI 审核转人工后剩余保持不变', () {
      final ai = DemandStage.fromJson({
        'stageId': 11,
        'status': 'ai_reviewing',
        'dueAt': '2026-12-11 10:00:00',
        'submittedAt': '2026-12-11 08:00:00',
      });
      final manual = DemandStage.fromJson({
        'stageId': 11,
        'status': 'submitted',
        'dueAt': '2026-12-11 10:20:00',
        'submittedAt': '2026-12-11 08:00:00',
        'aiReviewedAt': '2026-12-11 08:20:00',
      });
      expect(ai.frozenRemaining, const Duration(hours: 2));
      expect(manual.frozenRemaining, const Duration(hours: 2));
      expect(ai.isPausedForReview, isTrue);
      expect(manual.isPausedForReview, isTrue);
    });

    test('待交付/已驳回轮次不暂停计时', () {
      for (final status in ['pending', 'rejected']) {
        final stage = DemandStage.fromJson({
          'stageId': 12,
          'status': status,
          'dueAt': '2026-12-11 10:00:00',
          'submittedAt': '2026-12-11 08:00:00',
        });
        expect(stage.isPausedForReview, isFalse);
        expect(stage.frozenRemaining, isNull);
      }
    });
  });
}
