import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../portal/stalker_client.dart';

/// 第三阶段：直播播放、上下切台、全屏、断线重连。
/// 播放相关的代码都在这个文件里，以后换播放器只改这里。
class PlayerScreen extends StatefulWidget {
  const PlayerScreen({
    super.key,
    required this.client,
    required this.channels,
    required this.initialIndex,
  });

  final StalkerClient client;
  final List<Channel> channels;
  final int initialIndex;

  @override
  State<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends State<PlayerScreen> {
  late final Player _player = Player();
  late final VideoController _video = VideoController(_player);
  final List<StreamSubscription> _subs = [];
  Timer? _keepAlive;
  Timer? _retryTimer;
  Timer? _hideOverlay;

  late int _index = widget.initialIndex;
  int _loadId = 0;
  int _retries = 0;
  bool _loading = true;
  bool _overlay = true;
  String? _error;

  static const _maxRetries = 5;

  Channel get _channel => widget.channels[_index];

  @override
  void initState() {
    super.initState();
    _subs.add(_player.stream.error.listen((_) => _scheduleRetry()));
    _subs.add(_player.stream.completed.listen((done) {
      // 直播流不该“播完”，播完多半是断线了。
      if (done) _scheduleRetry();
    }));
    _subs.add(_player.stream.buffering.listen((b) {
      if (!b && mounted && _loading) setState(() => _loading = false);
    }));
    _keepAlive = Timer.periodic(const Duration(seconds: 120), (_) => widget.client.keepAlive());
    _open();
  }

  Future<void> _open({bool isRetry = false}) async {
    final id = ++_loadId;
    _retryTimer?.cancel();
    if (!isRetry) _retries = 0;
    setState(() {
      _loading = true;
      _error = null;
    });
    _showOverlay();
    try {
      final url = await widget.client.resolveStreamUrl(_channel);
      if (id != _loadId || !mounted) return;
      await _player.open(Media(url, httpHeaders: widget.client.streamHeaders));
    } on PortalException catch (e) {
      if (id != _loadId || !mounted) return;
      setState(() {
        _loading = false;
        _error = '这个频道暂时播不了：${e.message}';
      });
    }
  }

  void _scheduleRetry() {
    if (!mounted || _retryTimer?.isActive == true) return;
    if (_retries >= _maxRetries) {
      setState(() {
        _loading = false;
        _error = '连续 $_maxRetries 次连不上，请换个频道或稍后再试。';
      });
      return;
    }
    _retries++;
    setState(() {
      _loading = true;
      _error = null;
    });
    _retryTimer = Timer(Duration(seconds: 2 * _retries), () => _open(isRetry: true));
  }

  void _switch(int delta) {
    final n = widget.channels.length;
    if (n < 2) return;
    setState(() => _index = (_index + delta + n) % n);
    _open();
  }

  void _showOverlay() {
    _hideOverlay?.cancel();
    if (!_overlay) setState(() => _overlay = true);
    _hideOverlay = Timer(const Duration(seconds: 4), () {
      if (mounted) setState(() => _overlay = false);
    });
  }

  Future<void> _toggleFullscreen() async {
    final landscape = MediaQuery.of(context).orientation == Orientation.landscape;
    if (landscape) {
      await SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    } else {
      await SystemChrome.setPreferredOrientations(
          [DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight]);
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    }
  }

  @override
  Widget build(BuildContext context) {
    final landscape = MediaQuery.of(context).orientation == Orientation.landscape;
    final player = GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _showOverlay,
      // 上下滑动切台：向上滑下一个，向下滑上一个。
      onVerticalDragEnd: (d) {
        final v = d.primaryVelocity ?? 0;
        if (v < -300) _switch(1);
        if (v > 300) _switch(-1);
      },
      child: Stack(fit: StackFit.expand, children: [
        Video(controller: _video, controls: NoVideoControls, fill: Colors.black),
        if (_loading) const Center(child: CircularProgressIndicator()),
        if (_error != null)
          Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Text(_error!, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white)),
                const SizedBox(height: 12),
                OutlinedButton(onPressed: () => _open(), child: const Text('重试')),
              ]),
            ),
          ),
        if (_overlay) _controls(landscape),
      ]),
    );

    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        top: !landscape,
        bottom: !landscape,
        child: landscape
            ? player
            : Column(children: [
                AspectRatio(aspectRatio: 16 / 9, child: player),
                Expanded(child: _channelList()),
              ]),
      ),
    );
  }

  Widget _controls(bool landscape) {
    return Container(
      color: Colors.black26,
      child: Column(children: [
        Row(children: [
          IconButton(
            tooltip: '返回',
            color: Colors.white,
            icon: const Icon(Icons.arrow_back),
            onPressed: () async {
              if (landscape) {
                await _toggleFullscreen();
              } else if (mounted) {
                Navigator.of(context).pop();
              }
            },
          ),
          Expanded(
            child: Text('${_channel.number}  ${_channel.name}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w600)),
          ),
        ]),
        const Spacer(),
        Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          IconButton(
            tooltip: '上一个频道',
            iconSize: 36,
            color: Colors.white,
            icon: const Icon(Icons.skip_previous),
            onPressed: () => _switch(-1),
          ),
          const SizedBox(width: 32),
          IconButton(
            tooltip: '下一个频道',
            iconSize: 36,
            color: Colors.white,
            icon: const Icon(Icons.skip_next),
            onPressed: () => _switch(1),
          ),
        ]),
        const Spacer(),
        Align(
          alignment: Alignment.centerRight,
          child: IconButton(
            tooltip: landscape ? '退出全屏' : '全屏',
            color: Colors.white,
            icon: Icon(landscape ? Icons.fullscreen_exit : Icons.fullscreen),
            onPressed: _toggleFullscreen,
          ),
        ),
      ]),
    );
  }

  Widget _channelList() {
    return ListView.builder(
      itemCount: widget.channels.length,
      itemBuilder: (context, i) {
        final c = widget.channels[i];
        final current = i == _index;
        return ListTile(
          selected: current,
          title: Text('${c.number}  ${c.name}', maxLines: 1, overflow: TextOverflow.ellipsis),
          trailing: current ? const Icon(Icons.equalizer) : null,
          onTap: () {
            if (current) return;
            setState(() => _index = i);
            _open();
          },
        );
      },
    );
  }

  @override
  void dispose() {
    for (final s in _subs) {
      s.cancel();
    }
    _keepAlive?.cancel();
    _retryTimer?.cancel();
    _hideOverlay?.cancel();
    _player.dispose();
    SystemChrome.setPreferredOrientations([]);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    super.dispose();
  }
}
