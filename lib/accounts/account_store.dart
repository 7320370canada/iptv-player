import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// 一个保存在手机里的门户账号。MAC 相当于账号凭证，所以存在加密存储里。
class PortalAccount {
  PortalAccount({
    required this.name,
    required this.portal,
    required this.mac,
    this.serialNumber,
    this.deviceId,
    this.type = 'stalker',
    this.username,
    this.password,
  });

  /// 'stalker'（MAC 登录）或 'xtream'（Xtream Codes）。
  final String type;
  final String? username;
  final String? password;
  bool get isXtream => type == 'xtream';

  final String name;
  final String portal;
  final String mac;
  final String? serialNumber;
  final String? deviceId;

  String get key => isXtream ? 'xtream|$portal|$username' : '$portal|$mac';

  Map<String, dynamic> toJson() => {
        'name': name,
        'portal': portal,
        'mac': mac,
        'serialNumber': serialNumber,
        'deviceId': deviceId,
        'type': type,
        'username': username,
        'password': password,
      };

  factory PortalAccount.fromJson(Map<String, dynamic> j) => PortalAccount(
        name: j['name'] as String? ?? '',
        portal: j['portal'] as String,
        mac: j['mac'] as String,
        serialNumber: j['serialNumber'] as String?,
        deviceId: j['deviceId'] as String?,
        type: j['type'] as String? ?? 'stalker',
        username: j['username'] as String?,
        password: j['password'] as String?,
      );
}

class AccountStore {
  AccountStore([FlutterSecureStorage? storage])
      : _storage = storage ?? const FlutterSecureStorage();

  final FlutterSecureStorage _storage;
  static const _accountsKey = 'accounts_v1';
  static const _deviceMacKey = 'device_mac_v1';

  Future<List<PortalAccount>> load() async {
    final raw = await _storage.read(key: _accountsKey);
    if (raw == null) return [];
    final list = jsonDecode(raw) as List;
    return list
        .map((e) => PortalAccount.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
  }

  /// 新账号放最前；同一门户加同一 MAC 视为同一账号，覆盖旧的。
  Future<void> save(PortalAccount account) async {
    final all = await load();
    all.removeWhere((a) => a.key == account.key);
    all.insert(0, account);
    await _storage.write(
      key: _accountsKey,
      value: jsonEncode(all.map((a) => a.toJson()).toList()),
    );
  }

  Future<void> remove(PortalAccount account) async {
    final all = await load();
    all.removeWhere((a) => a.key == account.key);
    await _storage.write(
      key: _accountsKey,
      value: jsonEncode(all.map((a) => a.toJson()).toList()),
    );
  }

  /// 每个账号各自的收藏（频道 id）。
  Future<Set<String>> favorites(PortalAccount account) async {
    final raw = await _storage.read(key: 'fav_${account.key}');
    if (raw == null) return <String>{};
    return (jsonDecode(raw) as List).map((e) => e.toString()).toSet();
  }

  Future<void> setFavorites(PortalAccount account, Set<String> ids) =>
      _storage.write(key: 'fav_${account.key}', value: jsonEncode(ids.toList()));

  /// 这台手机生成过的 MAC，保证每次打开 App 显示同一个。
  Future<String?> deviceMac() => _storage.read(key: _deviceMacKey);
  Future<void> setDeviceMac(String mac) => _storage.write(key: _deviceMacKey, value: mac);
}
