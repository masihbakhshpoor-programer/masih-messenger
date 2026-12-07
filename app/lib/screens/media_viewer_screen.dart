import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

/// Full-screen viewers for media messages (v0.3).
///
/// Both open as normal routes from the chat screen, so they stay
/// inside the chat page's app-wide screenshot protection
/// (FLAG_SECURE for non-admins — see CaptureGuard in HomeShell).
/// /uploads requires the Bearer token, so both take the auth headers
/// the chat screen builds from the session.

/// Full-screen image with pinch-zoom.
class MediaViewerScreen extends StatelessWidget {
  final String imageUrl;
  final Map<String, String> headers;
  final String title;

  const MediaViewerScreen({
    super.key,
    required this.imageUrl,
    required this.headers,
    this.title = '',
  });

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        title: title.isEmpty
            ? null
            : Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
      ),
      body: Center(
        child: InteractiveViewer(
          minScale: 1,
          maxScale: 4,
          child: Image.network(
            imageUrl,
            headers: headers,
            errorBuilder: (ctx, err, stack) => const Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.broken_image, color: Colors.white70, size: 48),
                SizedBox(height: 8),
                Text(
                  'بارگذاری عکس ناموفق بود',
                  style: TextStyle(color: Colors.white70),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Basic in-app video player (video_player, network URL + auth
/// header). Tap the video to pause/resume; the bar at the bottom
/// scrubs. Autoplays once initialised.
class VideoPlayerScreen extends StatefulWidget {
  final String videoUrl;
  final Map<String, String> headers;
  final String title;

  const VideoPlayerScreen({
    super.key,
    required this.videoUrl,
    required this.headers,
    this.title = '',
  });

  @override
  State<VideoPlayerScreen> createState() => _VideoPlayerScreenState();
}

class _VideoPlayerScreenState extends State<VideoPlayerScreen> {
  late final VideoPlayerController _controller;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _controller = VideoPlayerController.networkUrl(
      Uri.parse(widget.videoUrl),
      httpHeaders: widget.headers,
    );
    _controller.initialize().then((_) {
      if (!mounted) return;
      setState(() {});
      _controller.play();
    }, onError: (Object e, StackTrace s) {
      if (mounted) setState(() => _failed = true);
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        title: widget.title.isEmpty
            ? null
            : Text(
                widget.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
      ),
      body: Center(
        child: _failed
            ? const Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.error_outline, color: Colors.white70, size: 48),
                  SizedBox(height: 8),
                  Text(
                    'پخش ویدیو ناموفق بود',
                    style: TextStyle(color: Colors.white70),
                  ),
                ],
              )
            : _controller.value.isInitialized
                ? AspectRatio(
                    aspectRatio: _controller.value.aspectRatio,
                    child: Stack(
                      alignment: Alignment.bottomCenter,
                      children: [
                        VideoPlayer(_controller),
                        _ControlsOverlay(controller: _controller),
                        VideoProgressIndicator(
                          _controller,
                          allowScrubbing: true,
                          colors: const VideoProgressColors(
                            playedColor: Colors.white,
                            bufferedColor: Colors.white38,
                            backgroundColor: Colors.white24,
                          ),
                        ),
                      ],
                    ),
                  )
                : const CircularProgressIndicator(color: Colors.white),
      ),
    );
  }
}

/// Tap to pause/resume; shows a big play icon while paused.
/// Rebuilds off the controller itself (a ValueNotifier), so no
/// setState is needed on the parent.
class _ControlsOverlay extends StatelessWidget {
  final VideoPlayerController controller;

  const _ControlsOverlay({required this.controller});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<VideoPlayerValue>(
      valueListenable: controller,
      builder: (context, value, child) {
        return GestureDetector(
          onTap: () =>
              value.isPlaying ? controller.pause() : controller.play(),
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 150),
            child: value.isPlaying
                ? const SizedBox.shrink()
                : Container(
                    color: Colors.black26,
                    child: const Center(
                      child: Icon(
                        Icons.play_arrow,
                        color: Colors.white,
                        size: 72,
                      ),
                    ),
                  ),
          ),
        );
      },
    );
  }
}
