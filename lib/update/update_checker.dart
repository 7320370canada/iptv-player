import 'dart:convert';

import 'package:flutter/material.dart';

import '../app_config.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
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
    if (update == true) {
      await launchUrl(Uri.parse(_downloadUrl), mode: LaunchMode.externalApplication);
    }
  } catch (_) {
    say('检查更新失败，请检查网络后再试', 'Couldn\'t check for updates. Check your connection and try again.');
  }
}
