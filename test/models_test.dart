import 'package:flutter_test/flutter_test.dart';
import 'package:iptv_player/portal/models.dart';

void main() {
  test('解析分类，跳过“全部”', () {
    final genres = parseGenres([
      {'id': '*', 'title': 'All'},
      {'id': '3', 'title': '新闻'},
      {'id': '', 'title': '坏数据'},
    ]);
    expect(genres.length, 1);
    expect(genres.single.title, '新闻');
  });

  test('解析频道并按频道号排序，补全相对台标', () {
    final channels = parseChannels({
      'data': [
        {'id': '20', 'name': '体育 HD', 'number': '2', 'cmd': 'ffrt http://x/2', 'tv_genre_id': '5', 'logo': 'misc/logos/2.png'},
        {'id': '10', 'name': '新闻 1 台', 'number': '1', 'cmd': 'ffrt http://x/1', 'tv_genre_id': '3', 'logo': 'http://cdn/1.png'},
        {'id': '', 'name': '坏数据'},
      ]
    }, portalBase: Uri.parse('http://example.com/stalker_portal/'));
    expect(channels.map((c) => c.number), [1, 2]);
    expect(channels.first.logo, 'http://cdn/1.png');
    expect(channels.last.logo, 'http://example.com/stalker_portal/misc/logos/2.png');
  });

  test('从播放命令取出地址', () {
    expect(extractStreamUrl('ffmpeg http://s.example.com/live/1.ts?token=a'), 'http://s.example.com/live/1.ts?token=a');
    expect(extractStreamUrl('ffrt https://s.example.com/2.m3u8'), 'https://s.example.com/2.m3u8');
    expect(extractStreamUrl('http://s.example.com/3'), 'http://s.example.com/3');
    expect(extractStreamUrl('ffmpeg'), isNull);
    expect(extractStreamUrl(null), isNull);
  });

  test('解析带 BOM 或夹杂文字的 JSON', () {
    expect(decodePortalJson('\uFEFF{"js":{"token":"a"}}')['js']['token'], 'a');
    expect(decodePortalJson('callback({"js":{"token":"b"}});')['js']['token'], 'b');
    expect(decodePortalJson('<html>error</html>'), isNull);
  });

  test('找出网页里的跳转地址', () {
    expect(findHtmlRedirect('<meta http-equiv="refresh" content="0; url=http://1.example.com/stalker_portal/c/">'),
        'http://1.example.com/stalker_portal/c/');
    expect(findHtmlRedirect("<script>window.location.href = 'http://2.example.com/c/';</script>"),
        'http://2.example.com/c/');
    expect(findHtmlRedirect("<script>location.replace('/stalker_portal/c/')</script>"), '/stalker_portal/c/');
    expect(findHtmlRedirect('<html>no redirect</html>'), isNull);
  });

  test('解析节目单', () {
    final items = parseEpg([
      {'name': '早间新闻', 'start_timestamp': '1797900000', 'stop_timestamp': '1797903600', 'descr': '每日新闻'},
      {'name': '', 'start_timestamp': '1797903600'},
      {'name': '财经', 'time': '2026-12-22 09:00:00', 'time_to': '2026-12-22 10:00:00'},
    ]);
    expect(items.length, 2);
    expect(items.first.description, '每日新闻');
    expect(items.first.end!.difference(items.first.start!).inMinutes, 60);
    expect(items.last.startText, '09:00');
    expect(items.last.isNow(DateTime(2026, 12, 22, 9, 30)), isTrue);
  });

  test('按名称或频道号搜索', () {
    final channels = parseChannels({
      'data': [
        {'id': '1', 'name': 'News One', 'number': '1'},
        {'id': '2', 'name': 'Sports HD', 'number': '12'},
      ]
    });
    expect(searchChannels(channels, 'sport').single.id, '2');
    expect(searchChannels(channels, '1').single.id, '1');
    expect(searchChannels(channels, '').length, 2);
  });
}
