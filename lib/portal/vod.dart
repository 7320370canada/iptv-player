import 'dart:convert';

/// 点播的分类（电影分类或剧集分类）。
class VodCategory {
  const VodCategory({required this.id, required this.title});
  final String id;
  final String title;
}

/// 一部电影或一部剧。
class VodItem {
  const VodItem({
    required this.id,
    required this.name,
    this.poster,
    this.cmd = '',
    this.ext = 'mp4',
    this.year,
    this.rating,
    this.plot,
    this.isSeries = false,
  });

  final String id;
  final String name;
  final String? poster;

  /// Stalker 的播放命令。
  final String cmd;

  /// Xtream 的文件后缀（mp4、mkv…）。
  final String ext;
  final String? year;
  final String? rating;
  final String? plot;
  final bool isSeries;
}

/// 剧集的一季。
class VodSeason {
  const VodSeason({required this.title, required this.episodes, this.id});
  final String title;
  final List<VodEpisode> episodes;

  /// 新版 Stalker 门户：集列表等选到这一季再读。
  final String? id;
}

/// 剧集的一集。
class VodEpisode {
  const VodEpisode({
    required this.id,
    required this.title,
    this.ext = 'mp4',
    this.cmd = '',
    this.number = 0,
    this.season = 0,
    this.seasonId,
  });

  final String id;
  final String title;
  final String ext;

  /// Stalker：这一季的播放命令，配合 number 换出播放地址。
  final String cmd;
  final int number;
  final int season;

  /// 新版 Stalker 门户（剧 → 季 → 集 → 文件）里这一集所在季的 id。
  final String? seasonId;
}

/// 一页点播结果。Stalker 分页返回，Xtream 一次返回全部。
class VodPage {
  const VodPage(this.items, {this.hasMore = false});
  final List<VodItem> items;
  final bool hasMore;
}

String? _str(dynamic v) {
  final s = v?.toString().trim();
  return (s == null || s.isEmpty || s == 'null') ? null : s;
}

String? _url(dynamic v, Uri? base) {
  final s = _str(v);
  if (s == null) return null;
  if (s.startsWith('http://') || s.startsWith('https://')) return s;
  if (base == null) return null;
  return base.resolve(s.startsWith('/') ? s.substring(1) : s).toString();
}

// ---------------- Stalker ----------------

/// type=vod&action=get_categories。“*”是全部，保留在最前。
List<VodCategory> parseStalkerVodCategories(dynamic js) {
  if (js is! List) return const [];
  return [
    for (final c in js)
      if (c is Map && _str(c['id']) != null && _str(c['title']) != null)
        VodCategory(id: c['id'].toString(), title: c['title'].toString().trim()),
  ];
}

/// type=vod&action=get_ordered_list。
VodPage parseStalkerVodPage(dynamic js, {Uri? portalBase, int page = 1}) {
  if (js is! Map) return const VodPage([]);
  final data = js['data'];
  if (data is! List) return const VodPage([]);
  final items = <VodItem>[];
  for (final d in data) {
    if (d is! Map) continue;
    final id = _str(d['id']);
    final name = _str(d['name']) ?? _str(d['o_name']);
    if (id == null || name == null) continue;
    items.add(VodItem(
      id: id,
      name: name,
      poster: _url(d['screenshot_uri'], portalBase),
      cmd: d['cmd']?.toString() ?? '',
      year: _str(d['year']),
      rating: _str(d['rating_imdb']) ?? _str(d['rating_kinopoisk']),
      plot: _str(d['description']),
      isSeries: d['is_series']?.toString() == '1' || (d['series'] is List && (d['series'] as List).isNotEmpty),
    ));
  }
  final total = int.tryParse(js['total_items']?.toString() ?? '');
  final perPage = int.tryParse(js['max_page_items']?.toString() ?? '') ?? 14;
  final hasMore = total != null ? page * perPage < total : items.isNotEmpty;
  return VodPage(items, hasMore: hasMore);
}

/// Stalker 剧集：get_ordered_list&movie_id=…&season_id=0 返回每一季，series 里是集号。
List<VodSeason> parseStalkerSeasons(dynamic js) {
  final data = js is Map ? js['data'] : js;
  if (data is! List) return const [];
  final out = <VodSeason>[];
  var n = 0;
  for (final s in data) {
    if (s is! Map) continue;
    n++;
    final title = _str(s['name']) ?? 'Season $n';
    final cmd = s['cmd']?.toString() ?? '';
    final nums = s['series'] is List ? (s['series'] as List) : const [];
    out.add(VodSeason(title: title, episodes: [
      for (final e in nums)
        if (int.tryParse(e.toString()) != null)
          VodEpisode(id: '${s['id']}-$e', title: '$title · ${e}', cmd: cmd, number: int.parse(e.toString()), season: n),
    ]));
  }
  return out.where((s) => s.episodes.isNotEmpty).toList();
}

// ---------------- Xtream ----------------

List<VodCategory> parseXtreamVodCategories(dynamic js) {
  if (js is! List) return const [];
  return [
    for (final c in js)
      if (c is Map && _str(c['category_id']) != null)
        VodCategory(id: c['category_id'].toString(), title: c['category_name']?.toString().trim() ?? ''),
  ];
}

/// get_vod_streams。
List<VodItem> parseXtreamVodStreams(dynamic js) {
  if (js is! List) return const [];
  return [
    for (final s in js)
      if (s is Map && _str(s['stream_id']) != null && _str(s['name']) != null)
        VodItem(
          id: s['stream_id'].toString(),
          name: s['name'].toString().trim(),
          poster: _str(s['stream_icon']),
          ext: _str(s['container_extension']) ?? 'mp4',
          rating: _str(s['rating']),
          year: _str(s['year']) ?? _str(s['releaseDate']),
          plot: _str(s['plot']),
        ),
  ];
}

/// get_series。
List<VodItem> parseXtreamSeries(dynamic js) {
  if (js is! List) return const [];
  return [
    for (final s in js)
      if (s is Map && _str(s['series_id']) != null && _str(s['name']) != null)
        VodItem(
          id: s['series_id'].toString(),
          name: s['name'].toString().trim(),
          poster: _str(s['cover']),
          rating: _str(s['rating']),
          year: _str(s['year']) ?? _str(s['releaseDate']),
          plot: _str(s['plot']),
          isSeries: true,
        ),
  ];
}

/// get_series_info：episodes 是 {"1": [...], "2": [...]}，也有服务器返回列表。
List<VodSeason> parseXtreamSeriesInfo(dynamic js) {
  if (js is String) {
    try {
      js = jsonDecode(js);
    } catch (_) {}
  }
  if (js is! Map) return const [];
  final eps = js['episodes'];
  final bySeason = <int, List<VodEpisode>>{};
  void add(dynamic e, int fallbackSeason) {
    if (e is! Map) return;
    final id = _str(e['id']);
    if (id == null) return;
    final season = int.tryParse(e['season']?.toString() ?? '') ?? fallbackSeason;
    final num = int.tryParse(e['episode_num']?.toString() ?? '') ?? 0;
    final title = _str(e['title']) ?? 'E$num';
    bySeason.putIfAbsent(season, () => []).add(VodEpisode(
          id: id,
          title: title,
          ext: _str(e['container_extension']) ?? 'mp4',
          number: num,
          season: season,
        ));
  }

  if (eps is Map) {
    eps.forEach((k, v) {
      final s = int.tryParse(k.toString()) ?? 0;
      if (v is List) {
        for (final e in v) {
          add(e, s);
        }
      }
    });
  } else if (eps is List) {
    for (final group in eps) {
      if (group is List) {
        for (final e in group) {
          add(e, 0);
        }
      } else {
        add(group, 0);
      }
    }
  }
  final keys = bySeason.keys.toList()..sort();
  return [
    for (final k in keys)
      VodSeason(
        title: 'Season $k',
        episodes: bySeason[k]!..sort((a, b) => a.number.compareTo(b.number)),
      ),
  ];
}

/// 新版 Stalker 门户的一层列表：季（is_season）、集（is_episode）或文件（is_file）。
class StalkerVodNode {
  const StalkerVodNode({required this.id, required this.name, required this.cmd, this.url = '', this.number = 0, this.isSeason = false});
  final String id;
  final String name;
  final String cmd;

  /// 文件那一层的直接地址（有的门户直接给）。
  final String url;
  final int number;
  final bool isSeason;
}

List<StalkerVodNode> parseStalkerNodes(dynamic js) {
  final data = js is Map ? js['data'] : js;
  if (data is! List) return const [];
  final out = <StalkerVodNode>[];
  for (final d in data) {
    if (d is! Map) continue;
    final id = _str(d['id']);
    if (id == null) continue;
    final isSeason = d['is_season'] == true || d['is_season']?.toString() == '1' || d['is_season']?.toString() == 'true';
    final num = int.tryParse(d['series_number']?.toString() ?? d['season_number']?.toString() ?? '') ?? 0;
    out.add(StalkerVodNode(
      id: id,
      name: _str(d['name']) ?? _str(d['season_name']) ?? '',
      cmd: d['cmd']?.toString() ?? '',
      url: d['url']?.toString().replaceAll(' ', '') ?? '',
      number: num,
      isSeason: isSeason,
    ));
  }
  return out;
}
