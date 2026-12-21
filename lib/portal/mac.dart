import 'dart:math';

/// MAG 机顶盒常用的 MAC 前缀。门户通常只认这个前缀开头的 MAC。
const String magPrefix = '00:1A:79';

final RegExp _macPattern = RegExp(r'^([0-9A-F]{2}:){5}[0-9A-F]{2}$');

/// 生成一个 00:1A:79 开头的随机 MAC。
String generateMac([Random? random]) {
  final r = random ?? Random.secure();
  final tail = List.generate(
    3,
    (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0').toUpperCase(),
  );
  return '$magPrefix:${tail.join(':')}';
}

/// 把用户输入整理成标准格式（大写、冒号分隔）。格式不对时返回 null。
String? normalizeMac(String input) {
  final hex = input.toUpperCase().replaceAll(RegExp(r'[^0-9A-F]'), '');
  if (hex.length != 12) return null;
  final parts = <String>[];
  for (var i = 0; i < 12; i += 2) {
    parts.add(hex.substring(i, i + 2));
  }
  final mac = parts.join(':');
  return _macPattern.hasMatch(mac) ? mac : null;
}
