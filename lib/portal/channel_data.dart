import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../accounts/account_store.dart';
import 'stalker_client.dart';

/// 一个账号的分组和频道。
class ChannelData {
  const ChannelData(this.genres, this.channels);

  final List<Genre> genres;
  final List<Channel> channels;
}

/// 从服务器拿分组和频道：两样同时下载，省一次等待。
Future<ChannelData> fetchChannelData(PortalClient client) async {
  final genresFuture = client.getGenres().catchError((Object _) => <Genre>[]); // 没有分类也能看频道。
  final channelsFuture = client.getChannels();
  var genres = await genresFuture;
  final channels = await channelsFuture;
  // 频道带分组但分组没读到（比如服务器刚才限流），再读一次。
  if (genres.isEmpty && channels.any((c) => c.genreId.isNotEmpty)) {
    try {
      genres = await client.getGenres();
    } on PortalException {
      // 仍然失败就只显示“全部”。
    }
  }
  return ChannelData(usedGenres(genres, channels), channels);
}

/// 只留有频道的分组。
List<Genre> usedGenres(List<Genre> genres, List<Channel> channels) {
  final used = <String>{};
  for (final c in channels) {
    used.add(c.genreId);
    used.addAll(c.extraGenreIds);
  }
  return genres.where((g) => used.contains(g.id)).toList();
}

/// 每个分组有多少频道，分组列表上显示用。
Map<String, int> countByGenre(List<Channel> channels) {
  final counts = <String, int>{};
  for (final c in channels) {
    counts[c.genreId] = (counts[c.genreId] ?? 0) + 1;
    for (final g in c.extraGenreIds) {
      if (g != c.genreId) counts[g] = (counts[g] ?? 0) + 1;
    }
  }
  return counts;
}

/// 频道列表存在本机（App 自己的目录），下次登录先显示上次的列表，新列表在后台下载好再换上。
class ChannelCache {
  static Future<File> _file(PortalAccount account) async {
    final dir = await getApplicationSupportDirectory();
    final name = sha1.convert(utf8.encode(account.key)).toString();
    return File('${dir.path}/channels_$name.json');
  }

  static Future<ChannelData?> load(PortalAccount account) async {
    try {
      final f = await _file(account);
      if (!await f.exists()) return null;
      final text = await f.readAsString();
      final data = await compute(decodeChannelData, text);
      return data.channels.isEmpty ? null : data;
    } catch (_) {
      return null;
    }
  }

  static Future<void> save(PortalAccount account, ChannelData data) async {
    try {
      final f = await _file(account);
      final text = await compute(encodeChannelData, data);
      final tmp = File('${f.path}.tmp');
      await tmp.writeAsString(text, flush: true);
      await tmp.rename(f.path);
    } catch (_) {
      // 存不下也不影响使用。
    }
  }
}

String encodeChannelData(ChannelData d) => jsonEncode({
      'v': 1,
      'genres': [for (final g in d.genres) [g.id, g.title]],
      'channels': [
        for (final c in d.channels)
          [c.id, c.name, c.number, c.cmd, c.genreId, c.logo, c.extraGenreIds],
      ],
    });

ChannelData decodeChannelData(String text) {
  final js = jsonDecode(text) as Map<String, dynamic>;
  if (js['v'] != 1) return const ChannelData([], []);
  final genres = [
    for (final g in js['genres'] as List) Genre(id: g[0] as String, title: g[1] as String),
  ];
  final channels = [
    for (final c in js['channels'] as List)
      Channel(
        id: c[0] as String,
        name: c[1] as String,
        number: (c[2] as num).toInt(),
        cmd: c[3] as String,
        genreId: c[4] as String,
        logo: c[5] as String?,
        extraGenreIds: [for (final e in c[6] as List) e as String],
      ),
  ];
  return ChannelData(genres, channels);
}
