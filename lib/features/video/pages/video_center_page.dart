import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/router/route_paths.dart';
import '../../../core/theme/app_colors.dart';
import '../../../shared/widgets/common_views.dart';
import '../data/video_models.dart';
import '../data/video_providers.dart';
import '../widgets/video_widgets.dart';

/// 我的视频：概览 + AI 生成 / 上传入口 + 按作品合集 / 全部视频。
class VideoCenterPage extends ConsumerStatefulWidget {
  const VideoCenterPage({super.key});

  @override
  ConsumerState<VideoCenterPage> createState() => _VideoCenterPageState();
}

class _VideoCenterPageState extends ConsumerState<VideoCenterPage> {
  static const _statusFilters = <({String label, String value})>[
    (label: '全部', value: 'all'),
    (label: '草稿', value: 'draft'),
    (label: '审核中', value: 'reviewing'),
    (label: '已发布', value: 'published'),
    (label: '已下架', value: 'offline'),
  ];

  final _searchController = TextEditingController();
  bool _byCollection = true;
  String _keyword = '';
  String _status = 'all';

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        title: const Text('我的视频'),
        actions: [
          TextButton(
            onPressed: () => _openUpload(),
            child: const Text(
              '上传',
              style: TextStyle(fontSize: 13, color: AppColors.text2),
            ),
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: RefreshIndicator(
        color: AppColors.primary,
        onRefresh: _refresh,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.only(bottom: 24),
          children: [
            _buildHero(),
            _buildActions(),
            _buildSearch(),
            _buildModeTabs(),
            const SizedBox(height: 4),
            if (_byCollection) _buildCollections() else _buildVideos(),
          ],
        ),
      ),
    );
  }

  Widget _buildHero() {
    final async = ref.watch(videoStatsProvider);
    final stats = async.maybeWhen(
      data: (value) => value,
      orElse: () => const VideoStats(),
    );
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 10, 16, 0),
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF1F2329), Color(0xFF4E5969)],
        ),
        borderRadius: BorderRadius.circular(14),
        boxShadow: const [
          BoxShadow(
            color: Color(0x2E000000),
            offset: Offset(0, 8),
            blurRadius: 20,
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            '视频创作',
            style: TextStyle(fontSize: 12, color: Colors.white70),
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              _HeroStat(value: stats.finishedCount, label: '已生成'),
              const SizedBox(width: 26),
              _HeroStat(value: stats.producingCount, label: '生成中'),
              const SizedBox(width: 26),
              _HeroStat(value: stats.reviewingCount, label: '审核中'),
              const Spacer(),
              Text(
                formatVideoDuration(stats.totalDurationSeconds),
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  color: Colors.white,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildActions() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
      child: Row(
        children: [
          Expanded(
            child: _ActionCard(
              icon: Icons.auto_awesome_outlined,
              title: 'AI 生成视频',
              subtitle: '选择分镜一键生成',
              filled: true,
              onTap: _openGenerate,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: _ActionCard(
              icon: Icons.upload_outlined,
              title: '上传视频',
              subtitle: '本地成片 ≤500MB',
              filled: false,
              onTap: _openUpload,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSearch() {
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 14, 16, 0),
      height: 38,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppColors.divider),
      ),
      child: Row(
        children: [
          const Icon(Icons.search, size: 17, color: AppColors.text3),
          const SizedBox(width: 8),
          Expanded(
            child: TextField(
              controller: _searchController,
              textInputAction: TextInputAction.search,
              style: const TextStyle(fontSize: 13, color: AppColors.text1),
              decoration: const InputDecoration(
                isDense: true,
                border: InputBorder.none,
                hintText: '搜索视频或作品',
                hintStyle: TextStyle(fontSize: 13, color: AppColors.text3),
              ),
              onSubmitted: (value) =>
                  setState(() => _keyword = value.trim()),
              onChanged: (value) {
                if (value.isEmpty && _keyword.isNotEmpty) {
                  setState(() => _keyword = '');
                }
              },
            ),
          ),
          if (_keyword.isNotEmpty)
            GestureDetector(
              onTap: () {
                _searchController.clear();
                setState(() => _keyword = '');
              },
              child: const Icon(Icons.close, size: 16, color: AppColors.text3),
            ),
        ],
      ),
    );
  }

  Widget _buildModeTabs() {
    final tabs = <({String label, bool collection})>[
      (label: '按作品', collection: true),
      (label: '全部视频', collection: false),
    ];
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
      child: Row(
        children: [
          for (final tab in tabs)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: GestureDetector(
                onTap: () => setState(() => _byCollection = tab.collection),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: _byCollection == tab.collection
                        ? AppColors.primary
                        : AppColors.card,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(
                      color: _byCollection == tab.collection
                          ? AppColors.primary
                          : AppColors.divider,
                    ),
                  ),
                  child: Text(
                    tab.label,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: _byCollection == tab.collection
                          ? FontWeight.w600
                          : FontWeight.w400,
                      color: _byCollection == tab.collection
                          ? Colors.white
                          : AppColors.text2,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildCollections() {
    final async = ref.watch(videoCollectionsProvider(_keyword));
    return async.when(
      skipLoadingOnRefresh: true,
      loading: () => const Padding(
        padding: EdgeInsets.only(top: 70),
        child: LoadingView(message: '加载视频合集…'),
      ),
      error: (error, _) => Padding(
        padding: const EdgeInsets.only(top: 70),
        child: ErrorView(
          message: error is ApiException ? error.message : '加载视频合集失败',
          onRetry: () => ref.invalidate(videoCollectionsProvider(_keyword)),
        ),
      ),
      data: (items) {
        if (items.isEmpty) {
          return const Padding(
            padding: EdgeInsets.only(top: 70),
            child: EmptyView(
              icon: Icons.video_collection_outlined,
              message: '还没有视频，先从分镜生成或上传一个',
            ),
          );
        }
        return Column(
          children: [
            for (final item in items)
              _CollectionCard(
                item: item,
                onTap: () => _openCollection(item),
              ),
          ],
        );
      },
    );
  }

  Widget _buildVideos() {
    final async = ref.watch(
      videoListProvider((keyword: _keyword, status: _status)),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          height: 34,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            children: [
              for (final filter in _statusFilters)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(
                    label: Text(filter.label),
                    selected: _status == filter.value,
                    onSelected: (_) =>
                        setState(() => _status = filter.value),
                    labelStyle: TextStyle(
                      fontSize: 12,
                      color: _status == filter.value
                          ? Colors.white
                          : AppColors.text2,
                    ),
                    selectedColor: AppColors.primary,
                    backgroundColor: AppColors.card,
                    side: const BorderSide(color: AppColors.divider),
                    showCheckmark: false,
                    visualDensity: VisualDensity.compact,
                  ),
                ),
            ],
          ),
        ),
        async.when(
          skipLoadingOnRefresh: true,
          loading: () => const Padding(
            padding: EdgeInsets.only(top: 50),
            child: LoadingView(message: '加载视频…'),
          ),
          error: (error, _) => Padding(
            padding: const EdgeInsets.only(top: 50),
            child: ErrorView(
              message: error is ApiException ? error.message : '加载视频失败',
              onRetry: () => ref.invalidate(
                videoListProvider((keyword: _keyword, status: _status)),
              ),
            ),
          ),
          data: (items) {
            if (items.isEmpty) {
              return const Padding(
                padding: EdgeInsets.only(top: 50),
                child: EmptyView(
                  icon: Icons.movie_outlined,
                  message: '暂无视频',
                ),
              );
            }
            return Column(
              children: [
                for (final item in items)
                  _VideoListTile(
                    item: item,
                    onTap: () => _openDetail(item.videoId),
                  ),
              ],
            );
          },
        ),
      ],
    );
  }

  Future<void> _refresh() async {
    ref.invalidate(videoStatsProvider);
    ref.invalidate(videoCollectionsProvider);
    ref.invalidate(videoListProvider);
    try {
      await Future.wait([
        ref.read(videoStatsProvider.future),
        ref.read(videoCollectionsProvider(_keyword).future),
        ref.read(
          videoListProvider((keyword: _keyword, status: _status)).future,
        ),
      ]);
    } catch (_) {
      // 错误由各区块自行展示。
    }
  }

  Future<void> _openGenerate() async {
    final videoId = await context.push<int>(RoutePath.videoGenerate);
    if (!mounted) return;
    ref.invalidate(videoStatsProvider);
    ref.invalidate(videoCollectionsProvider);
    ref.invalidate(videoListProvider);
    if (videoId != null && videoId > 0) {
      _openDetail(videoId);
    }
  }

  Future<void> _openUpload() async {
    final videoId = await context.push<int>(RoutePath.videoUpload);
    if (!mounted) return;
    ref.invalidate(videoStatsProvider);
    ref.invalidate(videoCollectionsProvider);
    ref.invalidate(videoListProvider);
    if (videoId != null && videoId > 0) {
      _openDetail(videoId);
    }
  }

  Future<void> _openDetail(int videoId) async {
    await context.push(RoutePath.videoDetailUrl(videoId));
    if (!mounted) return;
    ref.invalidate(videoStatsProvider);
    ref.invalidate(videoCollectionsProvider);
    ref.invalidate(videoListProvider);
  }

  Future<void> _openCollection(VideoCollectionItem item) async {
    await context.push(
      RoutePath.videoCollectionUrl(item.workId, title: item.title),
    );
    if (!mounted) return;
    ref.invalidate(videoStatsProvider);
    ref.invalidate(videoCollectionsProvider);
    ref.invalidate(videoListProvider);
  }
}

class _HeroStat extends StatelessWidget {
  const _HeroStat({required this.value, required this.label});

  final int value;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '$value',
          style: const TextStyle(
            fontSize: 22,
            fontWeight: FontWeight.w700,
            color: Colors.white,
            height: 1.2,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          label,
          style: const TextStyle(fontSize: 10, color: Colors.white70),
        ),
      ],
    );
  }
}

class _ActionCard extends StatelessWidget {
  const _ActionCard({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.filled,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final bool filled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final fg = filled ? Colors.white : AppColors.text1;
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
        decoration: BoxDecoration(
          color: filled ? AppColors.primary : AppColors.card,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: filled ? AppColors.primary : AppColors.divider,
          ),
        ),
        child: Row(
          children: [
            Icon(icon, size: 20, color: fg),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: fg,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: TextStyle(
                      fontSize: 10,
                      color: filled ? Colors.white60 : AppColors.text3,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CollectionCard extends StatelessWidget {
  const _CollectionCard({required this.item, required this.onTap});

  final VideoCollectionItem item;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        margin: const EdgeInsets.fromLTRB(16, 10, 16, 0),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: AppColors.card,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: AppColors.divider),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            VideoCover(
              url: item.cover,
              width: 104,
              height: 62,
              radius: 8,
              showPlayIcon: false,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    item.title.isEmpty ? '未命名作品' : item.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: AppColors.text1,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '${item.videoCount} 个视频 · ${formatVideoDuration(item.totalDurationSeconds)}',
                    style: const TextStyle(
                      fontSize: 11.5,
                      color: AppColors.text3,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    children: [
                      _MiniTag(
                        '已发布 ${item.publishedCount}',
                        AppColors.success,
                      ),
                      _MiniTag('可发布 ${item.readyCount}', AppColors.accent),
                      _MiniTag('审核中 ${item.reviewingCount}', AppColors.warning),
                    ],
                  ),
                ],
              ),
            ),
            const Icon(Icons.chevron_right, size: 20, color: AppColors.text3),
          ],
        ),
      ),
    );
  }
}

class _MiniTag extends StatelessWidget {
  const _MiniTag(this.text, this.color);

  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: color.withOpacity(0.09),
        borderRadius: BorderRadius.circular(5),
      ),
      child: Text(
        text,
        style: TextStyle(fontSize: 10, color: color),
      ),
    );
  }
}

class _VideoListTile extends StatelessWidget {
  const _VideoListTile({required this.item, required this.onTap});

  final WorkVideoItem item;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final subtitle = [
      if (item.workTitle.isNotEmpty) item.workTitle,
      if (item.chapterTitle.isNotEmpty) item.chapterTitle,
    ].join(' · ');
    return GestureDetector(
      onTap: onTap,
      child: Container(
        margin: const EdgeInsets.fromLTRB(16, 10, 16, 0),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: AppColors.card,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: AppColors.divider),
        ),
        child: Row(
          children: [
            VideoCover(
              url: item.coverUrl,
              width: 96,
              height: 56,
              radius: 8,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    item.title.isEmpty ? '未命名视频' : item.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      color: AppColors.text1,
                    ),
                  ),
                  if (subtitle.isNotEmpty) ...[
                    const SizedBox(height: 3),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 11,
                        color: AppColors.text3,
                      ),
                    ),
                  ],
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      VideoStatusChip(
                        status: item.status,
                        generationStatus: item.generationStatus,
                        compact: true,
                      ),
                      const SizedBox(width: 6),
                      Text(
                        formatVideoDuration(item.durationSeconds),
                        style: const TextStyle(
                          fontSize: 10.5,
                          color: AppColors.text3,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const Icon(Icons.chevron_right, size: 20, color: AppColors.text3),
          ],
        ),
      ),
    );
  }
}
