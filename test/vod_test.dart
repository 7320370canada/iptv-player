import 'package:flutter_test/flutter_test.dart';
import 'package:iptv_player/portal/vod.dart';

void main() {
  test('stalker vod page', () {
    final p = parseStalkerVodPage({
      'total_items': '30',
      'max_page_items': '14',
      'data': [
        {'id': '7', 'name': 'Movie A', 'cmd': '/media/7.mpg', 'screenshot_uri': '/stalker_portal/screenshots/7.jpg', 'year': '2020'},
        {'id': '8', 'name': 'Show B', 'is_series': '1', 'cmd': 'x'},
      ]
    }, portalBase: Uri.parse('http://h.com/stalker_portal/'), page: 1);
    expect(p.items.length, 2);
    expect(p.hasMore, isTrue);
    expect(p.items[0].poster, startsWith('http://h.com/'));
    expect(p.items[1].isSeries, isTrue);
  });
  test('stalker seasons', () {
    final s = parseStalkerSeasons({
      'data': [
        {'id': '1', 'name': 'Season 1', 'cmd': 'c1', 'series': [1, 2, 3]},
      ]
    });
    expect(s.single.episodes.length, 3);
    expect(s.single.episodes[1].number, 2);
  });
  test('xtream vod and series', () {
    final v = parseXtreamVodStreams([
      {'stream_id': 5, 'name': 'Film', 'container_extension': 'mkv', 'stream_icon': 'http://x/p.jpg'}
    ]);
    expect(v.single.ext, 'mkv');
    final info = parseXtreamSeriesInfo({
      'episodes': {
        '2': [
          {'id': '21', 'episode_num': 2, 'title': 'b', 'container_extension': 'mp4'},
          {'id': '20', 'episode_num': 1, 'title': 'a'},
        ],
        '1': [
          {'id': '10', 'episode_num': 1, 'title': 'x'}
        ],
      }
    });
    expect(info.length, 2);
    expect(info[1].episodes.first.id, '20');
  });
  test('stalker nodes (new portal)', () {
    final n = parseStalkerNodes({
      'total_items': '2',
      'data': [
        {'id': '177667', 'name': 'Season 1. X', 'is_season': true, 'season_number': '1'},
        {'id': '9', 'name': 'file', 'cmd': '/media/file_9.mpg', 'is_file': true},
      ]
    });
    expect(n.first.isSeason, isTrue);
    expect(n.last.cmd, '/media/file_9.mpg');
  });
}
