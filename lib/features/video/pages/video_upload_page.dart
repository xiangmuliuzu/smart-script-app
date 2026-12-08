import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/app_toast.dart';
import '../../../shared/widgets/common_views.dart';
import '../../bookstore/data/content_providers.dart';
import '../../create/data/author_work_models.dart';
import '../../create/data/author_work_providers.dart';
import '../data/video_providers.dart';

/// 上传本地视频：选作品（可选绑定分镜）+ 选文件 + 标题。
class VideoUploadPage extends ConsumerStatefulWidget {
  const VideoUploadPage({super.key, this.workId});

  final int? workId;

  @override
  ConsumerState<VideoUploadPage> createState() => _VideoUploadPageState();
}

class _VideoUploadPageState extends ConsumerState<VideoUploadPage> {
  static const _maxBytes = 500 * 1024 * 1024;
  static const _worksQuery = (status: 'all', page: 1, pageSize: 50);

  final _titleController = TextEditingController();

  int? _workId;
  int? _storyboardId;
  String? _filePath;
  String? _fileName;
  int _fileSize = 0;
  bool _uploading = false;

  @override
  void initState() {
    super.initState();
    _workId = (widget.workId ?? 0) > 0 ? widget.workId : null;
  }

  @override
  void dispose() {
    _titleController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final worksAsync = ref.watch(myWorksPageProvider(_worksQuery));
    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(title: const Text('上传视频')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        children: [
          const _SectionTitle(title: '选择作品'),
          worksAsync.when(
            skipLoadingOnRefresh: true,
            loading: () => const Padding(
              padding: EdgeInsets.symmetric(vertical: 18),
              child: LoadingView(message: '加载作品…'),
            ),
            error: (error, _) => _InlineRetry(
              message: error is ApiException ? error.message : '加载作品失败',
              onRetry: () =>
                  ref.invalidate(myWorksPageProvider(_worksQuery)),
            ),
            data: (page) {
              final works = page.list;
              if (works.isEmpty) {
                return const _InlineHint('还没有作品，先创建作品再上传视频');
              }
              final selected = _selectedWork(works);
              return _PickerTile(
                icon: Icons.menu_book_outlined,
                label: selected?.title ?? '请选择作品',
                muted: selected == null,
                onTap: () => _pickWork(works),
              );
            },
          ),
          const SizedBox(height: 18),
          const _SectionTitle(title: '选择视频文件', trailing: '不超过 500MB'),
          GestureDetector(
            onTap: _uploading ? null : _pickFile,
            child: Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: AppColors.card,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: _filePath == null
                      ? AppColors.divider
                      : AppColors.primary,
                ),
              ),
              child: _filePath == null
                  ? const Column(
                      children: [
                        Icon(
                          Icons.video_call_outlined,
                          size: 34,
                          color: AppColors.text3,
                        ),
                        SizedBox(height: 8),
                        Text(
                          '点击选择本地视频',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: AppColors.text1,
                          ),
                        ),
                        SizedBox(height: 3),
                        Text(
                          '支持 mp4 / mov 等常见格式',
                          style: TextStyle(
                            fontSize: 11,
                            color: AppColors.text3,
                          ),
                        ),
                      ],
                    )
                  : Row(
                      children: [
                        Container(
                          width: 46,
                          height: 46,
                          decoration: BoxDecoration(
                            color: AppColors.fill,
                            borderRadius: BorderRadius.circular(9),
                          ),
                          child: const Icon(
                            Icons.movie_creation_outlined,
                            size: 22,
                            color: AppColors.text2,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                _fileName ?? '已选择视频',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                  color: AppColors.text1,
                                ),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                _formatSize(_fileSize),
                                style: const TextStyle(
                                  fontSize: 11,
                                  color: AppColors.text3,
                                ),
                              ),
                            ],
                          ),
                        ),
                        TextButton(
                          onPressed: _uploading ? null : _pickFile,
                          child: const Text(
                            '重选',
                            style: TextStyle(
                              fontSize: 12,
                              color: AppColors.primary,
                            ),
                          ),
                        ),
                      ],
                    ),
            ),
          ),
          const SizedBox(height: 18),
          const _SectionTitle(title: '绑定分镜', trailing: '可选'),
          _buildStoryboardPicker(),
          const SizedBox(height: 18),
          const _SectionTitle(title: '视频标题', trailing: '可选'),
          _InputCard(
            child: TextField(
              controller: _titleController,
              maxLength: 50,
              style: const TextStyle(fontSize: 13, color: AppColors.text1),
              decoration: const InputDecoration(
                isDense: true,
                border: InputBorder.none,
                hintText: '默认使用作品标题',
                hintStyle: TextStyle(fontSize: 13, color: AppColors.text3),
                counterText: '',
              ),
            ),
          ),
        ],
      ),
      bottomNavigationBar: _buildSubmitBar(),
    );
  }

  Widget _buildStoryboardPicker() {
    final workId = _workId;
    if (workId == null) {
      return const _InlineHint('先选择作品；绑定分镜后可在合集里按分镜追溯');
    }
    final async = ref.watch(workStoryboardsProvider(workId));
    return async.when(
      skipLoadingOnRefresh: true,
      loading: () => const _InlineHint('加载分镜…'),
      error: (_, __) => const _InlineHint('分镜加载失败，可不绑定直接上传'),
      data: (items) {
        final storyboards =
            items.where((item) => (item['storyboardId'] as num?) != null).toList();
        if (storyboards.isEmpty) {
          return const _InlineHint('这个作品还没有分镜，可直接上传');
        }
        final selected = _storyboardId == null
            ? null
            : storyboards.cast<Map<String, dynamic>?>().firstWhere(
                  (item) =>
                      (item?['storyboardId'] as num?)?.toInt() ==
                      _storyboardId,
                  orElse: () => null,
                );
        return _PickerTile(
          icon: Icons.format_list_bulleted,
          label: selected == null
              ? '不绑定分镜'
              : '${selected['chapterTitle'] ?? '分镜'} · ${selected['wordCount'] ?? 0} 字',
          muted: selected == null,
          onTap: () => _pickStoryboard(storyboards),
        );
      },
    );
  }

  Widget _buildSubmitBar() {
    final canSubmit =
        _workId != null && _filePath != null && !_uploading;
    return Container(
      decoration: const BoxDecoration(
        color: AppColors.card,
        boxShadow: [
          BoxShadow(
            color: Color(0x14000000),
            offset: Offset(0, -2),
            blurRadius: 12,
          ),
        ],
      ),
      child: SafeArea(
        top: false,
        minimum: const EdgeInsets.fromLTRB(16, 10, 16, 10),
        child: SizedBox(
          width: double.infinity,
          height: 44,
          child: FilledButton(
            onPressed: canSubmit ? _submit : null,
            style: FilledButton.styleFrom(
              shape: const StadiumBorder(),
              textStyle: const TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w700,
              ),
            ),
            child: _uploading
                ? const Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      ),
                      SizedBox(width: 8),
                      Text('上传中…'),
                    ],
                  )
                : const Text('上传视频'),
          ),
        ),
      ),
    );
  }

  AuthorWorkItem? _selectedWork(List<AuthorWorkItem> works) {
    final id = _workId;
    if (id == null) return null;
    for (final work in works) {
      if (work.workId == id) return work;
    }
    return null;
  }

  Future<void> _pickWork(List<AuthorWorkItem> works) async {
    final picked = await showModalBottomSheet<AuthorWorkItem>(
      context: context,
      backgroundColor: AppColors.card,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 16, 16, 8),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  '选择作品',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: AppColors.text1,
                  ),
                ),
              ),
            ),
            Flexible(
              child: ListView.builder(
                shrinkWrap: true,
                itemCount: works.length,
                itemBuilder: (context, index) {
                  final work = works[index];
                  final selected = work.workId == _workId;
                  return ListTile(
                    dense: true,
                    title: Text(
                      work.title.isEmpty ? '未命名作品' : work.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: selected ? FontWeight.w700 : FontWeight.w400,
                        color: AppColors.text1,
                      ),
                    ),
                    subtitle: Text(
                      '${work.wordCount} 字',
                      style: const TextStyle(
                        fontSize: 11,
                        color: AppColors.text3,
                      ),
                    ),
                    trailing: selected
                        ? const Icon(
                            Icons.check,
                            size: 18,
                            color: AppColors.primary,
                          )
                        : null,
                    onTap: () => Navigator.of(sheetContext).pop(work),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
    if (picked == null) return;
    setState(() {
      if (_workId != picked.workId) {
        _storyboardId = null;
        _titleController.clear();
      }
      _workId = picked.workId;
    });
  }

  Future<void> _pickStoryboard(List<Map<String, dynamic>> items) async {
    final selected = await showModalBottomSheet<int>(
      context: context,
      backgroundColor: AppColors.card,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 16, 16, 8),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  '绑定分镜',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: AppColors.text1,
                  ),
                ),
              ),
            ),
            ListTile(
              dense: true,
              title: const Text(
                '不绑定分镜',
                style: TextStyle(fontSize: 13.5, color: AppColors.text1),
              ),
              trailing: _storyboardId == null
                  ? const Icon(Icons.check, size: 18, color: AppColors.primary)
                  : null,
              onTap: () => Navigator.of(sheetContext).pop(0),
            ),
            Flexible(
              child: ListView.builder(
                shrinkWrap: true,
                itemCount: items.length,
                itemBuilder: (context, index) {
                  final item = items[index];
                  final id = (item['storyboardId'] as num).toInt();
                  final content = (item['content'] ?? '').toString();
                  return ListTile(
                    dense: true,
                    title: Text(
                      (item['chapterTitle'] ?? '分镜 $id').toString(),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 13.5,
                        color: AppColors.text1,
                      ),
                    ),
                    subtitle: content.isEmpty
                        ? null
                        : Text(
                            content,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 11,
                              color: AppColors.text3,
                            ),
                          ),
                    trailing: _storyboardId == id
                        ? const Icon(
                            Icons.check,
                            size: 18,
                            color: AppColors.primary,
                          )
                        : null,
                    onTap: () => Navigator.of(sheetContext).pop(id),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
    if (selected == null) return;
    setState(() => _storyboardId = selected == 0 ? null : selected);
  }

  Future<void> _pickFile() async {
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.video,
        allowMultiple: false,
        withData: false,
      );
      if (result == null || result.files.isEmpty) return;
      final file = result.files.first;
      final path = file.path;
      if (path == null) {
        if (mounted) showAppToast(context, '当前平台不支持读取本地视频文件');
        return;
      }
      final size = await File(path).length();
      if (size <= 0) {
        if (mounted) showAppToast(context, '文件不能为空');
        return;
      }
      if (size > _maxBytes) {
        if (mounted) showAppToast(context, '视频不能超过 500MB');
        return;
      }
      if (!mounted) return;
      setState(() {
        _filePath = path;
        _fileName = file.name;
        _fileSize = size;
      });
    } catch (_) {
      if (mounted) showAppToast(context, '选择文件失败，请重新选择');
    }
  }

  Future<void> _submit() async {
    final workId = _workId;
    final path = _filePath;
    if (workId == null || path == null) return;
    final myWorks =
        ref.read(myWorksPageProvider(_worksQuery)).valueOrNull?.list;
    if (myWorks == null || !myWorks.any((work) => work.workId == workId)) {
      showAppToast(context, '只能为自己的作品上传视频');
      return;
    }
    setState(() => _uploading = true);
    try {
      final videoId = await ref.read(videoRepositoryProvider).uploadVideo(
            workId: workId,
            filePath: path,
            fileName: _fileName ?? 'video.mp4',
            title: _titleController.text,
            storyboardId: _storyboardId,
          );
      // 上传成功后直接提交审核，成片只有在审核通过后才会公开。
      var submitted = true;
      try {
        await ref.read(videoRepositoryProvider).submitReview(videoId);
      } catch (_) {
        submitted = false;
      }
      if (!mounted) return;
      ref.invalidate(videoStatsProvider);
      ref.invalidate(videoListProvider);
      ref.invalidate(videoCollectionsProvider);
      ref.invalidate(videoCollectionDetailProvider(workId));
      showAppToast(
        context,
        submitted ? '上传成功，已提交审核' : '上传成功，提交审核失败，请在视频详情重试',
      );
      Navigator.of(context).pop(videoId);
    } on ApiException catch (e) {
      if (mounted) showAppToast(context, e.message);
    } catch (_) {
      if (mounted) showAppToast(context, '视频上传失败，请稍后重试');
    } finally {
      if (mounted) setState(() => _uploading = false);
    }
  }

  String _formatSize(int size) {
    if (size < 1024) return '$size B';
    if (size < 1024 * 1024) return '${(size / 1024).toStringAsFixed(1)} KB';
    return '${(size / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle({required this.title, this.trailing});

  final String title;
  final String? trailing;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: [
          Text(
            title,
            style: const TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w600,
              color: AppColors.text1,
            ),
          ),
          if (trailing != null) ...[
            const SizedBox(width: 6),
            Text(
              trailing!,
              style: const TextStyle(fontSize: 11, color: AppColors.text3),
            ),
          ],
        ],
      ),
    );
  }
}

class _PickerTile extends StatelessWidget {
  const _PickerTile({
    required this.icon,
    required this.label,
    required this.muted,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool muted;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
        decoration: BoxDecoration(
          color: AppColors.card,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: AppColors.divider),
        ),
        child: Row(
          children: [
            Icon(icon, size: 18, color: AppColors.text3),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13,
                  color: muted ? AppColors.text3 : AppColors.text1,
                ),
              ),
            ),
            const Icon(
              Icons.keyboard_arrow_down,
              size: 18,
              color: AppColors.text3,
            ),
          ],
        ),
      ),
    );
  }
}

class _InputCard extends StatelessWidget {
  const _InputCard({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
      decoration: BoxDecoration(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppColors.divider),
      ),
      child: child,
    );
  }
}

class _InlineHint extends StatelessWidget {
  const _InlineHint(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      decoration: BoxDecoration(
        color: AppColors.fill,
        borderRadius: BorderRadius.circular(9),
      ),
      child: Text(
        text,
        style: const TextStyle(fontSize: 12, color: AppColors.text3),
      ),
    );
  }
}

class _InlineRetry extends StatelessWidget {
  const _InlineRetry({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: Text(
            message,
            style: const TextStyle(fontSize: 12, color: AppColors.danger),
          ),
        ),
        TextButton(
          onPressed: onRetry,
          child: const Text(
            '重试',
            style: TextStyle(fontSize: 12, color: AppColors.primary),
          ),
        ),
      ],
    );
  }
}
