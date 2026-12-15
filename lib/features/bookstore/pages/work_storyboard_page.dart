import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/router/route_paths.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/app_toast.dart';
import '../../../shared/widgets/common_views.dart';
import '../../video/data/video_providers.dart';
import '../data/content_providers.dart';

const _lockedMessage = '该分镜暂未开放试读，请在取得授权后查看。';

String _title(Map<String, dynamic> item) =>
    (item['chapterTitle'] ?? item['title'] ?? '未命名分镜').toString();

String _accessLabel(Map<String, dynamic> item) {
  if (item['readable'] != true) return '暂未开放';
  return item['trialEnabled'] == true ? '可试读' : '可阅读';
}

/// 一镜的结构化展示：一行镜头拆成镜号、景别/运镜（meta）、标注字段与正文。
class StoryboardShot {
  const StoryboardShot({
    required this.no,
    this.meta = '',
    this.fields = const [],
    this.body = '',
  });

  final int no;
  final String meta;
  final List<({String label, String value})> fields;
  final String body;
}

final RegExp _shotMetaWords = RegExp(
    r'特写|近景|中景|全景|远景|大特写|超远景|主观镜头|过肩镜头|航拍|跟拍|固定机位|手持镜头|推镜|拉镜|摇镜|移镜|俯拍|仰拍|平视|镜头');

final RegExp _shotFieldLine = RegExp(
    r'^(画面|景别|运镜|镜头运动|拍摄手法|台词|对白|旁白|画外音|时长|音效|音乐|人物|角色|地点|场景|动作|表情|光线|色调|构图)\s*[：:]\s*(.*)$');

/// 镜号行：镜头N / 第N镜 / 【N】，或 PC 分镜行首数字（带标点，或数字后跟「｜」段）。
({int no, String rest})? _shotHeader(String line) {
  final patterns = <RegExp>[
    RegExp(r'^(?:镜头|镜号|shot)\s*0*(\d{1,4})\s*(?:[.、:：．·\-—]\s*)?(.*)$',
        caseSensitive: false),
    RegExp(r'^第\s*0*(\d{1,4})\s*镜\s*(?:[.、:：．·\-—]\s*)?(.*)$'),
    RegExp(r'^[【\[]\s*0*(\d{1,4})\s*[】\]]\s*(.*)$'),
    RegExp(r'^0*(\d{1,4})\s*[.、:：]\s*(.*)$'),
    RegExp(r'^0*(\d{1,4})\s+(.*[｜|].*)$'),
  ];
  for (final pattern in patterns) {
    final match = pattern.firstMatch(line);
    if (match != null) {
      final no = int.tryParse(match.group(1) ?? '');
      if (no != null) return (no: no, rest: (match.group(2) ?? '').trim());
    }
  }
  return null;
}

/// 把分镜正文拆成逐镜：兼容四种写法——「镜头N」分段、字段行（画面：/台词：…）、
/// PC 的「镜号. 景别｜画面｜台词」单行格式，以及无标注的普通段落（归入镜头正文）。
/// 拆不出两镜以上时由展示组件回退为整段原文（旧分镜不受影响）。
({List<String> intro, List<StoryboardShot> shots}) parseStoryboardShots(
    String content) {
  final intro = <String>[];
  final shots = <StoryboardShot>[];
  int? currentNo;
  var meta = '';
  final fields = <({String label, String value})>[];
  final body = StringBuffer();

  void appendBody(String text) {
    if (text.isEmpty) return;
    if (body.isNotEmpty) body.write('\n');
    body.write(text);
  }

  void appendLine(String text) {
    if (fields.isNotEmpty) {
      final last = fields.removeLast();
      fields.add(
          (label: last.label, value: '${last.value}\n$text'.trim()));
    } else {
      appendBody(text);
    }
  }

  void addField(String label, String value) {
    if (label == '景别' || label == '运镜' || label == '镜头运动' || label == '拍摄手法') {
      meta = meta.isEmpty ? value : '$meta · $value';
      return;
    }
    fields.add((label: label, value: value));
  }

  void flush() {
    final no = currentNo;
    if (no == null) return;
    shots.add(StoryboardShot(
      no: no,
      meta: meta,
      fields: List.of(fields),
      body: body.toString().trim(),
    ));
    currentNo = null;
    meta = '';
    fields.clear();
    body.clear();
  }

  void feedLine(String text) {
    if (text.isEmpty) return;
    final field = _shotFieldLine.firstMatch(text);
    if (field != null) {
      addField(field.group(1)!, (field.group(2) ?? '').trim());
      return;
    }
    // PC 单行格式余段：「景别｜画面…」且本镜还没内容时拆出景别行。
    if (meta.isEmpty && fields.isEmpty && body.isEmpty && text.contains('｜')) {
      final cells = text.split('｜').map((cell) => cell.trim()).toList();
      if (cells.length > 1 && _shotMetaWords.hasMatch(cells.first)) {
        meta = cells.first;
        final rest = cells.sublist(1).where((cell) => cell.isNotEmpty);
        appendBody(rest.join(' · '));
        return;
      }
    }
    appendLine(text);
  }

  for (final raw in content.replaceAll('\r\n', '\n').split('\n')) {
    final line = raw.trim().replaceFirst(RegExp(r'^#+\s*'), '');
    if (line.isEmpty) continue;
    final header = _shotHeader(line);
    if (header != null) {
      flush();
      currentNo = header.no;
      if (header.rest.isNotEmpty) feedLine(header.rest);
      continue;
    }
    if (currentNo == null) {
      intro.add(line);
    } else {
      feedLine(line);
    }
  }
  flush();
  return (intro: intro, shots: shots);
}

/// 分镜正文展示：能拆出两镜以上时逐镜出卡（镜号 + 景别/运镜 + 字段/正文），
/// 否则整段原文展示（与旧版一致）。
class StoryboardShotList extends StatelessWidget {
  const StoryboardShotList({
    super.key,
    required this.content,
    this.textStyle = const TextStyle(fontSize: 17, height: 1.8),
    this.onMakeVideo,
    this.onMakeAllVideos,
  });

  final String content;
  final TextStyle textStyle;

  /// 非空时每镜卡片右下角显示「视频制作」，回调传镜头号。
  final ValueChanged<int>? onMakeVideo;

  /// 非空时列表顶部显示「批量生成视频」。
  final VoidCallback? onMakeAllVideos;

  @override
  Widget build(BuildContext context) {
    final parsed = parseStoryboardShots(content);
    if (parsed.shots.length < 2) {
      return SelectableText(
        content.trim(),
        style: textStyle.copyWith(color: AppColors.text1),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (onMakeAllVideos != null) ...[
          Align(
            alignment: Alignment.centerRight,
            child: OutlinedButton.icon(
              onPressed: onMakeAllVideos,
              icon: const Icon(Icons.videocam_outlined, size: 18),
              label: const Text('批量生成视频'),
            ),
          ),
          const SizedBox(height: 12),
        ],
        for (final line in parsed.intro)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Text(line,
                style: const TextStyle(
                    fontSize: 14.5, height: 1.7, color: AppColors.text2)),
          ),
        for (var i = 0; i < parsed.shots.length; i++) ...[
          if (i > 0) const SizedBox(height: 10),
          _StoryboardShotCard(
            shot: parsed.shots[i],
            onMakeVideo:
                onMakeVideo == null ? null : () => onMakeVideo!(parsed.shots[i].no),
          ),
        ],
      ],
    );
  }
}

class _StoryboardShotCard extends StatelessWidget {
  const _StoryboardShotCard({required this.shot, this.onMakeVideo});

  final StoryboardShot shot;
  final VoidCallback? onMakeVideo;

  @override
  Widget build(BuildContext context) {
    final hasContent = shot.fields.isNotEmpty || shot.body.isNotEmpty;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.divider),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: AppColors.primaryTint,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  shot.no.toString().padLeft(2, '0'),
                  style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: AppColors.primary),
                ),
              ),
              const SizedBox(width: 8),
              Text('镜头 ${shot.no}',
                  style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: AppColors.text1)),
              if (shot.meta.isNotEmpty) ...[
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    shot.meta,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 11.5, color: AppColors.text3),
                  ),
                ),
              ],
            ],
          ),
          if (!hasContent)
            const Padding(
              padding: EdgeInsets.only(top: 8),
              child: Text('（这一镜还没有内容）',
                  style: TextStyle(
                      fontSize: 14, height: 1.6, color: AppColors.text3)),
            )
          else ...[
            if (shot.fields.isNotEmpty) const SizedBox(height: 10),
            for (final field in shot.fields)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: 46,
                      child: Text(field.label,
                          style: const TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                              height: 1.65,
                              color: AppColors.text3)),
                    ),
                    Expanded(
                      child: SelectableText(field.value,
                          style: const TextStyle(
                              fontSize: 14,
                              height: 1.7,
                              color: AppColors.text2)),
                    ),
                  ],
                ),
              ),
            if (shot.body.isNotEmpty)
              SelectableText(shot.body,
                  style: const TextStyle(
                      fontSize: 14.5, height: 1.75, color: AppColors.text1)),
          ],
          if (onMakeVideo != null) ...[
            const SizedBox(height: 6),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                onPressed: onMakeVideo,
                icon: const Icon(Icons.videocam_outlined, size: 18),
                label: const Text('视频制作'),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// 与章节目录同级。点击目录项进入新页面，正文不在目录里展开。
class WorkStoryboardPage extends ConsumerWidget {
  const WorkStoryboardPage({super.key, required this.workId, this.title});

  final int workId;
  final String? title;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final provider = workStoryboardsProvider(workId);
    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        title: Text(title?.isNotEmpty == true ? '${title!} · 分镜目录' : '分镜目录'),
      ),
      body: ref.watch(provider).when(
            loading: () => const LoadingView(message: '正在加载分镜目录'),
            error: (error, __) => ErrorView(
              message: _errorMessage(error, '分镜目录加载失败，请重试'),
              onRetry: () => ref.invalidate(provider),
            ),
            data: (items) => items.isEmpty
                ? const EmptyView(
                    message: '暂无分镜内容',
                    icon: Icons.movie_filter_outlined,
                  )
                : ListView.separated(
                    padding: const EdgeInsets.all(12),
                    itemCount: items.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 10),
                    itemBuilder: (context, index) {
                      final item = items[index];
                      final readable = item['readable'] == true;
                      final storyboardId =
                          int.tryParse(item['storyboardId'].toString());
                      final shotCount = item['shotCount'] ?? item['totalShots'];
                      return Card(
                        elevation: 0,
                        color: AppColors.card,
                        child: ListTile(
                          leading: CircleAvatar(
                            backgroundColor: AppColors.primaryTint,
                            child: Text('${index + 1}',
                                style:
                                    const TextStyle(color: AppColors.primary)),
                          ),
                          title: Text(_title(item)),
                          subtitle: Text([
                            if (shotCount != null) '$shotCount 个镜头',
                            _accessLabel(item),
                          ].join(' · ')),
                          trailing: Icon(readable
                              ? Icons.chevron_right
                              : Icons.lock_outline),
                          onTap: () {
                            if (!readable || storyboardId == null) {
                              ScaffoldMessenger.of(context)
                                  .showSnackBar(SnackBar(
                                content: Text(
                                    readable ? '分镜暂时无法打开' : _lockedMessage),
                              ));
                              return;
                            }
                            Navigator.of(context).push(MaterialPageRoute<void>(
                              builder: (_) => StoryboardReadPage(
                                workId: workId,
                                storyboardId: storyboardId,
                                title: _title(item),
                              ),
                            ));
                          },
                        ),
                      );
                    },
                  ),
          ),
    );
  }
}

class StoryboardReadPage extends ConsumerWidget {
  const StoryboardReadPage({
    super.key,
    required this.workId,
    required this.storyboardId,
    required this.title,
  });

  final int workId;
  final int storyboardId;
  final String title;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final provider = storyboardReadProvider((workId: workId, storyboardId: storyboardId));
    return Scaffold(
      backgroundColor: AppColors.card,
      appBar: AppBar(title: const Text('分镜阅读')),
      body: ref.watch(provider).when(
            skipLoadingOnRefresh: false,
            loading: () => const LoadingView(message: '正在加载分镜正文'),
            error: (error, __) => ErrorView(
              message: _errorMessage(error, '分镜正文加载失败，请重试'),
              onRetry: () => ref.invalidate(provider),
            ),
            data: (items) {
              Map<String, dynamic>? storyboard;
              for (final item in items) {
                if (item['storyboardId'].toString() ==
                    storyboardId.toString()) {
                  storyboard = item;
                  break;
                }
              }
              if (storyboard == null) {
                return const EmptyView(message: '该分镜已不在目录中');
              }
              final board = storyboard;
              if (storyboard['readable'] != true) {
                return const EmptyView(
                    message: _lockedMessage, icon: Icons.lock_outline);
              }
              final content = (storyboard['content'] ?? '').toString().trim();
              if (content.isEmpty) {
                return const EmptyView(message: '暂无分镜正文');
              }
              return SafeArea(
                top: false,
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(22, 24, 22, 40),
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 680),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(title.isEmpty ? _title(storyboard) : title,
                              style: Theme.of(context).textTheme.headlineSmall),
                          const SizedBox(height: 8),
                          Text(_accessLabel(storyboard),
                              style: const TextStyle(color: AppColors.text3)),
                          const SizedBox(height: 12),
                          const Divider(),
                          const SizedBox(height: 12),
                          StoryboardShotList(
                            content: content,
                            onMakeVideo: (shotNo) => context.push(
                              RoutePath.videoGenerateUrl(
                                workId: workId,
                                storyboardId: storyboardId,
                                shotNo: shotNo,
                              ),
                            ),
                            onMakeAllVideos: () => _batchMakeVideos(
                              context,
                              ref,
                              storyboardId: storyboardId,
                              title: title.isEmpty
                                  ? _title(board)
                                  : title,
                              shotCount:
                                  parseStoryboardShots(content).shots.length,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
    );
  }
}

/// 按镜头逐条创建视频生成任务；每条独立提交，单条失败不阻断其余镜头。
Future<void> _batchMakeVideos(
  BuildContext context,
  WidgetRef ref, {
  required int storyboardId,
  required String title,
  required int shotCount,
}) async {
  if (shotCount <= 0) return;
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('批量生成视频'),
      content: Text('将按镜头逐条生成视频：共 $shotCount 个镜头，每个镜头一条。确认继续？'),
      actions: [
        TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消')),
        FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('开始生成')),
      ],
    ),
  );
  if (confirmed != true || !context.mounted) return;
  final progress = ValueNotifier<int>(0);
  showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => AlertDialog(
      content: ValueListenableBuilder<int>(
        valueListenable: progress,
        builder: (_, value, __) => Text('批量生成中…（$value/$shotCount）'),
      ),
    ),
  );
  var ok = 0;
  var failed = 0;
  try {
    for (var shotNo = 1; shotNo <= shotCount; shotNo++) {
      try {
        await ref.read(videoRepositoryProvider).createFromStoryboard(
              storyboardId: storyboardId,
              shotNo: shotNo,
              title: '$title·镜头$shotNo',
            );
        ok++;
      } on Object {
        failed++;
      }
      progress.value = shotNo;
    }
  } finally {
    if (context.mounted) Navigator.of(context).pop();
    progress.dispose();
  }
  if (!context.mounted) return;
  showAppToast(
    context,
    failed == 0
        ? '批量生成完成：成功 $ok 条'
        : '批量生成完成：成功 $ok 条，失败 $failed 条',
  );
}

String _errorMessage(Object error, String fallback) {
  if (error is ApiException && error.message.trim().isNotEmpty) {
    return error.message;
  }
  return fallback;
}
