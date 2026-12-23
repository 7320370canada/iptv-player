import 'package:flutter_test/flutter_test.dart';
import 'package:iptv_player/diag/stream_diag.dart';

void main() {
  test('masks Xtream credentials in path', () {
    expect(maskStreamUrl('http://h.com:8080/live/bob/secret/123.ts'),
        'http://h.com:8080/live/***/***/123.ts');
    expect(maskStreamUrl('http://h.com/bob/secret/123'), 'http://h.com/***/***/123');
  });
  test('masks token and mac in query', () {
    final m = maskStreamUrl('http://h.com/play/live.php?mac=00:1A:79:12:34:56&stream=5&play_token=abc');
    expect(m.contains('00:1A'), isFalse);
    expect(m.contains('abc'), isFalse);
    expect(m.contains('stream=5'), isTrue);
  });
  test('describes TS bytes', () {
    final b = List<int>.filled(400, 0);
    b[0] = 0x47;
    b[188] = 0x47;
    expect(describeStreamBytes(b).contains('TS'), isTrue);
    expect(describeStreamBytes('#EXTM3U\n#EXT-X-VERSION:3'.codeUnits).startsWith('HLS'), isTrue);
    expect(describeStreamBytes('Max connections reached'.codeUnits), 'Max connections reached');
  });
}
