import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

import '../../../core/config/app_config.dart';
import '../../../core/theme/app_colors.dart';
import '../data/video_models.dart';

String formatVideoDuration(int seconds) {
  if (seconds <= 0) return '--:--';
  final h = seconds ~/ 3600;
  final m = (seconds % 3600) ~/ 60;
  final s = seconds % 60;
  String two(int v) => v.toString().padLeft(2, '0');
  return h > 0 ? '$h:${two(m)}:${two(s)}' : '${two(m)}:${two(s)}';
}

Color videoStatusColor(String status) {
  switch (status) {
    case 'published':
      return AppColors.success;
    case 'reviewing':
    case 'approved':
      return AppColors.warning;
    case 'rejected':
    case 'revision':
      return AppColors.danger;
    case 'offline':
      return AppColors.text3;
    default:
      return AppColors.accent;
  }
}

class VideoStatusChip extends StatelessWidget {
  const VideoStatusChip({
    super.key,
    required this.status,
    this.generationStatus,
    this.compact = false,
  });

  final String status;
  final String? generationStatus;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final generating = generationStatus == 'submitting' ||
        generationStatus == 'queued' ||
        generationStatus == 'running';
    final failed = generationStatus == 'failed';
    final label = generating
        ? generationStatusLabel(generationStatus!)
        : failed
            ? '生成失败'
            : videoStatusLabel(status);
    final color = generating
        ? AppColors.warning
        : failed
            ? AppColors.danger
            : videoStatusColor(status);
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 6 : 8,
        vertical: compact ? 2 : 3,
      ),
      decoration: BoxDecoration(
        color: color.withOpacity(0.1),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (generating) ...[
            SizedBox(
              width: 8,
              height: 8,
              child: CircularProgressIndicator(
                strokeWidth: 1.4,
                color: color,
              ),
            ),
            const SizedBox(width: 4),
          ],
          Text(
            label,
            style: TextStyle(
              fontSize: compact ? 10 : 11,
              fontWeight: FontWeight.w600,
              color: color,
            ),
          ),
        ],
      ),
    );
  }
}

/// 竖版视频封面（16:9），无封面时展示占位。
class VideoCover extends StatelessWidget {
  const VideoCover({
    super.key,
    required this.url,
    this.width,
    this.height,
    this.radius = 10,
    this.showPlayIcon = true,
  });

  final String url;
  final double? width;
  final double? height;
  final double radius;
  final bool showPlayIcon;

  @override
  Widget build(BuildContext context) {
    final resolved = AppConfig.resolveAssetUrl(url);
    final w = width;
    final int? cacheWidth = w != null && w.isFinite && w > 0
        ? (w * MediaQuery.devicePixelRatioOf(context))
            .round()
            .clamp(1, 2048)
            .toInt()
        : null;
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: SizedBox(
        width: width,
        height: height,
        child: Stack(
          fit: StackFit.expand,
          children: [
            Container(color: AppColors.fill),
            if (resolved.isNotEmpty)
              Image.network(
                resolved,
                fit: BoxFit.cover,
                cacheWidth: cacheWidth,
                errorBuilder: (_, __, ___) => const _CoverPlaceholder(),
              )
            else
              const _CoverPlaceholder(),
            if (showPlayIcon)
              Center(
                child: Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    color: Colors.black.withOpacity(0.42),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(
                    Icons.play_arrow_rounded,
                    color: Colors.white,
                    size: 22,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _CoverPlaceholder extends StatelessWidget {
  const _CoverPlaceholder();

  @override
  Widget build(BuildContext context) {
    return const ColoredBox(
      color: AppColors.fill,
      child: Center(
        child: Icon(
          Icons.movie_outlined,
          size: 26,
          color: AppColors.text3,
        ),
      ),
    );
  }
}

/// 内嵌播放器：初始化后自动播放，点击切换播放/暂停。
class InlineVideoPlayer extends StatefulWidget {
  const InlineVideoPlayer({super.key, required this.url});

  final String url;

  @override
  State<InlineVideoPlayer> createState() => _InlineVideoPlayerState();
}

class _InlineVideoPlayerState extends State<InlineVideoPlayer> {
  VideoPlayerController? _controller;
  bool _ready = false;
  bool _buffering = false;
  String? _error;
  int _run = 0;

  @override
  void initState() {
    super.initState();
    _init();
  }

  void _onValueChanged() {
    final controller = _controller;
    if (controller == null || !mounted) return;
    final buffering = controller.value.isBuffering;
    if (buffering != _buffering) {
      setState(() => _buffering = buffering);
    }
  }

  Future<void> _init() async {
    final run = ++_run;
    final url = AppConfig.resolveAssetUrl(widget.url);
    if (url.isEmpty) {
      setState(() => _error = '视频地址为空');
      return;
    }
    final previous = _controller;
    _controller = null;
    previous?.removeListener(_onValueChanged);
    previous?.dispose();
    final controller = VideoPlayerController.networkUrl(Uri.parse(url));
    _controller = controller;
    controller.addListener(_onValueChanged);
    try {
      await controller.initialize().timeout(const Duration(seconds: 20));
    } catch (_) {
      if (!mounted || run != _run) return;
      setState(() => _error = '视频加载失败，请稍后重试');
      return;
    }
    if (!mounted || run != _run) return;
    setState(() => _ready = true);
    try {
      await controller.setLooping(true);
      await controller.play();
    } catch (_) {
      // 自动播放失败不影响手动点击播放。
    }
  }

  void _retry() {
    setState(() {
      _error = null;
      _ready = false;
      _buffering = false;
    });
    _init();
  }

  @override
  void dispose() {
    _run++;
    _controller?.removeListener(_onValueChanged);
    _controller?.dispose();
    super.dispose();
  }

  void _toggle() {
    final controller = _controller;
    if (controller == null || !_ready) return;
    setState(() {
      if (controller.value.isPlaying) {
        controller.pause();
      } else {
        controller.play();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    final ratio = _ready && controller != null
        ? controller.value.aspectRatio
        : 16 / 9;
    return AspectRatio(
      aspectRatio: ratio <= 0 ? 16 / 9 : ratio,
      child: Container(
        color: Colors.black,
        child: _error != null
            ? _VideoErrorView(message: _error!, onRetry: _retry)
            : !_ready
                ? const _VideoLoadingView(label: '视频加载中…')
                : GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: _toggle,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        Center(
                          child: VideoPlayer(controller!),
                        ),
                        if (!controller.value.isPlaying && !_buffering)
                          const IgnorePointer(
                            child: Center(
                              child: Icon(
                                Icons.play_circle_fill_rounded,
                                size: 46,
                                color: Colors.white70,
                              ),
                            ),
                          ),
                        if (_buffering)
                          const Positioned.fill(
                            child: IgnorePointer(
                              child: ColoredBox(
                                color: Color(0x66000000),
                                child: _VideoLoadingView(label: '缓冲中…'),
                              ),
                            ),
                          ),
                        Positioned(
                          right: 10,
                          bottom: 8,
                          child: Text(
                            formatVideoDuration(
                              controller.value.duration.inSeconds,
                            ),
                            style: const TextStyle(
                              fontSize: 11,
                              color: Colors.white70,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
      ),
    );
  }
}

class _VideoLoadingView extends StatelessWidget {
  const _VideoLoadingView({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const SizedBox(
            width: 24,
            height: 24,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              color: Colors.white70,
            ),
          ),
          const SizedBox(height: 10),
          Text(
            label,
            style: const TextStyle(fontSize: 12, color: Colors.white70),
          ),
        ],
      ),
    );
  }
}

class _VideoErrorView extends StatelessWidget {
  const _VideoErrorView({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(
            Icons.cloud_off_rounded,
            size: 28,
            color: Colors.white54,
          ),
          const SizedBox(height: 8),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: Text(
              message,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 12, color: Colors.white70),
            ),
          ),
          const SizedBox(height: 10),
          TextButton(
            onPressed: onRetry,
            style: TextButton.styleFrom(
              foregroundColor: Colors.white,
              side: const BorderSide(color: Colors.white38),
              padding: const EdgeInsets.symmetric(
                horizontal: 16,
                vertical: 6,
              ),
              minimumSize: Size.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            child: const Text('重新加载', style: TextStyle(fontSize: 12)),
          ),
        ],
      ),
    );
  }
}
