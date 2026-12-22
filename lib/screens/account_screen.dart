import 'package:flutter/material.dart';

import '../accounts/account_store.dart';
import '../portal/stalker_client.dart';
import '../l10n.dart';

/// 账号信息：门户、MAC。
class AccountScreen extends StatelessWidget {
  const AccountScreen({super.key, required this.account, required this.info});

  final PortalAccount account;
  final PortalAccountInfo info;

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
