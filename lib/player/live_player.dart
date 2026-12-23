import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../portal/stalker_client.dart';
import '../l10n.dart';
import '../diag/stream_diag.dart';

/// 播放器核心：换播放地址、播放、断线重连、定时报到。
/// 主界面的小窗口和全屏页面共用同一个 LivePlayer，切换时不会重新缓冲。
class LivePlayer extends ChangeNotifier {
  LivePlayer(this.client) {
    _subs.add(player.stream.error.listen((msg) {
      _note('播放器报错：$msg');
      _probeOnce();
      _scheduleRetry();
    }));
    _subs.add(player.stream.log.listen((l) {
      // 播放器内部的警告和错误（比如 HTTP 403、找不到解码器），每个频道最多记 8 条。
      if (_logLines >= 8) return;
      final level = l.level.toLowerCase();
      if (level != 'error' && level != 'fatal' && level != 'warn') return;
      if (l.text.contains('_setProperty(osc')) return; // 播放器自带的无害提示
      _logLines++;
      _note('播放器日志 [${l.prefix}/$level]：${maskStreamUrl(l.text.trim())}');
    }));
    _subs.add(player.stream.completed.listen((done) {
      // 直播流不该“播完”，播完多半是断线了。
      if (done) _scheduleRetry();
    }));
    _subs.add(player.stream.buffering.listen((b) {
      // 开播以后的卡顿也记下来。
      if (_okLogged) {
        if (b) {
          _stallStart = DateTime.now();
        } else if (_stallStart != null) {
          final secs = DateTime.now().difference(_stallStart!).inMilliseconds / 1000;
          if (secs >= 1) _note('卡顿缓冲，等了 ${secs.toStringAsFixed(1)} 秒');
          _stallStart = null;
        }
      }
      if (!b && loading) {
        loading = false;
        if (!_okLogged) {
          _okLogged = true;
          _note('开始播放（${DateTime.now().difference(_startedAt).inMilliseconds} 毫秒）');
        }
        notifyListeners();
      }
    }));
    _keepAlive = Timer.periodic(const Duration(seconds: 120), (_) => client.keepAlive());
  }

  final PortalClient client;
  final Player player = Player(
      configuration: const PlayerConfiguration(logLevel: MPVLogLevel.warn));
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
  int _logLines = 0;
  bool _okLogged = false;
  DateTime? _stallStart;
  bool _probed = false;
  String? _url;
  DateTime _startedAt = DateTime.now();

  /// 播放记录写进同一份请求记录，发诊断报告时一起带上。只留最近 150 条。
  void _note(String line) {
    final name = current?.name ?? '';
    client.log.add('[播放 $name] $line');
    if (client.log.length > 150) client.log.removeRange(0, client.log.length - 150);
  }

  /// 播放失败时自己去请求一次播放地址，看服务器回了什么（403、连接数满、超时……）。
  void _probeOnce() {
    final url = _url;
    if (_probed || url == null) return;
    _probed = true;
    _probe(url);
  }

  Future<void> _probe(String url) async {
    final http.Client c = http.Client();
    try {
      final req = http.Request('GET', Uri.parse(url))
        ..headers.addAll(client.streamHeaders)
        ..headers['Range'] = 'bytes=0-4095'
        ..followRedirects = true
        ..maxRedirects = 5;
      final res = await c.send(req).timeout(const Duration(seconds: 10));
      final bytes = <int>[];
      try {
        await for (final chunk in res.stream.timeout(const Duration(seconds: 6))) {
          bytes.addAll(chunk);
          if (bytes.length >= 4096) break;
        }
      } catch (_) {}
      _note('探测播放地址：HTTP ${res.statusCode}，类型 ${res.headers['content-type'] ?? '无'}，'
          '内容：${maskStreamUrl(describeStreamBytes(bytes))}');
    } catch (e) {
      _note('探测播放地址失败：${maskStreamUrl(e.toString())}');
    } finally {
      c.close();
    }
  }

  Future<void> play(Channel channel, {bool isRetry = false}) async {
    final id = ++_loadId;
    _retryTimer?.cancel();
    if (!isRetry) _retries = 0;
    current = channel;
    if (!isRetry) {
      _logLines = 0;
      _okLogged = false;
      _probed = false;
      _startedAt = DateTime.now();
    }
    loading = true;
    error = null;
    notifyListeners();
    try {
      final url = await client.resolveStreamUrl(channel);
      if (id != _loadId || _disposed) return;
      _url = url;
      _note('${isRetry ? '重试（第 $_retries 次）' : '打开'}：${maskStreamUrl(url)}');
      await player.open(Media(url, httpHeaders: client.streamHeaders));
    } on PortalException catch (e) {
      if (id != _loadId || _disposed) return;
      _note('拿不到播放地址：${e.message}');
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
      _note('连续 $_maxRetries 次失败，停止重试');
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
