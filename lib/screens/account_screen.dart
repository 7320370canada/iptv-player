import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';

import '../accounts/account_store.dart';
import '../portal/stalker_client.dart';
import '../l10n.dart';
import '../update/update_checker.dart';
import '../diag/stream_diag.dart';

/// 账号信息：门户、MAC。
class AccountScreen extends StatelessWidget {
  const AccountScreen({super.key, required this.account, required this.info, this.log = const []});

  final PortalAccount account;
  final PortalAccountInfo info;

  /// 这次登录以来和服务器的请求记录，用来发诊断报告。
  final List<String> log;

  Future<String> _report() async => [
        'IPTV 诊断报告',
        '时间：${DateTime.now().toIso8601String()}',
        ...await deviceLines(),
        '结果：登录成功',
        '登录方式：${account.isXtream ? 'Xtream Codes' : 'MAC'}',
        '门户地址：${account.portal}',
        '',
        '请求记录（含播放记录）：',
        ...log.map((l) => '- $l'),
      ].join('\n');

  Future<void> _send(BuildContext context) async {
    final text = await _report();
    await Clipboard.setData(ClipboardData(text: text));
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(tr('报告已复制，邮件里没有内容时长按粘贴即可',
              'Report copied. If the email is empty, long-press and paste.'))));
    }
    await Share.share(text, subject: 'IPTV 诊断报告');
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(account.name)),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Row(children: [
            Icon(Icons.check_circle, color: theme.colorScheme.primary),
            const SizedBox(width: 8),
            Text(tr('登录成功', 'Logged in'), style: theme.textTheme.titleLarge),
          ]),
          const SizedBox(height: 16),
          _row(tr('门户', 'Portal'), account.portal),
          if (account.isXtream)
            _row(tr('用户名', 'Username'), account.username ?? '')
          else
            _row('MAC', account.mac),
          if (info.login != null && info.login!.isNotEmpty) _row(tr('账号', 'Account'), info.login!),
          const SizedBox(height: 24),
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton.icon(
              onPressed: () => _send(context),
              icon: const Icon(Icons.send, size: 18),
              label: Text(tr('发送诊断报告', 'Send report')),
            ),
          ),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton.icon(
              onPressed: () => checkForUpdate(context),
              icon: const Icon(Icons.system_update, size: 18),
              label: Text(tr('检查更新', 'Check for updates')),
            ),
          ),
          const SizedBox(height: 4),
          Text(tr('分组或频道显示不对时，可以把报告发给开发者。', 'If groups or channels look wrong, send this report to the developer.'),
              style: theme.textTheme.bodySmall),
        ],
      ),
    );
  }

  Widget _row(String label, String value) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(width: 72, child: Text(label, style: const TextStyle(color: Color(0xFF9AA4B2)))),
          Expanded(child: SelectableText(value)),
        ]),
      );
}
