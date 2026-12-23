import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../app_config.dart';
import '../l10n.dart';
import '../portal/stalker_client.dart';

/// 点播播放页：电影或剧集的一集。可以暂停、拖动进度。
/// 电视版用遥控器：OK 暂停/继续，左右键快退/快进 10 秒，上下键快退/快进 1 分钟，返回键退出。
class VodPlayerScreen extends StatefulWidget {
  const VodPlayerScreen({super.key, required this.client, required this.item, this.episode});

  final PortalClient client;
  final VodItem item;
  final VodEpisode? episode;

  @override
  State<VodPlayerScreen> createState() => _VodPlayerScreenState();
}

class _VodPlayerScreenState extends State<VodPlayerScreen> {
  final Player _player = Player();
  late final VideoController _video = VideoController(_player);
  final List<StreamSubscription> _subs = [];
  String? _error;
  bool _loading = true;
  bool _overlay = true;
  Timer? _hide;

  String get _title => widget.episode == null
      ? widget.item.name
      : '${widget.item.name} · ${widget.episode!.title}';

  @override
  void initState() {
    super.initState();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    _subs.add(_player.stream.error.listen((e) {
      widget.client.log.add('[点播 $_title] 播放器报错：$e');
      if (mounted) setState(() => _error = tr('播放出错：$e', 'Playback error: $e'));
    }));
    _subs.add(_player.stream.buffering.listen((b) {
      if (!b && _loading && mounted) setState(() => _loading = false);
    }));
    _open();
    _showOverlay();
  }

  Future<void> _open() async {
    try {
      final url = await widget.client.resolveVodUrl(widget.item, episode: widget.episode);
      widget.client.log.add('[点播 $_title] 打开');
      await _player.open(Media(url, httpHeaders: widget.client.streamHeaders));
    } on PortalException catch (e) {
      widget.client.log.add('[点播 $_title] 拿不到播放地址：${e.message}');
      if (mounted) {
        setState(() {
          _loading = false;
          _error = tr('这部影片暂时播不了：${e.message}', 'This title can\'t play right now: ${e.message}');
        });
      }
    }
  }

  void _showOverlay() {
    _hide?.cancel();
    if (mounted) setState(() => _overlay = true);
    _hide = Timer(const Duration(seconds: 4), () {
      if (mounted) setState(() => _overlay = false);
    });
  }

  void _seekBy(Duration d) {
    final pos = _player.state.position + d;
    final dur = _player.state.duration;
    var target = pos < Duration.zero ? Duration.zero : pos;
    if (dur > Duration.zero && target > dur) target = dur;
    _player.seek(target);
    _showOverlay();
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent e) {
    if (e is! KeyDownEvent && e is! KeyRepeatEvent) return KeyEventResult.ignored;
    final k = e.logicalKey;
    if (k == LogicalKeyboardKey.select ||
        k == LogicalKeyboardKey.enter ||
        k == LogicalKeyboardKey.mediaPlayPause ||
        k == LogicalKeyboardKey.space) {
      _player.playOrPause();
      _showOverlay();
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.arrowLeft || k == LogicalKeyboardKey.mediaRewind) {
      _seekBy(const Duration(seconds: -10));
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.arrowRight || k == LogicalKeyboardKey.mediaFastForward) {
      _seekBy(const Duration(seconds: 10));
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.arrowUp) {
      _seekBy(const Duration(seconds: 60));
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.arrowDown) {
      _seekBy(const Duration(seconds: -60));
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.info) {
      _showOverlay();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  static String _fmt(Duration d) {
    final h = d.inHours, m = d.inMinutes % 60, s = d.inSeconds % 60;
    String two(int n) => n.toString().padLeft(2, '0');
    return h > 0 ? '$h:${two(m)}:${two(s)}' : '${two(m)}:${two(s)}';
  }

  Widget _tvOverlay() {
    return StreamBuilder<Duration>(
      stream: _player.stream.position,
      builder: (context, _) {
        final pos = _player.state.position;
        final dur = _player.state.duration;
        final playing = _player.state.playing;
        return Container(
          color: Colors.black38,
          padding: const EdgeInsets.fromLTRB(32, 24, 32, 24),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(_title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w700)),
            const Spacer(),
            Row(children: [
              Icon(playing ? Icons.pause : Icons.play_arrow, color: Colors.white, size: 32),
              const SizedBox(width: 12),
              Text(_fmt(pos), style: const TextStyle(color: Colors.white)),
              const SizedBox(width: 12),
              Expanded(
                child: LinearProgressIndicator(
                  value: dur.inMilliseconds > 0 ? (pos.inMilliseconds / dur.inMilliseconds).clamp(0.0, 1.0) : null,
                ),
              ),
              const SizedBox(width: 12),
              Text(_fmt(dur), style: const TextStyle(color: Colors.white)),
            ]),
            const SizedBox(height: 8),
            Text(
                tr('OK 暂停/继续 · 左右键 10 秒 · 上下键 1 分钟 · 返回键退出',
                    'OK pause/play · Left/Right 10 s · Up/Down 1 min · Back to exit'),
                style: const TextStyle(color: Colors.white70, fontSize: 12)),
          ]),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final video = Video(
      controller: _video,
      fill: Colors.black,
      controls: isTvApp ? NoVideoControls : AdaptiveVideoControls,
    );
    return Scaffold(
      backgroundColor: Colors.black,
      body: Focus(
        autofocus: true,
        onKeyEvent: isTvApp ? _onKey : null,
        child: Stack(fit: StackFit.expand, children: [
          video,
          if (_loading && _error == null) const Center(child: CircularProgressIndicator()),
          if (_error != null)
            Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(_error!, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white)),
              ),
            ),
          if (isTvApp && _overlay) _tvOverlay(),
          if (!isTvApp)
            Positioned(
              left: 4,
              top: 4,
              child: SafeArea(
                child: IconButton(
                  color: Colors.white,
                  icon: const Icon(Icons.arrow_back),
                  tooltip: tr('返回', 'Back'),
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ),
            ),
        ]),
      ),
    );
  }

  @override
  void dispose() {
    _hide?.cancel();
    for (final s in _subs) {
      s.cancel();
    }
    _player.dispose();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    super.dispose();
  }
}
