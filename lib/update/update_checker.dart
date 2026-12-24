import 'dart:convert';

import 'package:flutter/material.dart';

import '../app_config.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'dart:io';

import 'package:open_filex/open_filex.dart';
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';
import '../l10n.dart';

/// GitHub 上每次打包都会发布一个 build-N 版本，N 就是 App 的构建号。
const _latestReleaseApi =
    'https://api.github.com/repos/7320370canada/iptv-player/releases/latest';
const _downloadUrl =
    'https://github.com/7320370canada/iptv-player/releases/latest/download/$apkName';

/// 从 "build-12" 这样的标签里取出 12。
int? buildNumberFromTag(String? tag) {
  if (tag == null) return null;
  final m = RegExp(r'(\d+)$').firstMatch(tag.trim());
  return m == null ? null : int.tryParse(m.group(1)!);
}

/// 点“检查更新”时调用：有新版本就弹窗问要不要更新，没有就提示已是最新版。
Future<void> checkForUpdate(BuildContext context) async {
  void say(String zh, String en) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr(zh, en))));
    }
  }

  try {
    final info = await PackageInfo.fromPlatform();
    final current = int.tryParse(info.buildNumber) ?? 0;
    final api = await _updateClient();
    final res = await api
        .get(Uri.parse(_latestReleaseApi), headers: {'Accept': 'application/vnd.github+json'})
        .timeout(const Duration(seconds: 10));
    api.close();
    if (res.statusCode != 200) {
      say('暂时查不到新版本，请稍后再试（HTTP ${res.statusCode}）', 'Couldn\'t check right now (HTTP ${res.statusCode}). Try again later.');
      return;
    }
    final json = jsonDecode(res.body);
    final latest = buildNumberFromTag(json is Map ? json['tag_name']?.toString() : null);
    if (latest == null || latest <= current) {
      say('已经是最新版本（$current）', 'You have the latest version ($current).');
      return;
    }
    if (!context.mounted) return;

    final update = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('有新版本', 'Update available')),
        content: Text(tr('新版本 $latest 已经可以安装（当前是 $current）。'
            '点“立即更新”会下载安装包，下载完点开它安装即可。',
            'Version $latest is ready to install (you have $current). '
            'Tap "Update now" to download it, then open the file to install.')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('以后再说', 'Later'))),
          FilledButton(autofocus: isTvApp, onPressed: () => Navigator.pop(ctx, true), child: Text(tr('立即更新', 'Update now'))),
        ],
      ),
    );
    if (update == true && context.mounted) {
      await _downloadAndInstall(context);
    }
  } catch (_) {
    say('检查更新失败，请检查网络后再试', 'Couldn\'t check for updates. Check your connection and try again.');
  }
}

/// App 自己下载新版安装包，下载完直接弹出安卓的安装界面（电视盒子常常没有浏览器）。
Future<void> _downloadAndInstall(BuildContext context) async {
  final progress = ValueNotifier<String>(tr('正在下载新版…', 'Downloading the update…'));
  var dialogOpen = true;
  showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => AlertDialog(
      content: Row(children: [
        const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2.5)),
        const SizedBox(width: 16),
        Expanded(child: ValueListenableBuilder<String>(valueListenable: progress, builder: (_, v, __) => Text(v))),
      ]),
    ),
  ).then((_) => dialogOpen = false);

  void closeDialog() {
    if (dialogOpen && context.mounted) {
      dialogOpen = false;
      Navigator.of(context, rootNavigator: true).pop();
    }
  }

  Future<void> fallback(String why) async {
    closeDialog();
    // 自己下载失败时再试试交给浏览器。
    try {
      final ok = await launchUrl(Uri.parse(_downloadUrl), mode: LaunchMode.externalApplication);
      if (ok) return;
    } catch (_) {}
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(tr('下载新版失败：$why', 'Couldn\'t download the update: $why'))));
    }
  }

  try {
    // 自己下载：跟着 GitHub 的跳转，边下边显示进度。
    final dir = await getTemporaryDirectory();
    final file = File('${dir.path}/$apkName');
    final client = await _updateClient();
    try {
      final res = await client.send(http.Request('GET', Uri.parse(_downloadUrl))).timeout(const Duration(seconds: 30));
      if (res.statusCode != 200) {
        await fallback('HTTP ${res.statusCode}');
        return;
      }
      final total = res.contentLength ?? 0;
      var got = 0;
      final sink = file.openWrite();
      await for (final chunk in res.stream) {
        sink.add(chunk);
        got += chunk.length;
        if (total > 0) {
          final pct = (got * 100 ~/ total);
          progress.value = tr('正在下载新版… $pct%', 'Downloading the update… $pct%');
        }
      }
      await sink.close();
      // 下载不完整（比如新版还在发布中）时不要拿去安装。
      if (total > 0 && got < total) {
        await fallback(tr('下载不完整（$got / $total），请稍后再试', 'incomplete download ($got / $total), try again later'));
        return;
      }
    } finally {
      client.close();
    }
    closeDialog();
    if (!context.mounted) return;
    // 下载完先弹一个对话框，点“安装”才打开安装界面；没弹出来可以再点一次。
    await showDialog<void>(
      context: context,
      builder: (ctx) {
        String? note;
        return StatefulBuilder(builder: (ctx, setInner) {
          Future<void> install() async {
            final result = await OpenFilex.open(file.path, type: 'application/vnd.android.package-archive');
            if (result.type == ResultType.done) {
              setInner(() => note = tr('如果安装界面没有出现，再点一次"安装"。', 'If the installer didn\'t appear, tap Install again.'));
            } else if (result.type == ResultType.permissionDenied) {
              setInner(() => note = tr('需要允许这个 App 安装应用：在系统设置里打开"安装未知应用"，回来再点"安装"。',
                  'Allow this app to install apps (Install unknown apps in system settings), then tap Install again.'));
            } else {
              setInner(() => note = tr('打不开安装包：${result.message}', 'Couldn\'t open the installer: ${result.message}'));
            }
          }

          return AlertDialog(
            title: Text(tr('新版已下载好', 'Update downloaded')),
            content: Text(note ?? tr('点"安装"打开安装界面。', 'Tap Install to open the installer.')),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('以后再说', 'Later'))),
              FilledButton(autofocus: true, onPressed: install, child: Text(tr('安装', 'Install'))),
            ],
          );
        });
      },
    );
  } catch (err) {
    await fallback(err.toString());
  }
}


/// 下载更新用的 http 客户端：除了系统自带的根证书，再加上打包进 App 的一套根证书。
/// 老的电视盒子系统证书太旧，没有 GitHub 下载服务器用的根证书，会报 CERTIFICATE_VERIFY_FAILED。
/// 证书校验照常进行，只是多认几个根证书。
Future<http.Client> _updateClient() async {
  try {
    final pem = await rootBundle.load('assets/ca-roots.pem');
    final ctx = SecurityContext(withTrustedRoots: true);
    try {
      ctx.setTrustedCertificatesBytes(pem.buffer.asUint8List());
    } on TlsException {
      // 有的证书和系统里的重复时会报错，忽略即可。
    }
    return IOClient(HttpClient(context: ctx));
  } catch (_) {
    return http.Client();
  }
}
