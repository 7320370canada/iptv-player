import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:iptv_player/portal/xtream_client.dart';

void main() {
  test('整理服务器地址', () {
    expect(XtreamClient.parseServer('example.com:8080').toString(), 'http://example.com:8080/');
    expect(XtreamClient.parseServer('http://example.com:8080/player_api.php?username=a').toString(),
        'http://example.com:8080/');
    expect(XtreamClient.parseServer('  '), isNull);
  });

  test('解析频道', () {
    final list = parseXtreamStreams([
      {'num': 2, 'name': 'Sports', 'stream_id': 22, 'stream_icon': 'http://x/s.png', 'category_id': '5'},
      {'num': 1, 'name': 'News', 'stream_id': 11, 'stream_icon': '', 'category_id': '3'},
      {'num': 3, 'name': '', 'stream_id': 33},
    ]);
    expect(list.map((c) => c.id), ['11', '22']);
    expect(list.last.logo, 'http://x/s.png');
    expect(list.first.logo, isNull);
  });

  test('支持 category_ids 列表', () {
    final list = parseXtreamStreams([
      {'num': 1, 'name': 'A', 'stream_id': 1, 'category_id': null, 'category_ids': [7, 9]},
    ]);
    expect(list.single.genreId, '7');
    expect(list.single.inGenre('9'), isTrue);
  });

  test('解析节目单（base64）', () {
    final items = parseXtreamEpg({
      'epg_listings': [
        {
          'title': base64.encode(utf8.encode('早间新闻')),
          'description': base64.encode(utf8.encode('每日新闻')),
          'start_timestamp': '1797900000',
          'stop_timestamp': '1797903600',
        }
      ]
    });
    expect(items.single.title, '早间新闻');
    expect(items.single.description, '每日新闻');
  });
}
