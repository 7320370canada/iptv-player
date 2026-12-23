import 'dart:convert';

import 'package:flutter/material.dart';

import '../app_config.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:ota_update/ota_update.dart';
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
    final res = await http
        .get(Uri.parse(_latestReleaseApi), headers: {'Accept': 'application/vnd.github+json'})
        .timeout(const Duration(seconds: 10));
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
    await for (final e in OtaUpdate().execute(_downloadUrl, destinationFilename: apkName)) {
      switch (e.status) {
        case OtaStatus.DOWNLOADING:
          progress.value = tr('正在下载新版… ${e.value ?? ''}%', 'Downloading the update… ${e.value ?? ''}%');
          break;
        case OtaStatus.INSTALLING:
          closeDialog();
          return;
        case OtaStatus.PERMISSION_NOT_GRANTED_ERROR:
          closeDialog();
          if (context.mounted) {
            ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                content: Text(tr('需要允许这个 App 安装应用：在系统设置里打开"安装未知应用"后再点一次检查更新',
                    'Allow this app to install apps (Install unknown apps in system settings), then check again.'))));
          }
          return;
        default:
          if (e.status.toString().contains('ERROR')) {
            await fallback('${e.status.name} ${e.value ?? ''}'.trim());
            return;
          }
      }
    }
  } catch (err) {
    await fallback(err.toString());
  }
}
