import 'dart:convert';

import 'package:http/http.dart' as http;

import 'models.dart';
import 'vod.dart';
import 'portal_url.dart';
import '../l10n.dart';

export 'models.dart';
export 'vod.dart';

/// 登录失败的原因，界面按这个给出中文提示。
enum PortalErrorKind {
  badUrl,
  unreachable,
  macNotActivated,
  badCredentials,
  expired,
  unexpectedResponse,
}

class PortalException implements Exception {
  PortalException(this.kind, [this.detail]);

  final PortalErrorKind kind;
  final String? detail;

  String get message {
    switch (kind) {
      case PortalErrorKind.badUrl:
        return tr('门户地址格式不对，请检查是否以 http:// 开头。', 'Invalid portal address. Check that it starts with http://.');
      case PortalErrorKind.unreachable:
        return tr('连不上门户，请检查地址和网络。', 'Can\'t reach the portal. Check the address and your connection.') + (detail != null ? '\n${tr('诊断信息', 'Details')}: $detail' : '');
      case PortalErrorKind.macNotActivated:
        return tr('这个 MAC 还没有开通，请把 MAC 发给服务商开通后再试。', 'This MAC isn\'t activated yet. Send it to your provider, then try again.');
      case PortalErrorKind.badCredentials:
        return tr('用户名或密码不对，请检查后再试。', 'Wrong username or password. Please check and try again.');
      case PortalErrorKind.expired:
        return tr('账号已停用，请联系服务商。', 'This account is disabled. Please contact your provider.');
      case PortalErrorKind.unexpectedResponse:
        return tr('门户返回的内容看不懂，可能不是 Stalker 门户。', 'The portal sent a response the app can\'t read. It may not be a Stalker portal.') + (detail != null ? '\n${tr('诊断信息', 'Details')}: $detail' : '');
    }
  }

  @override
  String toString() => 'PortalException($kind, $detail)';
}

/// 登录后读到的账号信息。
class PortalAccountInfo {
  PortalAccountInfo({this.status, this.login});

  /// 账号状态，0 一般表示正常。
  final String? status;
  final String? login;
}

/// Stalker / Ministra 门户客户端：模仿 MAG 机顶盒和门户通信。
/// 门户客户端的共同接口：Stalker（MAC 登录）和 Xtream Codes 都实现它，
/// 主界面和播放器只认这个接口。
abstract class PortalClient {
  /// 每次请求的记录，用来生成诊断报告。不记 MAC、密码和令牌。
  List<String> get log;
  Future<PortalAccountInfo> login();
  Future<List<Genre>> getGenres();
  Future<List<Channel>> getChannels();
  Future<List<EpgItem>> getShortEpg(Channel channel, {int size = 10});
  Future<String> resolveStreamUrl(Channel channel);
  Map<String, String> get streamHeaders;
  Future<void> keepAlive();
  void close();

  // ---- 点播 ----
  /// Xtream 的剧集是单独一栏；Stalker 的剧集混在点播里。
  bool get hasSeparateSeries;
  Future<List<VodCategory>> getVodCategories({bool series = false});
  /// mixed：不按电影/剧筛，整个分类都给（筛完是空的分类用）。
  Future<VodPage> getVodItems(String categoryId, {bool series = false, int page = 1, bool mixed = false});
  Future<List<VodSeason>> getSeasons(VodItem series);

  /// 这一季的集。新版 Stalker 门户选到这一季时才读；其他情况直接返回 season.episodes。
  Future<List<VodEpisode>> getEpisodes(VodItem series, VodSeason season);
  Future<String> resolveVodUrl(VodItem item, {VodEpisode? episode});
}

class StalkerClient implements PortalClient {
  StalkerClient({
    required this.portalInput,
    required this.mac,
    this.serialNumber,
    this.deviceId,
    http.Client? httpClient,
  }) : _http = httpClient ?? http.Client();

  final String portalInput;
  final String mac;

  /// 高级选项：有些门户要求序列号和设备 ID。
  final String? serialNumber;
  final String? deviceId;

  final http.Client _http;

  @override
  final List<String> log = [];

  PortalUrl? _url;
  Uri? _endpoint;
  String? _token;

  static const _userAgent =
      'Mozilla/5.0 (QtEmbedded; U; Linux; C) AppleWebKit/533.3 '
      '(KHTML, like Gecko) MAG200 stbapp ver: 2 rev: 250 Safari/533.3';

  Map<String, String> get _headers => {
        'User-Agent': _userAgent,
        'X-User-Agent': 'Model: MAG250; Link: WiFi',
        'Referer': _url!.portalPage.toString(),
        'Accept': '*/*',
        'Cookie': 'mac=${Uri.encodeComponent(mac)}; stb_lang=en; '
            'timezone=${Uri.encodeComponent('America/Toronto')}',
        if (_token != null) 'Authorization': 'Bearer $_token',
      };

  /// 握手并读取账号资料（不读取到期日）。成功后可以继续拿频道。
  @override
  Future<PortalAccountInfo> login() async {
    _url = PortalUrl.parse(portalInput);
    if (_url == null) throw PortalException(PortalErrorKind.badUrl);

    try {
      await _handshake();
    } on PortalException catch (first) {
      // 有的门户地址会跳转到另一台服务器（HTTP 跳转或网页里的跳转），跟过去再试一次。
      final moved = await _discoverRedirect(portalInput);
      if (moved == null) rethrow;
      final next = PortalUrl.parse(moved);
      if (next == null || next.candidates.first == _url!.candidates.first) rethrow;
      log.add('门户跳转到 $moved，改用这个地址再试。');
      _url = next;
      try {
        await _handshake();
      } on PortalException catch (second) {
        throw PortalException(second.kind, [first.detail, second.detail].whereType<String>().join('\n'));
      }
    }
    final profile = await _call({
      'type': 'stb',
      'action': 'get_profile',
      'hd': '1',
      'stb_type': 'MAG250',
      if (serialNumber != null && serialNumber!.isNotEmpty) 'sn': serialNumber!,
      if (deviceId != null && deviceId!.isNotEmpty) ...{
        'device_id': deviceId!,
        'device_id2': deviceId!,
      },
    });

    if (profile is! Map) {
      throw PortalException(PortalErrorKind.unexpectedResponse, 'profile');
    }
    // 没开通的 MAC，很多门户会返回 id 为空或 status 为 1。
    final id = profile['id'];
    final status = profile['status']?.toString();
    if (id == null || id.toString().isEmpty || status == '1') {
      throw PortalException(PortalErrorKind.macNotActivated);
    }

    return PortalAccountInfo(
      status: status,
      login: profile['login']?.toString(),
    );
  }

  /// 门户根地址，用来补全相对路径的台标。
  Uri? get portalBase => _url?.base;

  /// 频道分类。
  @override
  Future<List<Genre>> getGenres() async {
    final js = await _call({'type': 'itv', 'action': 'get_genres'});
    return parseGenres(js);
  }

  /// 全部直播频道。先用 get_all_channels，没有结果再按页拉 get_ordered_list。
  @override
  Future<List<Channel>> getChannels() async {
    try {
      final js = await _call({'type': 'itv', 'action': 'get_all_channels'});
      final list = parseChannels(js, portalBase: portalBase);
      if (list.isNotEmpty) return list;
    } on PortalException {
      // 有的门户关掉了这个接口，改用分页。
    }

    final all = <Channel>[];
    final seen = <String>{};
    for (var page = 1; page <= 200; page++) {
      final js = await _call({
        'type': 'itv',
        'action': 'get_ordered_list',
        'genre': '*',
        'fav': '0',
        'sortby': 'number',
        'p': '$page',
      });
      final list = parseChannels(js, portalBase: portalBase);
      final fresh = list.where((c) => seen.add(c.id)).toList();
      if (fresh.isEmpty) break;
      all.addAll(fresh);
      final total = js is Map ? int.tryParse(js['total_items']?.toString() ?? '') : null;
      if (total != null && all.length >= total) break;
    }
    all.sort((a, b) => a.number.compareTo(b.number));
    return all;
  }

  /// 这个频道接下来的节目（当前节目在最前）。没有节目单时返回空列表。
  @override
  Future<List<EpgItem>> getShortEpg(Channel channel, {int size = 10}) async {
    try {
      final js = await _call({
        'type': 'itv',
        'action': 'get_short_epg',
        'ch_id': channel.id,
        'size': '$size',
      });
      return parseEpg(js);
    } on PortalException {
      return const [];
    }
  }

  /// 播放时带给视频流的请求头，有的服务器只认机顶盒的 User-Agent。
  @override
  Map<String, String> get streamHeaders => {'User-Agent': _userAgent};

  /// 向门户换出这个频道当下的播放地址。
  @override
  Future<String> resolveStreamUrl(Channel channel) async {
    try {
      final js = await _call({
        'type': 'itv',
        'action': 'create_link',
        'cmd': channel.cmd,
        'series': '',
        'forced_storage': '0',
        'disable_ad': '0',
        'download': '0',
      });
      final cmd = js is Map ? js['cmd']?.toString() : js?.toString();
      final url = extractStreamUrl(cmd);
      if (url != null) return url;
    } on PortalException {
      // 换不出来时，试试频道命令里本来的地址。
    }
    final direct = extractStreamUrl(channel.cmd);
    if (direct != null && !direct.contains('localhost')) return direct;
    throw PortalException(PortalErrorKind.unexpectedResponse, 'no stream url');
  }

  @override
  bool get hasSeparateSeries => true;

  /// 剧集用哪个接口：新版门户有单独的 type=series，老门户的剧集混在 type=vod 里。
  String? _seriesType;

  Future<String> _seriesModule() async {
    if (_seriesType != null) return _seriesType!;
    try {
      final js = await _call({'type': 'series', 'action': 'get_categories'});
      if (parseStalkerVodCategories(js).isNotEmpty) return _seriesType = 'series';
    } on PortalException {
      // 没有单独的剧集接口。
    }
    return _seriesType = 'vod';
  }

  @override
  Future<List<VodCategory>> getVodCategories({bool series = false}) async {
    final type = series ? await _seriesModule() : 'vod';
    final js = await _call({'type': type, 'action': 'get_categories'});
    return parseStalkerVodCategories(js);
  }

  @override
  Future<VodPage> getVodItems(String categoryId, {bool series = false, int page = 1, bool mixed = false}) async {
    final type = series ? await _seriesModule() : 'vod';
    final js = await _call({
      'type': type,
      'action': 'get_ordered_list',
      'category': categoryId,
      'genre': '*',
      'fav': '0',
      'sortby': 'added',
      'p': '$page',
    });
    final result = parseStalkerVodPage(js, portalBase: portalBase, page: page);
    if (type == 'series') {
      // 单独的剧集接口返回的都是剧。
      return VodPage([
        for (final i in result.items)
          VodItem(id: i.id, name: i.name, poster: i.poster, cmd: i.cmd, year: i.year, rating: i.rating, plot: i.plot, isSeries: true),
      ], hasMore: result.hasMore);
    }
    if (mixed) return result;
    // 剧集混在点播里时：电影栏只放电影，剧集栏只放剧。
    return VodPage(result.items.where((i) => i.isSeries == series).toList(), hasMore: result.hasMore);
  }

  /// 新版门户的下一层列表（季、集或文件），翻完所有页。
  Future<(dynamic, List<StalkerVodNode>)> _nodes(String type, String movieId, String seasonId, String episodeId) async {
    dynamic first;
    final all = <StalkerVodNode>[];
    for (var page = 1; page <= 30; page++) {
      final js = await _call({
        'type': type,
        'action': 'get_ordered_list',
        'movie_id': movieId,
        'season_id': seasonId,
        'episode_id': episodeId,
        'category': '*',
        'fav': '0',
        'sortby': 'added',
        'p': '$page',
      });
      first ??= js;
      final list = parseStalkerNodes(js);
      if (list.isEmpty) break;
      all.addAll(list);
      final total = js is Map ? int.tryParse(js['total_items']?.toString() ?? '') : null;
      if (total == null || all.length >= total) break;
    }
    return (first, all);
  }

  @override
  Future<List<VodSeason>> getSeasons(VodItem series) async {
    final type = await _seriesModule();
    final (js, nodes) = await _nodes(type, series.id, '0', '0');
    if (!nodes.any((n) => n.isSeason)) return parseStalkerSeasons(js);
    // 新版门户：剧 → 季 → 集。集列表等选到那一季再读，免得一次翻几十页。
    var n = 0;
    return [
      for (final s in nodes.where((n) => n.isSeason))
        VodSeason(title: s.name.isEmpty ? 'Season ${++n}' : s.name, episodes: const [], id: s.id),
    ];
  }

  @override
  Future<List<VodEpisode>> getEpisodes(VodItem series, VodSeason season) async {
    if (season.id == null || season.episodes.isNotEmpty) return season.episodes;
    final type = await _seriesModule();
    final (_, eps) = await _nodes(type, series.id, season.id!, '0');
    return [
      for (final e in eps)
        VodEpisode(
          id: e.id,
          title: e.name.isEmpty ? 'Episode ${e.number}' : e.name,
          cmd: e.cmd,
          number: e.number,
          seasonId: season.id,
        ),
    ]..sort((a, b) => a.number.compareTo(b.number));
  }

  /// 新版门户：影片或这一集下面的“文件”，播放要用文件的命令去换地址。
  Future<List<StalkerVodNode>> _files(String type, String movieId, String seasonId, String episodeId) async {
    try {
      final (_, nodes) = await _nodes(type, movieId, seasonId, episodeId);
      final files = nodes.where((n) => !n.isSeason).toList();
      log.add('[点播] 找到 ${files.length} 个文件${files.isEmpty ? '' : '（文件 id ${files.first.id}）'}');
      return files;
    } on PortalException {
      return const [];
    }
  }

  @override
  Future<String> resolveVodUrl(VodItem item, {VodEpisode? episode}) async {
    final cmd = episode?.cmd.isNotEmpty == true ? episode!.cmd : item.cmd;
    final type = episode != null ? await _seriesModule() : 'vod';
    log.add('[点播] 影片命令：${cmd.isEmpty ? '（空）' : _maskCmd(cmd)}');
    // 新版门户要先拿到“文件”那一层的命令；老门户直接用影片命令。
    final fileNodes = episode == null
        ? await _files(type, item.id, '0', '0')
        : episode.seasonId != null
            ? await _files(type, item.id, episode.seasonId!, episode.id)
            : const <StalkerVodNode>[];
    // 新版门户换地址要用“/media/file_文件id.mpg”。
    final files = [
      for (final f in fileNodes) '/media/file_${f.id}.mpg',
      for (final f in fileNodes) if (f.cmd.isNotEmpty) f.cmd,
    ];
    // 不同门户认的写法不一样：先用文件命令，再用影片自带的命令，门户说 nothing_to_play 再换常见的写法。
    final candidates = <String>[
      ...files,
      if (cmd.isNotEmpty) cmd,
      if (episode == null) '/media/${item.id}.mpg',
      if (episode == null && cmd.isNotEmpty && !cmd.startsWith('ffmpeg')) 'ffmpeg $cmd',
    ];
    String? portalError;
    for (final c in candidates.toSet()) {
      for (final storage in ['0', 'undefined']) {
        try {
          final js = await _call({
            'type': type,
            'action': 'create_link',
            'cmd': c,
            'series': episode == null || episode.seasonId != null || files.contains(c) ? '' : '${episode.number}',
            'forced_storage': storage,
            'disable_ad': '0',
            'download': '0',
            'force_ch_link_check': '0',
          });
          final link = js is Map ? js['cmd']?.toString() : js?.toString();
          final url = extractStreamUrl(link);
          if (url != null && url.isNotEmpty) return url;
          final err = js is Map ? js['error']?.toString() : null;
          if (err != null && err.isNotEmpty) portalError = err;
        } on PortalException {
          // 换下一种写法。
        }
      }
    }
    // 换不出来时，文件自带的直接地址也能播（别的 App 也是这么做的）。
    for (final f in fileNodes) {
      for (final raw in [f.url, f.cmd]) {
        final u = extractStreamUrl(raw);
        if (u != null && u.startsWith('http') && !u.contains('localhost')) {
          log.add('[点播] 门户没给地址，改用文件自带的地址');
          return u;
        }
      }
    }
    final direct = extractStreamUrl(cmd);
    if (direct != null && direct.startsWith('http') && !direct.contains('localhost')) return direct;
    if (portalError == 'nothing_to_play') {
      throw PortalException(PortalErrorKind.unexpectedResponse,
          tr('门户说这部影片没有可以播放的文件（nothing_to_play），可能是服务商那边的片源坏了或下架了。',
              'The portal says this title has no playable file (nothing_to_play). The provider\'s copy may be missing.'));
    }
    throw PortalException(PortalErrorKind.unexpectedResponse,
        portalError == null ? 'no vod url' : 'portal error: $portalError');
  }

  static String _maskCmd(String cmd) {
    final t = cmd.length > 160 ? '${cmd.substring(0, 160)}…' : cmd;
    return t.replaceAllMapped(
        RegExp(r'(token|play_token|mac|sn)=[^&\s]+', caseSensitive: false), (m) => '${m[1]}=***');
  }

  /// 观看时定时向门户报到，避免被踢下线。失败不影响播放。
  @override
  Future<void> keepAlive() async {
    try {
      await _call({
        'type': 'watchdog',
        'action': 'get_events',
        'cur_play_type': '1',
        'event_active_id': '0',
        'init': '0',
      });
    } on PortalException {
      // 忽略
    }
  }

  /// 打开用户填的门户地址，跟着 HTTP 跳转和网页里的跳转走，返回最后到达的地址。
  Future<String?> _discoverRedirect(String input) async {
    var text = input.trim();
    if (!text.startsWith('http://') && !text.startsWith('https://')) text = 'http://$text';
    final start = Uri.tryParse(text);
    if (start == null) return null;
    Uri current = start;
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
    return moved ? current.toString() : null;
  }

  Future<void> _handshake() async {
    PortalException? lastError;
    final details = <String>[];
    for (final endpoint in _url!.candidates) {
      _endpoint = endpoint;
      _token = null;
      try {
        final js = await _call({'type': 'stb', 'action': 'handshake', 'token': ''});
        final token = js is Map ? js['token']?.toString() : null;
        if (token != null && token.isNotEmpty) {
          _token = token;
          return;
        }
        lastError = PortalException(
            PortalErrorKind.unexpectedResponse, '${endpoint.path} 没有返回令牌：${_snippet(jsonEncode(js))}');
      } on PortalException catch (e) {
        lastError = e;
      }
      final d = lastError.detail;
      if (d != null) details.add(d);
    }
    // 所有地址都试过：只要有一个连上了，就报“看不懂”，否则报“连不上”。
    final kind = lastError?.kind ?? PortalErrorKind.unreachable;
    throw PortalException(kind, details.isEmpty ? null : details.join('\n'));
  }

  /// 调用门户接口，返回 JSON 里的 js 部分。
  Future<dynamic> _call(Map<String, String> params) async {
    final uri = _endpoint!.replace(queryParameters: {
      ...params,
      'JsHttpRequest': '1-xml',
    });
    http.Response res;
    final action = params['action'] ?? '';
    try {
      res = await _http.get(uri, headers: _headers).timeout(const Duration(seconds: 15));
    } catch (e) {
      log.add('${uri.scheme}://${uri.host}:${uri.port}${uri.path} [$action] 连接失败：$e');
      throw PortalException(PortalErrorKind.unreachable, e.toString());
    }
    final text = utf8.decode(res.bodyBytes, allowMalformed: true);
    final finalUrl = res.request?.url;
    final redirected = finalUrl != null && finalUrl.path != uri.path ? '，跳转到 ${finalUrl.path}' : '';
    log.add('${uri.scheme}://${uri.host}:${uri.port}${uri.path} [$action] HTTP ${res.statusCode}'
        '$redirected，类型 ${res.headers['content-type'] ?? '无'}，长度 ${res.bodyBytes.length}，'
        '内容：${_snippet(text.replaceAll(RegExp(r'"token"\s*:\s*"[^"]*"'), '"token":"***"'), 400)}');
    if (res.statusCode != 200) {
      throw PortalException(PortalErrorKind.unreachable,
          '${uri.path} 返回 HTTP ${res.statusCode}：${_snippet(text)}');
    }
    final body = decodePortalJson(text);
    if (body is Map && body.containsKey('js')) return body['js'];
    throw PortalException(
        PortalErrorKind.unexpectedResponse, '${uri.path} 返回：${_snippet(text)}');
  }

  static String _snippet(String s, [int max = 120]) {
    final t = s.replaceAll(RegExp(r'\s+'), ' ').trim();
    return t.length > max ? '${t.substring(0, max)}…' : (t.isEmpty ? '（空）' : t);
  }

  @override
  void close() => _http.close();
}
