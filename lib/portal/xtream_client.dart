import 'dart:convert';

import 'package:http/http.dart' as http;

import 'models.dart';
import 'stalker_client.dart';

/// Xtream Codes 客户端：服务器地址 + 用户名 + 密码，走 player_api.php。
class XtreamClient implements PortalClient {
  XtreamClient({
    required this.serverInput,
    required this.username,
    required this.password,
    http.Client? httpClient,
  }) : _http = httpClient ?? http.Client();

  final String serverInput;
  final String username;
  final String password;
  final http.Client _http;

  @override
  final List<String> log = [];

  Uri? _base;
  String _ext = 'ts';

  static const _userAgent = 'IPTVPlayer/1.0';

  /// 把用户填的地址整理成服务器根地址，例如 http://host:8080/ 。
  static Uri? parseServer(String input) {
    var text = input.trim();
    if (text.isEmpty) return null;
    if (!text.startsWith('http://') && !text.startsWith('https://')) text = 'http://$text';
    final uri = Uri.tryParse(text);
    if (uri == null || uri.host.isEmpty) return null;
    var path = uri.path;
    // 用户可能直接贴了 player_api.php 或 get.php 的完整地址。
    for (final tail in ['/player_api.php', '/get.php', '/panel_api.php']) {
      final i = path.indexOf(tail);
      if (i >= 0) path = path.substring(0, i);
    }
    if (!path.endsWith('/')) path = '$path/';
    return Uri(scheme: uri.scheme, host: uri.host, port: uri.hasPort ? uri.port : null, path: path);
  }

  Future<dynamic> _api(Map<String, String> params) async {
    final uri = _base!.resolve('player_api.php').replace(queryParameters: {
      'username': username,
      'password': password,
      ...params,
    });
    final action = params['action'] ?? 'login';
    final where = '${uri.scheme}://${uri.host}:${uri.port}${uri.path} [$action]';
    http.Response res;
    String text;
    var attempt = 0;
    while (true) {
      attempt++;
      try {
        res = await _getFollowing(uri);
      } catch (e) {
        log.add('$where 连接失败：$e');
        throw PortalException(PortalErrorKind.unreachable, e.toString());
      }
      text = utf8.decode(res.bodyBytes, allowMalformed: true);
      log.add('$where HTTP ${res.statusCode}，类型 ${res.headers['content-type'] ?? '无'}，'
          '长度 ${res.bodyBytes.length}，内容：${_snippet(text.replaceAll(password, '***'))}');
      // 有的服务器短时间内请求太多会回 503/429（限流），等一会儿再试。
      final busy = res.statusCode == 503 || res.statusCode == 429 || res.statusCode == 502;
      if (!busy || attempt >= 5) break;
      final wait = Duration(seconds: attempt * 2);
      log.add('$where 服务器忙，${wait.inSeconds} 秒后重试（第 $attempt 次）');
      await Future<void>.delayed(wait);
    }
    if (res.statusCode == 401 || res.statusCode == 403) {
      throw PortalException(PortalErrorKind.badCredentials, 'HTTP ${res.statusCode}');
    }
    if (res.statusCode != 200) {
      throw PortalException(PortalErrorKind.unreachable, 'HTTP ${res.statusCode}');
    }
    final body = decodePortalJson(text);
    if (body == null) {
      throw PortalException(PortalErrorKind.unexpectedResponse, '${uri.path} 返回：${_snippet(text)}');
    }
    return body;
  }

  /// 自己一跳一跳地跟着服务器跳转。跳到别的 player_api.php 时，后面的请求和播放地址都改用新地址。
  Future<http.Response> _getFollowing(Uri uri) async {
    var current = uri;
    for (var hop = 0; hop < 6; hop++) {
      final req = http.Request('GET', current)
        ..followRedirects = false
        ..headers['User-Agent'] = _userAgent;
      final streamed = await _http.send(req).timeout(const Duration(seconds: 30));
      final location = streamed.headers['location'];
      if (streamed.statusCode >= 300 && streamed.statusCode < 400 && location != null) {
        await streamed.stream.drain<void>();
        current = current.resolve(location);
        if (current.path.endsWith('player_api.php')) {
          final moved = parseServer(current.replace(query: '').toString().replaceAll('?', ''));
          if (moved != null && moved != _base) {
            _base = moved;
            log.add('服务器跳转到 ${moved.scheme}://${moved.host}:${moved.port}${moved.path}，后面改用这个地址');
          }
        } else {
          log.add('HTTP ${streamed.statusCode} 跳转到 ${current.scheme}://${current.host}:${current.port}${current.path}');
        }
        continue;
      }
      return http.Response.fromStream(streamed).timeout(const Duration(seconds: 60));
    }
    throw PortalException(PortalErrorKind.unreachable, '跳转次数太多');
  }

  /// 登录不成功时，打开服务器首页看看有没有跳到别的地址（包括网页里写的跳转）。
  Future<Uri?> _discoverRedirect(Uri start) async {
    var current = start;
    var moved = false;
    for (var hop = 0; hop < 6; hop++) {
      http.StreamedResponse res;
      try {
        final req = http.Request('GET', current)
          ..followRedirects = false
          ..headers.addAll({'User-Agent': _userAgent, 'Accept': '*/*'});
        res = await _http.send(req).timeout(const Duration(seconds: 15));
      } catch (e) {
        log.add('查找跳转时连接 $current 失败：$e');
        break;
      }
      final location = res.headers['location'];
      if (res.statusCode >= 300 && res.statusCode < 400 && location != null) {
        await res.stream.drain<void>();
        current = current.resolve(location);
        moved = true;
        log.add('HTTP ${res.statusCode} 跳转到 $current');
        continue;
      }
      final body = utf8.decode(await res.stream.toBytes(), allowMalformed: true);
      final target = findHtmlRedirect(body);
      if (target != null) {
        current = current.resolve(target);
        moved = true;
        log.add('网页跳转到 $current');
        continue;
      }
      break;
    }
    return moved ? parseServer(current.toString()) : null;
  }

  @override
  Future<PortalAccountInfo> login() async {
    _base = parseServer(serverInput);
    if (_base == null) throw PortalException(PortalErrorKind.badUrl);
    dynamic js;
    try {
      js = await _api({});
    } on PortalException catch (first) {
      if (first.kind != PortalErrorKind.unreachable && first.kind != PortalErrorKind.unexpectedResponse) {
        rethrow;
      }
      final moved = await _discoverRedirect(_base!);
      if (moved == null || moved == _base) rethrow;
      log.add('服务器跳转到 $moved，改用这个地址再试。');
      _base = moved;
      js = await _api({});
    }
    final user = js is Map ? js['user_info'] : null;
    if (user is! Map || user['auth']?.toString() != '1') {
      throw PortalException(PortalErrorKind.badCredentials);
    }
    final status = user['status']?.toString();
    if (status != null && status.toLowerCase() != 'active') {
      throw PortalException(PortalErrorKind.expired, status);
    }
    final formats = user['allowed_output_formats'];
    if (formats is List && formats.isNotEmpty && !formats.contains('ts') && formats.contains('m3u8')) {
      _ext = 'm3u8';
    }
    return PortalAccountInfo(status: status, login: user['username']?.toString() ?? username);
  }

  @override
  Future<List<Genre>> getGenres() async {
    final js = await _api({'action': 'get_live_categories'});
    if (js is! List) return const [];
    return [
      for (final c in js)
        if (c is Map && (c['category_id']?.toString() ?? '').isNotEmpty)
          Genre(id: c['category_id'].toString(), title: c['category_name']?.toString().trim() ?? ''),
    ];
  }

  @override
  Future<List<Channel>> getChannels() async {
    final js = await _api({'action': 'get_live_streams'});
    return parseXtreamStreams(js);
  }

  @override
  Future<List<EpgItem>> getShortEpg(Channel channel, {int size = 10}) async {
    try {
      final js = await _api({'action': 'get_short_epg', 'stream_id': channel.id, 'limit': '$size'});
      return parseXtreamEpg(js);
    } on PortalException {
      return const [];
    }
  }

  @override
  Future<String> resolveStreamUrl(Channel channel) async {
    final base = _base;
    if (base == null) throw PortalException(PortalErrorKind.unexpectedResponse, 'not logged in');
    final u = Uri.encodeComponent(username);
    final p = Uri.encodeComponent(password);
    return base.resolve('live/$u/$p/${channel.id}.$_ext').toString();
  }

  @override
  Map<String, String> get streamHeaders => {'User-Agent': _userAgent};

  @override
  bool get hasSeparateSeries => true;

  @override
  Future<List<VodCategory>> getVodCategories({bool series = false}) async {
    final js = await _api({'action': series ? 'get_series_categories' : 'get_vod_categories'});
    return parseXtreamVodCategories(js);
  }

  @override
  Future<VodPage> getVodItems(String categoryId, {bool series = false, int page = 1, bool mixed = false}) async {
    final js = await _api({
      'action': series ? 'get_series' : 'get_vod_streams',
      if (categoryId.isNotEmpty && categoryId != '*') 'category_id': categoryId,
    });
    return VodPage(series ? parseXtreamSeries(js) : parseXtreamVodStreams(js));
  }

  @override
  Future<List<VodSeason>> getSeasons(VodItem series) async {
    final js = await _api({'action': 'get_series_info', 'series_id': series.id});
    return parseXtreamSeriesInfo(js);
  }

  @override
  Future<List<VodEpisode>> getEpisodes(VodItem series, VodSeason season) async => season.episodes;

  @override
  Future<String> resolveVodUrl(VodItem item, {VodEpisode? episode}) async {
    final base = _base;
    if (base == null) throw PortalException(PortalErrorKind.unexpectedResponse, 'not logged in');
    final u = Uri.encodeComponent(username);
    final p = Uri.encodeComponent(password);
    if (episode != null) return base.resolve('series/$u/$p/${episode.id}.${episode.ext}').toString();
    return base.resolve('movie/$u/$p/${item.id}.${item.ext}').toString();
  }

  @override
  Future<void> keepAlive() async {}

  @override
  void close() => _http.close();

  static String _snippet(String s) {
    final t = s.replaceAll(RegExp(r'\s+'), ' ').trim();
    return t.length > 400 ? '${t.substring(0, 400)}…' : (t.isEmpty ? '（空）' : t);
  }
}

/// 解析 get_live_streams。
List<Channel> parseXtreamStreams(dynamic js) {
  if (js is! List) return const [];
  final out = <Channel>[];
  for (final s in js) {
    if (s is! Map) continue;
    final id = s['stream_id']?.toString() ?? '';
    final name = s['name']?.toString().trim() ?? '';
    if (id.isEmpty || name.isEmpty) continue;
    final icon = s['stream_icon']?.toString().trim();
    // 新版服务器用 category_ids 列表，老版用 category_id。
    final ids = <String>[
      if ((s['category_id']?.toString() ?? '').isNotEmpty && s['category_id'].toString() != 'null')
        s['category_id'].toString(),
      if (s['category_ids'] is List)
        for (final c in s['category_ids'] as List)
          if (c != null && c.toString().isNotEmpty) c.toString(),
    ];
    out.add(Channel(
      id: id,
      name: name,
      number: int.tryParse(s['num']?.toString() ?? '') ?? 0,
      cmd: '',
      genreId: ids.isEmpty ? '' : ids.first,
      extraGenreIds: ids.length > 1 ? ids.sublist(1) : const [],
      logo: icon != null && icon.startsWith('http') ? icon : null,
    ));
  }
  out.sort((a, b) => a.number.compareTo(b.number));
  return out;
}

/// 解析 get_short_epg。标题和简介是 base64 编码的。
List<EpgItem> parseXtreamEpg(dynamic js) {
  final list = js is Map ? js['epg_listings'] : null;
  if (list is! List) return const [];
  String dec(dynamic v) {
    final s = v?.toString() ?? '';
    try {
      return utf8.decode(base64.decode(s)).trim();
    } catch (_) {
      return s.trim();
    }
  }

  DateTime? ts(dynamic v) {
    final n = int.tryParse(v?.toString() ?? '');
    return n == null || n <= 0 ? null : DateTime.fromMillisecondsSinceEpoch(n * 1000);
  }

  final out = <EpgItem>[];
  for (final e in list) {
    if (e is! Map) continue;
    final title = dec(e['title']);
    if (title.isEmpty) continue;
    final desc = dec(e['description']);
    out.add(EpgItem(
      title: title,
      start: ts(e['start_timestamp']) ?? DateTime.tryParse(e['start']?.toString() ?? ''),
      end: ts(e['stop_timestamp']) ?? DateTime.tryParse(e['end']?.toString() ?? ''),
      description: desc.isEmpty ? null : desc,
    ));
  }
  return out;
}
