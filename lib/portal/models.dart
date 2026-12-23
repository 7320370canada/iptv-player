import 'dart:convert';

/// 门户里的一个频道分类。
class Genre {
  const Genre({required this.id, required this.title});

  final String id;
  final String title;
}

/// 门户里的一个直播频道。
class Channel {
  const Channel({
    required this.id,
    required this.name,
    required this.number,
    required this.cmd,
    required this.genreId,
    this.logo,
    this.extraGenreIds = const [],
  });

  final String id;
  final String name;
  final int number;

  /// 播放命令，第三阶段用它向门户换出真实播放地址。
  final String cmd;
  final String genreId;

  /// 有的服务器一个频道属于多个分组（Xtream 的 category_ids）。
  final List<String> extraGenreIds;

  bool inGenre(String id) => genreId == id || extraGenreIds.contains(id);
  final String? logo;
}

/// 解析 get_genres 返回的 js。分类 id 为 "*" 的是“全部”，不收进来。
List<Genre> parseGenres(dynamic js) {
  if (js is! List) return const [];
  final out = <Genre>[];
  for (final g in js) {
    if (g is! Map) continue;
    final id = g['id']?.toString() ?? '';
    final title = g['title']?.toString().trim() ?? '';
    if (id.isEmpty || id == '*' || title.isEmpty) continue;
    out.add(Genre(id: id, title: title));
  }
  return out;
}

/// 解析频道列表。get_all_channels 和 get_ordered_list 都把频道放在 data 里。
List<Channel> parseChannels(dynamic js, {Uri? portalBase}) {
  final data = js is Map ? js['data'] : js;
  if (data is! List) return const [];
  final out = <Channel>[];
  for (final c in data) {
    if (c is! Map) continue;
    final id = c['id']?.toString() ?? '';
    final name = c['name']?.toString().trim() ?? '';
    if (id.isEmpty || name.isEmpty) continue;
    out.add(Channel(
      id: id,
      name: name,
      number: int.tryParse(c['number']?.toString() ?? '') ?? 0,
      cmd: c['cmd']?.toString() ?? '',
      genreId: c['tv_genre_id']?.toString() ?? '',
      logo: _logoUrl(c['logo']?.toString(), portalBase),
    ));
  }
  out.sort((a, b) => a.number.compareTo(b.number));
  return out;
}

String? _logoUrl(String? raw, Uri? base) {
  if (raw == null || raw.trim().isEmpty) return null;
  final s = raw.trim();
  if (s.startsWith('http://') || s.startsWith('https://')) return s;
  if (base == null) return null;
  return base.resolve(s.startsWith('/') ? s.substring(1) : s).toString();
}

/// 解析门户返回的 JSON。去掉开头的 BOM；前后夹着别的文字时，取第一个 { 到最后一个 }。
dynamic decodePortalJson(String text) {
  var t = text.trim();
  if (t.startsWith('\uFEFF')) t = t.substring(1).trim();
  try {
    return jsonDecode(t);
  } on FormatException {
    final start = t.indexOf('{');
    final end = t.lastIndexOf('}');
    if (start >= 0 && end > start) {
      try {
        return jsonDecode(t.substring(start, end + 1));
      } on FormatException {
        return null;
      }
    }
    return null;
  }
}

/// 节目单里的一个节目。
class EpgItem {
  const EpgItem({required this.title, required this.start, required this.end, this.description});

  final String title;
  final DateTime? start;
  final DateTime? end;
  final String? description;

  /// 用开始时间显示，例如 20:30。
  String get startText => start == null ? '' : _hhmm(start!);
  String get endText => end == null ? '' : _hhmm(end!);

  bool isNow(DateTime now) =>
      start != null && end != null && !now.isBefore(start!) && now.isBefore(end!);
}

String _hhmm(DateTime t) =>
    '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

/// 解析 get_short_epg 返回的 js。时间优先用 start_timestamp / stop_timestamp（秒）。
List<EpgItem> parseEpg(dynamic js) {
  final data = js is Map ? js['data'] : js;
  if (data is! List) return const [];
  DateTime? ts(dynamic v) {
    final n = int.tryParse(v?.toString() ?? '');
    return n == null || n <= 0 ? null : DateTime.fromMillisecondsSinceEpoch(n * 1000);
  }

  final out = <EpgItem>[];
  for (final e in data) {
    if (e is! Map) continue;
    final title = e['name']?.toString().trim() ?? '';
    if (title.isEmpty) continue;
    final desc = e['descr']?.toString().trim();
    out.add(EpgItem(
      title: title,
      start: ts(e['start_timestamp']) ?? DateTime.tryParse(e['time']?.toString() ?? ''),
      end: ts(e['stop_timestamp']) ?? DateTime.tryParse(e['time_to']?.toString() ?? ''),
      description: desc == null || desc.isEmpty ? null : desc,
    ));
  }
  return out;
}

/// 在网页里找跳转地址：meta refresh 或者 location 赋值。
String? findHtmlRedirect(String html) {
  final patterns = [
    RegExp(r'''http-equiv\s*=\s*["']?refresh["']?[^>]*content\s*=\s*["'][^"']*url\s*=\s*([^"'>\s]+)''', caseSensitive: false),
    RegExp(r'''(?:window\.|document\.|top\.)?location(?:\.href)?\s*=\s*["']([^"']+)["']''', caseSensitive: false),
    RegExp(r'''location\.(?:replace|assign)\(\s*["']([^"']+)["']''', caseSensitive: false),
  ];
  for (final p in patterns) {
    final m = p.firstMatch(html);
    if (m != null) return m.group(1)!.trim();
  }
  return null;
}

/// 从门户的播放命令里取出真实地址。
/// 命令常见形式："ffmpeg http://…"、"ffrt http://…"、"auto http://…"，也可能直接是地址。
String? extractStreamUrl(String? cmd) {
  if (cmd == null) return null;
  for (final part in cmd.trim().split(RegExp(r'\s+')).reversed) {
    final p = part.trim();
    if (p.startsWith('http://') ||
        p.startsWith('https://') ||
        p.startsWith('rtmp://') ||
        p.startsWith('rtsp://') ||
        p.startsWith('udp://')) {
      return p;
    }
  }
  return null;
}

/// 按名称或频道号搜索。
List<Channel> searchChannels(List<Channel> all, String query) {
  final q = query.trim().toLowerCase();
  if (q.isEmpty) return all;
  return all
      .where((c) => c.name.toLowerCase().contains(q) || c.number.toString() == q)
      .toList();
}
