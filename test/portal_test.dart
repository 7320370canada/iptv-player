import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:iptv_player/portal/mac.dart';
import 'package:iptv_player/portal/portal_url.dart';
import 'package:iptv_player/update/update_checker.dart';

void main() {
  group('MAC', () {
    test('生成的 MAC 以 00:1A:79 开头且格式正确', () {
      final mac = generateMac(Random(1));
      expect(mac.startsWith('00:1A:79:'), isTrue);
      expect(normalizeMac(mac), mac);
    });

    test('整理各种输入格式', () {
      expect(normalizeMac('00-1a-79-12-34-56'), '00:1A:79:12:34:56');
      expect(normalizeMac('001A79123456'), '00:1A:79:12:34:56');
      expect(normalizeMac('00:1A:79:12:34'), isNull);
    });
  });

  test('从版本标签取构建号', () {
    expect(buildNumberFromTag('build-12'), 12);
    expect(buildNumberFromTag('v1'), 1);
    expect(buildNumberFromTag('latest'), isNull);
    expect(buildNumberFromTag(null), isNull);
  });

  group('门户地址', () {
    test('/c/ 结尾的地址', () {
      final u = PortalUrl.parse('http://example.com:8080/c/')!;
      expect(u.base.toString(), 'http://example.com:8080/');
      expect(u.candidates.first.toString(), 'http://example.com:8080/portal.php');
      expect(u.portalPage.toString(), 'http://example.com:8080/c/');
    });

    test('没写 http 也能识别', () {
      final u = PortalUrl.parse('example.com/c')!;
      expect(u.base.toString(), 'http://example.com/');
    });

    test('stalker_portal 地址', () {
      final u = PortalUrl.parse('http://example.com/stalker_portal/c/')!;
      expect(u.candidates.single.toString(), 'http://example.com/stalker_portal/server/load.php');
    });

    test('空地址返回 null', () {
      expect(PortalUrl.parse('  '), isNull);
    });
  });
  test('serial and device id from MAC', () {
    final sn = serialFromMac('00:1A:79:64:9C:0F');
    expect(sn.length, 13);
    expect(sn, sn.toUpperCase());
    expect(deviceIdFromMac('00:1a:79:64:9c:0f').length, 64);
    expect(serialFromMac('00:1a:79:64:9c:0f'), sn);
  });
}
