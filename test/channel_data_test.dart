import 'package:flutter_test/flutter_test.dart';
import 'package:iptv_player/portal/channel_data.dart';
import 'package:iptv_player/portal/stalker_client.dart';

void main() {
  test('channel cache round-trip', () {
    final d = ChannelData(
      const [Genre(id: '1', title: 'News'), Genre(id: '2', title: 'Sport')],
      const [
        Channel(id: 'a', name: 'CNN', number: 5, cmd: 'ffmpeg x', genreId: '1', logo: 'http://l/a.png'),
        Channel(id: 'b', name: 'ESPN', number: 7, cmd: 'ffmpeg y', genreId: '2', extraGenreIds: ['1']),
      ],
    );
    final back = decodeChannelData(encodeChannelData(d));
    expect(back.genres.map((g) => g.title), ['News', 'Sport']);
    expect(back.channels[1].name, 'ESPN');
    expect(back.channels[1].extraGenreIds, ['1']);
    expect(back.channels[0].logo, 'http://l/a.png');
    expect(back.channels[1].logo, isNull);
  });

  test('genre counts and used genres', () {
    const chans = [
      Channel(id: 'a', name: 'A', number: 1, cmd: '', genreId: '1'),
      Channel(id: 'b', name: 'B', number: 2, cmd: '', genreId: '2', extraGenreIds: ['1']),
    ];
    expect(countByGenre(chans), {'1': 2, '2': 1});
    expect(usedGenres(const [Genre(id: '1', title: 'x'), Genre(id: '9', title: 'y')], chans).length, 1);
  });
}
