import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../portal/stalker_client.dart';
import '../l10n.dart';

/// 播放器核心：换播放地址、播放、断线重连、定时报到。
/// 主界面的小窗口和全屏页面共用同一个 LivePlayer，切换时不会重新缓冲。
class LivePlayer extends ChangeNotifier {
  LivePlayer(this.client) {
    _subs.add(player.stream.error.listen((_) => _scheduleRetry()));
    _subs.add(player.stream.completed.listen((done) {
      // 直播流不该“播完”，播完多半是断线了。
      if (done) _scheduleRetry();
    }));
    _subs.add(player.stream.buffering.listen((b) {
      if (!b && loading) {
        loading = false;
        notifyListeners();
      }
    }));
    _keepAlive = Timer.periodic(const Duration(seconds: 120), (_) => client.keepAlive());
  }

  final StalkerClient client;
  final Player player = Player();
  late final VideoController video = VideoController(player);

  Channel? current;
  bool loading = false;
  String? error;

  final List<StreamSubscription> _subs = [];
  Timer? _keepAlive;
  Timer? _retryTimer;
  int _loadId = 0;
  int _retries = 0;
  bool _disposed = false;
  static const _maxRetries = 5;

  Future<void> play(Channel channel, {bool isRetry = false}) async {
    final id = ++_loadId;
    _retryTimer?.cancel();
    if (!isRetry) _retries = 0;
    current = channel;
    loading = true;
    error = null;
    notifyListeners();
    try {
      final url = await client.resolveStreamUrl(channel);
      if (id != _loadId || _disposed) return;
      await player.open(Media(url, httpHeaders: client.streamHeaders));
    } on PortalException catch (e) {
      if (id != _loadId || _disposed) return;
      loading = false;
      error = tr('这个频道暂时播不了：${e.message}', 'This channel can\'t play right now: ${e.message}');
      notifyListeners();
    }
  }

  void retry() {
    final c = current;
    if (c != null) play(c);
  }

  void _scheduleRetry() {
    final c = current;
    if (_disposed || c == null || _retryTimer?.isActive == true) return;
    if (_retries >= _maxRetries) {
      loading = false;
      error = tr('连续 $_maxRetries 次连不上，请换个频道或稍后再试。', 'Couldn\'t connect after $_maxRetries tries. Try another channel or try again later.');
      notifyListeners();
      return;
    }
    _retries++;
    loading = true;
    error = null;
    notifyListeners();
    _retryTimer = Timer(Duration(seconds: 2 * _retries), () => play(c, isRetry: true));
  }

  @override
  void dispose() {
    _disposed = true;
    for (final s in _subs) {
      s.cancel();
    }
    _keepAlive?.cancel();
    _retryTimer?.cancel();
    player.dispose();
    super.dispose();
  }
}
