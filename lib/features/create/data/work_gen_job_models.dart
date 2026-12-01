/// 作品批量生成任务（后端 `sys_work_gen_job`）。
///
/// 资料确认后一次提交 N 集，任务在后台串行生成；App 只读进度，不维护本地队列。
class WorkGenJob {
  const WorkGenJob({
    required this.jobId,
    required this.workId,
    required this.status,
    required this.total,
    required this.doneCount,
    this.currentNo = 0,
    this.currentTitle = '',
    this.lastError = '',
  });

  final int jobId;
  final int workId;
  final String status;
  final int total;
  final int doneCount;
  final int currentNo;
  final String currentTitle;
  final String lastError;

  bool get isActive => status == 'queued' || status == 'running';

  bool get isPaused => status == 'paused';

  bool get isSucceeded => status == 'succeeded';

  bool get isCancelled => status == 'cancelled';

  double get ratio {
    if (total <= 0) return 0;
    return (doneCount / total).clamp(0, 1).toDouble();
  }

  factory WorkGenJob.fromJson(Map<String, dynamic> json) => WorkGenJob(
        jobId: _int(json['jobId']),
        workId: _int(json['workId']),
        status: '${json['status'] ?? ''}',
        total: _int(json['total']),
        doneCount: _int(json['doneCount']),
        currentNo: _int(json['currentNo']),
        currentTitle: '${json['currentTitle'] ?? ''}',
        lastError: '${json['lastError'] ?? ''}',
      );

  static int _int(dynamic value) {
    if (value is num) return value.toInt();
    return int.tryParse('${value ?? ''}') ?? 0;
  }
}
