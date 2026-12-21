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
  });

  final String id;
  final String name;
  final int number;

  /// 播放命令，第三阶段用它向门户换出真实播放地址。
  final String cmd;
  final String genreId;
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
