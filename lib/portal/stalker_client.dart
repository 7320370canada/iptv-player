import 'dart:convert';

import 'package:http/http.dart' as http;

import 'models.dart';
import 'portal_url.dart';

export 'models.dart';

/// 登录失败的原因，界面按这个给出中文提示。
enum PortalErrorKind {
  badUrl,
  unreachable,
  macNotActivated,
  expired,
  unexpectedResponse,
}

class PortalException implements Exception {
  PortalException(this.kind, [this.detail]);

  final PortalErrorKind kind;
  final String? detail;

  String get message {
    switch (kind) {
      case PortalErrorKind.badUrl:
        return '门户地址格式不对，请检查是否以 http:// 开头。';
      case PortalErrorKind.unreachable:
        return '连不上门户，请检查地址和网络。';
      case PortalErrorKind.macNotActivated:
        return '这个 MAC 还没有开通，请把 MAC 发给服务商开通后再试。';
      case PortalErrorKind.expired:
        return '账号已到期，请联系服务商续费。';
      case PortalErrorKind.unexpectedResponse:
        return '门户返回的内容看不懂，可能不是 Stalker 门户。';
    }
  }

  @override
  String toString() => 'PortalException($kind, $detail)';
}

/// 登录后读到的账号信息。
class PortalAccountInfo {
  PortalAccountInfo({this.expiry, this.status, this.login});

  /// 门户返回的到期日原文，不同门户格式不同。
  final String? expiry;

  /// 账号状态，0 一般表示正常。
  final String? status;
  final String? login;
}

/// Stalker / Ministra 门户客户端：模仿 MAG 机顶盒和门户通信。
class StalkerClient {
  StalkerClient({
    required this.portalInput,
    required this.mac,
    this.serialNumber,
    this.deviceId,
    http.Client? httpClient,
  }) : _http = httpClient ?? http.Client();

  final String portalInput;
  final String mac;

  /// 高级选项：有些门户要求序列号和设备 ID。
  final String? serialNumber;
  final String? deviceId;

  final http.Client _http;

  PortalUrl? _url;
  Uri? _endpoint;
  String? _token;

  static const _userAgent =
      'Mozilla/5.0 (QtEmbedded; U; Linux; C) AppleWebKit/533.3 '
      '(KHTML, like Gecko) MAG200 stbapp ver: 2 rev: 250 Safari/533.3';

  Map<String, String> get _headers => {
        'User-Agent': _userAgent,
        'X-User-Agent': 'Model: MAG250; Link: WiFi',
        'Referer': _url!.base.toString(),
        'Cookie': 'mac=${Uri.encodeComponent(mac)}; stb_lang=en; '
            'timezone=${Uri.encodeComponent('America/Toronto')}',
        if (_token != null) 'Authorization': 'Bearer $_token',
      };

  /// 握手并读取账号资料。成功后可以继续拿频道。
  Future<PortalAccountInfo> login() async {
    _url = PortalUrl.parse(portalInput);
    if (_url == null) throw PortalException(PortalErrorKind.badUrl);

    await _handshake();
    final profile = await _call({
      'type': 'stb',
      'action': 'get_profile',
      'hd': '1',
      'stb_type': 'MAG250',
      if (serialNumber != null && serialNumber!.isNotEmpty) 'sn': serialNumber!,
      if (deviceId != null && deviceId!.isNotEmpty) ...{
        'device_id': deviceId!,
        'device_id2': deviceId!,
      },
    });

    if (profile is! Map) {
      throw PortalException(PortalErrorKind.unexpectedResponse, 'profile');
    }
    // 没开通的 MAC，很多门户会返回 id 为空或 status 为 1。
    final id = profile['id'];
    final status = profile['status']?.toString();
    if (id == null || id.toString().isEmpty || status == '1') {
      throw PortalException(PortalErrorKind.macNotActivated);
    }

    String? expiry = _firstText(profile, ['expire_billing_date', 'end_date']);
    try {
      final main = await _call({'type': 'account_info', 'action': 'get_main_info'});
      if (main is Map) {
        expiry ??= _firstText(main, ['end_date', 'expire_billing_date', 'phone']);
      }
    } on PortalException {
      // 有的门户没有这个接口，不影响登录。
    }

    return PortalAccountInfo(
      expiry: expiry,
      status: status,
      login: profile['login']?.toString(),
    );
  }

  /// 门户根地址，用来补全相对路径的台标。
  Uri? get portalBase => _url?.base;

  /// 频道分类。
  Future<List<Genre>> getGenres() async {
    final js = await _call({'type': 'itv', 'action': 'get_genres'});
    return parseGenres(js);
  }

  /// 全部直播频道。先用 get_all_channels，没有结果再按页拉 get_ordered_list。
  Future<List<Channel>> getChannels() async {
    try {
      final js = await _call({'type': 'itv', 'action': 'get_all_channels'});
      final list = parseChannels(js, portalBase: portalBase);
      if (list.isNotEmpty) return list;
    } on PortalException {
      // 有的门户关掉了这个接口，改用分页。
    }

    final all = <Channel>[];
    final seen = <String>{};
    for (var page = 1; page <= 200; page++) {
      final js = await _call({
        'type': 'itv',
        'action': 'get_ordered_list',
        'genre': '*',
        'fav': '0',
        'sortby': 'number',
        'p': '$page',
      });
      final list = parseChannels(js, portalBase: portalBase);
      final fresh = list.where((c) => seen.add(c.id)).toList();
      if (fresh.isEmpty) break;
      all.addAll(fresh);
      final total = js is Map ? int.tryParse(js['total_items']?.toString() ?? '') : null;
      if (total != null && all.length >= total) break;
    }
    all.sort((a, b) => a.number.compareTo(b.number));
    return all;
  }

  Future<void> _handshake() async {
    PortalException? lastError;
    for (final endpoint in _url!.candidates) {
      _endpoint = endpoint;
      _token = null;
      try {
        final js = await _call({'type': 'stb', 'action': 'handshake', 'token': ''});
        final token = js is Map ? js['token']?.toString() : null;
        if (token != null && token.isNotEmpty) {
          _token = token;
          return;
        }
        lastError = PortalException(PortalErrorKind.unexpectedResponse, 'no token');
      } on PortalException catch (e) {
        lastError = e;
      }
    }
    throw lastError ?? PortalException(PortalErrorKind.unreachable);
  }

  /// 调用门户接口，返回 JSON 里的 js 部分。
  Future<dynamic> _call(Map<String, String> params) async {
    final uri = _endpoint!.replace(queryParameters: {
      ...params,
      'JsHttpRequest': '1-xml',
    });
    http.Response res;
    try {
      res = await _http.get(uri, headers: _headers).timeout(const Duration(seconds: 15));
    } catch (e) {
      throw PortalException(PortalErrorKind.unreachable, e.toString());
    }
    if (res.statusCode != 200) {
      throw PortalException(PortalErrorKind.unreachable, 'HTTP ${res.statusCode}');
    }
    try {
      final body = jsonDecode(utf8.decode(res.bodyBytes));
      if (body is Map && body.containsKey('js')) return body['js'];
    } on FormatException {
      // 落到下面
    }
    throw PortalException(PortalErrorKind.unexpectedResponse, 'not json');
  }

  static String? _firstText(Map data, List<String> keys) {
    for (final k in keys) {
      final v = data[k];
      if (v != null && v.toString().trim().isNotEmpty && v.toString() != '0') {
        return v.toString().trim();
      }
    }
    return null;
  }

  void close() => _http.close();
}
