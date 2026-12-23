import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../portal/stalker_client.dart';
import 'live_player.dart';
import '../l10n.dart';
import '../app_config.dart';

/// 播放画面：主界面的小窗口和全屏页都用它。
class PlayerView extends StatelessWidget {
  const PlayerView({super.key, required this.live});

  final LivePlayer live;

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: Colors.black,
      child: Stack(fit: StackFit.expand, children: [
        Video(controller: live.video, controls: NoVideoControls, fill: Colors.black),
        ListenableBuilder(
          listenable: live,
          builder: (context, _) {
            if (live.current == null) {
              return Center(
                child: Text(tr('点频道开始播放', 'Pick a channel to start'), style: const TextStyle(color: Colors.white70)),
              );
            }
            if (live.error != null) {
              return Center(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    Text(live.error!,
                        textAlign: TextAlign.center, style: const TextStyle(color: Colors.white)),
                    const SizedBox(height: 8),
                    OutlinedButton(onPressed: live.retry, child: Text(tr('重试', 'Retry'))),
                  ]),
                ),
              );
            }
            if (live.loading) return const Center(child: CircularProgressIndicator());
            return const SizedBox.shrink();
          },
        ),
      ]),
    );
  }
}

/// 全屏播放：上下滑或点按钮在当前分组里切台，返回键回到主界面。
class FullscreenPlayer extends StatefulWidget {
  const FullscreenPlayer({super.key, required this.live, required this.channels});

  final LivePlayer live;

  /// 当前分组的频道，用来切台。
  final List<Channel> channels;

  @override
  State<FullscreenPlayer> createState() => _FullscreenPlayerState();
}

class _FullscreenPlayerState extends State<FullscreenPlayer> {
  bool _overlay = true;
  Timer? _hide;

  @override
  void initState() {
    super.initState();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    _show();
  }

  void _show() {
    _hide?.cancel();
    setState(() => _overlay = true);
    _hide = Timer(const Duration(seconds: 4), () {
      if (mounted) setState(() => _overlay = false);
    });
  }

  void _switch(int delta) {
    final list = widget.channels;
    final cur = widget.live.current;
    if (list.length < 2 || cur == null) return;
    final i = list.indexWhere((c) => c.id == cur.id);
    final next = list[((i < 0 ? 0 : i) + delta + list.length) % list.length];
    widget.live.play(next);
    _show();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: Focus(
        autofocus: true,
        onKeyEvent: _onKey,
        child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _show,
        onVerticalDragEnd: (d) {
          final v = d.primaryVelocity ?? 0;
          if (v < -300) _switch(1);
          if (v > 300) _switch(-1);
        },
        child: Stack(fit: StackFit.expand, children: [
          PlayerView(live: widget.live),
          if (_overlay)
            ListenableBuilder(
              listenable: widget.live,
              builder: (context, _) {
                final c = widget.live.current;
                return ExcludeFocus(excluding: isTvApp, child: Container(
                  color: Colors.black26,
                  child: Column(children: [
                    Row(children: [
                      IconButton(
                        tooltip: tr('退出全屏', 'Exit fullscreen'),
                        color: Colors.white,
                        icon: const Icon(Icons.fullscreen_exit),
                        onPressed: () => Navigator.of(context).pop(),
                      ),
                      Expanded(
                        child: Text(c == null ? '' : '${c.number}  ${c.name}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                color: Colors.white, fontSize: 16, fontWeight: FontWeight.w600)),
                      ),
                    ]),
                    const Spacer(),
                    Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                      IconButton(
                        tooltip: tr('上一个频道', 'Previous channel'),
                        iconSize: 40,
                        color: Colors.white,
                        icon: const Icon(Icons.skip_previous),
                        onPressed: () => _switch(-1),
                      ),
                      const SizedBox(width: 40),
                      IconButton(
                        tooltip: tr('下一个频道', 'Next channel'),
                        iconSize: 40,
                        color: Colors.white,
                        icon: const Icon(Icons.skip_next),
                        onPressed: () => _switch(1),
                      ),
                    ]),
                    const Spacer(),
                  ]),
                ));
              },
            ),
        ]),
      ),
      ),
    );
  }

  /// 遥控器：上下键和频道加减换台，确认键和左右键显示频道信息，返回键退出全屏。
  KeyEventResult _onKey(FocusNode node, KeyEvent e) {
    if (!isTvApp || e is! KeyDownEvent) return KeyEventResult.ignored;
    final k = e.logicalKey;
    if (k == LogicalKeyboardKey.arrowUp || k == LogicalKeyboardKey.channelUp) {
      _switch(-1);
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.arrowDown || k == LogicalKeyboardKey.channelDown) {
      _switch(1);
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.select ||
        k == LogicalKeyboardKey.enter ||
        k == LogicalKeyboardKey.arrowLeft ||
        k == LogicalKeyboardKey.arrowRight ||
        k == LogicalKeyboardKey.info) {
      _show();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  void dispose() {
    _hide?.cancel();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    super.dispose();
  }
}
