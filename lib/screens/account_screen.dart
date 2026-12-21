import 'package:flutter/material.dart';

import '../accounts/account_store.dart';
import '../portal/stalker_client.dart';

/// 第一阶段的验收界面：登录成功后显示账号和到期日。
/// 第二阶段会换成频道列表。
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
            Text('登录成功', style: theme.textTheme.titleLarge),
          ]),
          const SizedBox(height: 16),
          _row('门户', account.portal),
          _row('MAC', account.mac),
          if (info.login != null && info.login!.isNotEmpty) _row('账号', info.login!),
          _row('到期日', info.expiry ?? '门户没有返回'),
          const SizedBox(height: 24),
          Text('频道列表将在下一阶段加入。', style: theme.textTheme.bodySmall),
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
