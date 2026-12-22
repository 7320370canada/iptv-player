import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:share_plus/share_plus.dart';

import '../accounts/account_store.dart';
import '../portal/mac.dart';
import '../portal/stalker_client.dart';
import '../update/update_checker.dart';
import 'home_screen.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key, this.store});

  final AccountStore? store;

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  late final AccountStore _store = widget.store ?? AccountStore();
  final _portal = TextEditingController();
  final _mac = TextEditingController();
  final _name = TextEditingController();
  final _serial = TextEditingController();
  final _deviceId = TextEditingController();

  bool _showAdvanced = false;
  bool _autoTried = false;
  bool _busy = false;
  String? _error;
  String? _report;
  List<PortalAccount> _saved = [];

  @override
  void initState() {
    super.initState();
    _init();
    WidgetsBinding.instance.addPostFrameCallback((_) => checkForUpdate(context));
  }

  Future<void> _init() async {
    var mac = await _store.deviceMac();
    if (mac == null) {
      mac = generateMac();
      await _store.setDeviceMac(mac);
    }
    final saved = await _store.load();
    if (!mounted) return;
    setState(() {
      _mac.text = mac!;
      _saved = saved;
      // 填好上次用的账号，自动登录失败时不用重新输入。
      if (saved.isNotEmpty) _fill(saved.first);
    });
    // 打开 App 时自动用上次的账号登录。
    if (saved.isNotEmpty && !_autoTried) {
      _autoTried = true;
      await _login(existing: saved.first);
    }
  }

  void _fill(PortalAccount a) {
    _portal.text = a.portal;
    _mac.text = a.mac;
    _name.text = a.name;
    _serial.text = a.serialNumber ?? '';
    _deviceId.text = a.deviceId ?? '';
  }

  Future<void> _regenerate() async {
    final mac = generateMac();
    await _store.setDeviceMac(mac);
    setState(() => _mac.text = mac);
  }

  Future<void> _copyMac() async {
    await Clipboard.setData(ClipboardData(text: _mac.text));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('MAC 已复制，可以发给服务商开通')),
    );
  }

  Future<void> _login({PortalAccount? existing}) async {
    final portal = existing?.portal ?? _portal.text.trim();
    final mac = existing?.mac ?? normalizeMac(_mac.text);
    if (portal.isEmpty) {
      setState(() => _error = '请填写门户地址。');
      return;
    }
    if (mac == null) {
      setState(() => _error = 'MAC 格式不对，应为 12 位十六进制，例如 00:1A:79:12:34:56。');
      return;
    }

    setState(() {
      _busy = true;
      _error = null;
      _report = null;
    });
    final client = StalkerClient(
      portalInput: portal,
      mac: mac,
      serialNumber: existing?.serialNumber ?? _serial.text.trim(),
      deviceId: existing?.deviceId ?? _deviceId.text.trim(),
    );
    PortalAccountInfo info;
    try {
      info = await client.login();
    } on PortalException catch (e) {
      client.close();
      final report = await _buildReport(portal, mac, e, client.log);
      if (mounted) {
        setState(() {
          _error = e.message;
          _report = report;
          _busy = false;
        });
      }
      return;
    }

    final account = existing ??
        PortalAccount(
          name: _name.text.trim().isEmpty ? '我的账号' : _name.text.trim(),
          portal: portal,
          mac: mac,
          serialNumber: _serial.text.trim().isEmpty ? null : _serial.text.trim(),
          deviceId: _deviceId.text.trim().isEmpty ? null : _deviceId.text.trim(),
        );
    await _store.save(account);
    if (!mounted) {
      client.close();
      return;
    }
    setState(() => _busy = false);
    // HomeScreen 用完会关闭 client。
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => HomeScreen(client: client, account: account, info: info, store: _store),
    ));
    // 从主界面点“切换账号”回到这里：信息保持填好，可以改了再登录。
    final saved = await _store.load();
    if (mounted) setState(() => _saved = saved);
  }

  Future<String> _buildReport(
      String portal, String mac, PortalException e, List<String> log) async {
    var version = '未知';
    try {
      final info = await PackageInfo.fromPlatform();
      version = '${info.version} (${info.buildNumber})';
    } catch (_) {}
    // MAC 只留前后几位，中间打码。
    final masked = mac.length == 17 ? '${mac.substring(0, 9)}**:**:${mac.substring(15)}' : '***';
    return [
      'IPTV 诊断报告',
      '时间：${DateTime.now().toIso8601String()}',
      'App 版本：$version',
      '门户地址：$portal',
      'MAC：$masked',
      '高级选项：序列号${_serial.text.trim().isEmpty ? '未填' : '已填'}，设备 ID${_deviceId.text.trim().isEmpty ? '未填' : '已填'}',
      '结果：${e.kind.name}',
      '',
      '请求记录：',
      ...log.map((l) => '- $l'),
    ].join('\n');
  }

  Future<void> _copyReport() async {
    if (_report == null) return;
    await Clipboard.setData(ClipboardData(text: _report!));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('诊断信息已复制')));
  }

  Future<void> _shareReport() async {
    if (_report == null) return;
    await Share.share(_report!, subject: 'IPTV 诊断报告');
  }

  InputDecoration _field(String label, {String? hint}) => InputDecoration(
        labelText: label,
        hintText: hint,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
      );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 24, 20, 24),
          children: [
            Text('添加账号', style: theme.textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.bold)),
            const SizedBox(height: 6),
            Text('用服务商给你的门户地址和 MAC 登录', style: theme.textTheme.bodyMedium),
            const SizedBox(height: 20),
            TextField(
              controller: _portal,
              keyboardType: TextInputType.url,
              autocorrect: false,
              decoration: _field('门户地址', hint: 'http://域名:端口/c/'),
            ),
            const SizedBox(height: 16),
            Row(children: [
              Expanded(
                child: TextField(
                  controller: _mac,
                  autocorrect: false,
                  textCapitalization: TextCapitalization.characters,
                  decoration: _field('MAC 地址'),
                ),
              ),
              const SizedBox(width: 8),
              IconButton.filledTonal(
                tooltip: '重新生成 MAC',
                onPressed: _busy ? null : _regenerate,
                icon: const Icon(Icons.refresh),
              ),
              IconButton.filledTonal(
                tooltip: '复制 MAC',
                onPressed: _copyMac,
                icon: const Icon(Icons.copy),
              ),
            ]),
            const SizedBox(height: 6),
            Text(
              'App 已为这台手机生成 MAC。把它发给服务商开通后再登录，也可以改成旧机顶盒的 MAC。',
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 16),
            TextField(controller: _name, decoration: _field('账号名称（可不填）')),
            const SizedBox(height: 8),
            TextButton.icon(
              onPressed: () => setState(() => _showAdvanced = !_showAdvanced),
              icon: Icon(_showAdvanced ? Icons.expand_less : Icons.expand_more),
              label: const Text('高级选项：序列号、设备 ID'),
            ),
            if (_showAdvanced) ...[
              TextField(controller: _serial, decoration: _field('序列号（门户要求时才填）')),
              const SizedBox(height: 12),
              TextField(controller: _deviceId, decoration: _field('设备 ID（门户要求时才填）')),
              const SizedBox(height: 8),
            ],
            if (_error != null) ...[
              const SizedBox(height: 8),
              Text(_error!, style: TextStyle(color: theme.colorScheme.error)),
              if (_report != null) ...[
                const SizedBox(height: 8),
                Row(children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _copyReport,
                      icon: const Icon(Icons.copy, size: 18),
                      label: const Text('复制诊断信息'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: FilledButton.tonalIcon(
                      onPressed: _shareReport,
                      icon: const Icon(Icons.send, size: 18),
                      label: const Text('发送诊断报告'),
                    ),
                  ),
                ]),
                const SizedBox(height: 4),
                Text('选 Gmail，发给你自己的邮箱，标题保持“IPTV 诊断报告”。',
                    style: theme.textTheme.bodySmall),
              ],
            ],
            const SizedBox(height: 16),
            SizedBox(
              height: 52,
              child: FilledButton(
                onPressed: _busy ? null : () => _login(),
                child: _busy
                    ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Text('登录', style: TextStyle(fontSize: 16)),
              ),
            ),
            if (_saved.isNotEmpty) ...[
              const SizedBox(height: 28),
              Text('已保存的账号', style: theme.textTheme.titleSmall),
              const SizedBox(height: 8),
              for (final a in _saved)
                Card(
                  child: ListTile(
                    title: Text(a.name),
                    subtitle: Text(a.mac),
                    trailing: OutlinedButton(
                      onPressed: _busy ? null : () => _login(existing: a),
                      child: const Text('登录'),
                    ),
                  ),
                ),
            ],
          ],
        ),
        ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    _portal.dispose();
    _mac.dispose();
    _name.dispose();
    _serial.dispose();
    _deviceId.dispose();
    super.dispose();
  }
}
