import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import 'package:share_plus/share_plus.dart';

import '../app_config.dart';
import '../diag/stream_diag.dart';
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
  final Player _player = Player(configuration: const PlayerConfiguration(logLevel: MPVLogLevel.warn));
  String? _url;
  Duration? _errorAt;
  DateTime? _stallStart;
  Timer? _stallTimer;
  int _stalls = 0;
  bool _stallHint = false;
  bool _probed = false;
  int _logLines = 0;
  bool _started = false;
  final DateTime _openedAt = DateTime.now();

  void _note(String line) {
    final log = widget.client.log;
    log.add('[点播 $_title] $line');
    if (log.length > 150) log.removeRange(0, log.length - 150);
  }

  Future<void> _probe() async {
    final url = _url;
    if (_probed || url == null) return;
    _probed = true;
    _note(await probeStreamUrl(url, widget.client.streamHeaders));
  }

  Future<void> _sendReport() async {
    final text = await playbackReport(_title, widget.client.log);
    await Clipboard.setData(ClipboardData(text: text));
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(tr('报告已复制，邮件里没有内容时长按粘贴即可', 'Report copied. If the email is empty, long-press and paste.'))));
    }
    await Share.share(text, subject: 'IPTV 诊断报告');
  }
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
      _note('播放器报错：${maskStreamUrl(e)}');
      _probe();
      _errorAt = _player.state.position;
      if (mounted) setState(() => _error = tr('播放出错：$e', 'Playback error: $e'));
    }));
    _subs.add(_player.stream.log.listen((l) {
      // 播放器内部的警告和错误（比如 HTTP 403、找不到解码器），最多记 12 条。
      final level = l.level.toLowerCase();
      if (_logLines >= 12 || (level != 'error' && level != 'fatal' && level != 'warn')) return;
      if (l.text.contains('_setProperty(osc')) return; // 播放器自带的无害提示
      _logLines++;
      _note('播放器日志 [${l.prefix}/$level]：${maskStreamUrl(l.text.trim())}');
    }));
    // 报错后视频又正常往前播了（有的错只是某个音轨/字幕打不开），提示自己消失。
    _subs.add(_player.stream.position.listen((p) {
      final at = _errorAt;
      if (_error != null && at != null && p > at + const Duration(seconds: 3) && mounted) {
        _note('报错后继续正常播放');
        setState(() {
          _error = null;
          _errorAt = null;
        });
      }
    }));
    _subs.add(_player.stream.buffering.listen((b) {
      // 开播以后的每次卡顿都记下来：在哪个位置、卡了多久、当时缓冲了多少。
      if (_started) {
        if (b) {
          _stallStart = DateTime.now();
          _stallTimer?.cancel();
          _stallTimer = Timer(const Duration(seconds: 6), () {
            if (mounted && _player.state.buffering) setState(() => _stallHint = true);
          });
        } else if (_stallStart != null) {
          _stalls++;
          final secs = DateTime.now().difference(_stallStart!).inMilliseconds / 1000;
          _note('卡顿缓冲第 $_stalls 次：在 ${_fmt(_player.state.position)}，等了 ${secs.toStringAsFixed(1)} 秒，'
              '已缓冲到 ${_fmt(_player.state.buffer)}');
          _stallStart = null;
          _stallTimer?.cancel();
          if (_stallHint && mounted) setState(() => _stallHint = false);
        }
      }
      if (!b && _loading && mounted) setState(() => _loading = false);
      if (!b && !_started && _player.state.duration > Duration.zero) {
        _started = true;
        _note('开始播放（${DateTime.now().difference(_openedAt).inMilliseconds} 毫秒，'
            '时长 ${_fmt(_player.state.duration)}）');
      }
    }));
    // 30 秒还没开始播，多半是服务器没回应，也去探测一下。
    Timer(const Duration(seconds: 30), () {
      if (mounted && !_started && _error == null) {
        _note('30 秒还没开始播放');
        _probe();
      }
    });
    _open();
    _showOverlay();
  }

  Future<void> _open() async {
    try {
      final url = await widget.client.resolveVodUrl(widget.item, episode: widget.episode);
      _url = url;
      _note('打开：${maskStreamUrl(url)}');
      await _player.open(Media(url, httpHeaders: widget.client.streamHeaders));
    } on PortalException catch (e) {
      _note('拿不到播放地址：${e.message}');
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
    // 出错时让遥控器去按“发送诊断报告”。
    if (_error != null) return KeyEventResult.ignored;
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
    // 菜单键：随时发送诊断报告（卡顿时没有出错提示也能发）。
    if (k == LogicalKeyboardKey.contextMenu || k == LogicalKeyboardKey.f1) {
      _sendReport();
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
                tr('OK 暂停/继续 · 左右键 10 秒 · 上下键 1 分钟 · 菜单键发送诊断报告 · 返回键退出',
                    'OK pause/play · Left/Right 10 s · Up/Down 1 min · Menu: send report · Back to exit'),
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
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Text(_error!, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white)),
                  const SizedBox(height: 12),
                  Row(mainAxisSize: MainAxisSize.min, children: [
                    FilledButton.icon(
                      autofocus: isTvApp,
                      onPressed: _sendReport,
                      icon: const Icon(Icons.send, size: 18),
                      label: Text(tr('发送诊断报告', 'Send report')),
                    ),
                    const SizedBox(width: 12),
                    OutlinedButton(
                      style: OutlinedButton.styleFrom(foregroundColor: Colors.white),
                      onPressed: () => setState(() => _error = null),
                      child: Text(tr('关闭', 'Close')),
                    ),
                  ]),
                ]),
              ),
            ),
          if (isTvApp && _overlay) _tvOverlay(),
          if (!isTvApp)
            Positioned(
              right: 4,
              top: 4,
              child: SafeArea(
                child: IconButton(
                  color: Colors.white,
                  icon: const Icon(Icons.bug_report_outlined),
                  tooltip: tr('发送诊断报告', 'Send report'),
                  onPressed: _sendReport,
                ),
              ),
            ),
          if (_stallHint && _error == null)
            Positioned(
              left: 0,
              right: 0,
              bottom: 24,
              child: Center(
                child: Material(
                  color: Colors.black87,
                  borderRadius: BorderRadius.circular(20),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(20),
                    onTap: isTvApp ? null : _sendReport,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                      child: Text(
                          isTvApp
                              ? tr('一直在缓冲？按菜单键发送诊断报告', 'Still buffering? Press Menu to send a report')
                              : tr('一直在缓冲？点这里发送诊断报告', 'Still buffering? Tap here to send a report'),
                          style: const TextStyle(color: Colors.white)),
                    ),
                  ),
                ),
              ),
            ),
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
    _stallTimer?.cancel();
    for (final s in _subs) {
      s.cancel();
    }
    _player.dispose();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    super.dispose();
  }
}
