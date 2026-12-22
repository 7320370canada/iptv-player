/// 把用户填的门户地址整理成可以请求的接口地址。
///
/// 用户一般填 http://域名:端口/c/ 。Stalker 门户的接口通常在
/// /portal.php，或者 /stalker_portal/server/load.php。
class PortalUrl {
  PortalUrl._(this.base, this.candidates);

  /// 机顶盒打开的门户页面（根地址加 c/），请求时作为 Referer，和 MAG 机顶盒一致。
  Uri get portalPage => base.resolve('c/');

  /// 门户根地址，用作 Referer，以 / 结尾。
  final Uri base;

  /// 按顺序尝试的接口地址。
  final List<Uri> candidates;

  static PortalUrl? parse(String input) {
    var text = input.trim();
    if (text.isEmpty) return null;
    if (!text.startsWith('http://') && !text.startsWith('https://')) {
      text = 'http://$text';
    }
    final uri = Uri.tryParse(text);
    if (uri == null || uri.host.isEmpty) return null;

    var path = uri.path;
    if (path.endsWith('/c') || path.endsWith('/c/')) {
      path = path.substring(0, path.lastIndexOf('/c'));
    }
    if (path.endsWith('/')) path = path.substring(0, path.length - 1);

    final root = uri.replace(path: '$path/', query: null, fragment: null);
    final List<Uri> candidates;
    if (path.contains('stalker_portal')) {
      final prefix = path.substring(0, path.indexOf('stalker_portal'));
      candidates = [
        uri.replace(path: '${prefix}stalker_portal/server/load.php', query: null, fragment: null),
      ];
    } else {
      candidates = [
        uri.replace(path: '$path/portal.php', query: null, fragment: null),
        uri.replace(path: '$path/stalker_portal/server/load.php', query: null, fragment: null),
        uri.replace(path: '$path/server/load.php', query: null, fragment: null),
      ];
    }
    return PortalUrl._(root, candidates);
  }
}
