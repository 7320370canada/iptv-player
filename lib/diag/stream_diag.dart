import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import 'package:device_info_plus/device_info_plus.dart';
import 'package:package_info_plus/package_info_plus.dart';

final _secretKeys = RegExp(r'^(token|play_token|password|pass|pwd|username|user|login|mac|sn|stb_lang|auth|key|signature|sig)$',
    caseSensitive: false);
final _macPattern = RegExp(r'([0-9A-Fa-f]{2}(:|%3A)){5}[0-9A-Fa-f]{2}');

/// 播放地址写进报告前打码：账号、密码、token、MAC 都换成 ***。
String maskStreamUrl(String url) {
  Uri uri;
  try {
    uri = Uri.parse(url.trim());
  } catch (_) {
    return url.replaceAll(_macPattern, '***');
  }
  if (!uri.hasScheme) return url.replaceAll(_macPattern, '***');
  final segs = [...uri.pathSegments];
  // Xtream: /live/用户名/密码/123.ts（也有 /movie/ /series/ /timeshift/）
  for (var i = 0; i < segs.length; i++) {
    final s = segs[i].toLowerCase();
    if ((s == 'live' || s == 'movie' || s == 'series' || s == 'timeshift') && i + 2 < segs.length) {
      segs[i + 1] = '***';
      segs[i + 2] = '***';
      break;
    }
  }
  // Xtream 的另一种写法：/用户名/密码/123（只有三段，最后一段是数字）
  if (segs.length == 3 && RegExp(r'^\d+(\.\w+)?$').hasMatch(segs[2]) && segs[0] != '***') {
    segs[0] = '***';
    segs[1] = '***';
  }
  final query = uri.queryParametersAll.map((k, v) =>
      MapEntry(k, _secretKeys.hasMatch(k) ? v.map((_) => '***').toList() : v));
  final masked = uri.replace(
    pathSegments: segs,
    queryParameters: query.isEmpty ? null : query,
  );
  var text = masked.toString().replaceAll('%2A%2A%2A', '***');
  if (query.isEmpty && text.endsWith('?')) text = text.substring(0, text.length - 1);
  return text.replaceAll(_macPattern, '***');
}

/// 把探测到的开头几 KB 说成人能看懂的话。
String describeStreamBytes(List<int> bytes) {
  if (bytes.isEmpty) return '没有内容';
  if (bytes[0] == 0x47 && (bytes.length < 189 || bytes[188] == 0x47)) {
    return '是视频流（TS），服务器正常给了画面数据';
  }
  final text = utf8.decode(bytes, allowMalformed: true);
  final head = text.trimLeft();
  if (head.startsWith('#EXTM3U')) {
    return 'HLS 播放列表：${_snippet(text)}';
  }
  final printable = text.runes.where((r) => r >= 32 || r == 9 || r == 10 || r == 13).length;
  if (printable < text.runes.length * 0.85) return '二进制数据（${bytes.length} 字节），可能是视频流';
  return _snippet(text);
}

String _snippet(String text) {
  final flat = text.replaceAll(RegExp(r'\s+'), ' ').trim();
  return flat.length > 300 ? '${flat.substring(0, 300)}…' : flat;
}

/// 手机和 App 的信息，放在报告开头。
Future<List<String>> deviceLines() async {
  final lines = <String>[];
  try {
    final info = await PackageInfo.fromPlatform();
    lines.add('App 版本：${info.version} (${info.buildNumber})');
  } catch (_) {}
  try {
    final a = await DeviceInfoPlugin().androidInfo;
    lines.add('手机：${a.manufacturer} ${a.model}（Android ${a.version.release}，SDK ${a.version.sdkInt}）');
  } catch (_) {}
  return lines;
}

/// 登录失败时查一下网络：服务器地址能不能解析、手机能不能上外网。
Future<List<String>> networkLines(String portal) async {
  final lines = <String>[];
  var text = portal.trim();
  if (!text.contains('://')) text = 'http://$text';
  final host = Uri.tryParse(text)?.host ?? '';
  if (host.isNotEmpty) {
    try {
      final addrs = await InternetAddress.lookup(host).timeout(const Duration(seconds: 8));
      lines.add('服务器地址解析：$host → ${addrs.map((a) => a.address).take(3).join(', ')}');
    } catch (e) {
      lines.add('服务器地址解析失败：$host（$e）');
    }
  }
  try {
    final res = await http
        .get(Uri.parse('https://www.google.com/generate_204'))
        .timeout(const Duration(seconds: 8));
    lines.add('外网连接：正常（HTTP ${res.statusCode}）');
  } catch (e) {
    try {
      final res = await http.get(Uri.parse('http://www.baidu.com')).timeout(const Duration(seconds: 8));
      lines.add('外网连接：Google 不通，百度正常（HTTP ${res.statusCode}）');
    } catch (_) {
      lines.add('外网连接：不通（$e）');
    }
  }
  return lines;
}

/// 自己请求一次播放地址，看服务器回了什么（403、404、连接数满、超时、正常的视频……）。
Future<String> probeStreamUrl(String url, Map<String, String> headers) async {
  final c = http.Client();
  try {
    final req = http.Request('GET', Uri.parse(url))
      ..headers.addAll(headers)
      ..headers['Range'] = 'bytes=0-4095'
      ..followRedirects = true
      ..maxRedirects = 5;
    final res = await c.send(req).timeout(const Duration(seconds: 10));
    final bytes = <int>[];
    try {
      await for (final chunk in res.stream.timeout(const Duration(seconds: 6))) {
        bytes.addAll(chunk);
        if (bytes.length >= 4096) break;
      }
    } catch (_) {}
    return '探测播放地址：HTTP ${res.statusCode}，类型 ${res.headers['content-type'] ?? '无'}，'
        '长度 ${res.headers['content-length'] ?? res.headers['content-range'] ?? '未知'}，'
        '内容：${maskStreamUrl(describeStreamBytes(bytes))}';
  } catch (e) {
    return '探测播放地址失败：${maskStreamUrl(e.toString())}';
  } finally {
    c.close();
  }
}

/// 播放出错时直接从播放页发的报告：手机信息 + 这次登录以来的请求和播放记录。
Future<String> playbackReport(String title, List<String> log) async => [
      'IPTV 诊断报告',
      '时间：${DateTime.now().toIso8601String()}',
      ...await deviceLines(),
      '内容：$title',
      '',
      '请求记录（含播放记录）：',
      ...log.map((l) => '- $l'),
    ].join('\n');
