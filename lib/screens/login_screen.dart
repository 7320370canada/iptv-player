import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:share_plus/share_plus.dart';

import '../accounts/account_store.dart';
import '../portal/mac.dart';
import '../portal/stalker_client.dart';
import '../portal/xtream_client.dart';
import '../update/update_checker.dart';
import 'home_screen.dart';
import '../l10n.dart';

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
  final _user = TextEditingController();
  final _pass = TextEditingController();
  bool _xtream = false;
  bool _hidePass = true;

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
    _xtream = a.isXtream;
    _portal.text = a.portal;
    if (!a.isXtream) _mac.text = a.mac;
    _user.text = a.username ?? '';
    _pass.text = a.password ?? '';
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
      SnackBar(content: Text(tr('MAC 已复制，可以发给服务商开通', 'MAC copied. Send it to your provider to activate.'))),
    );
  }

  Future<void> _login({PortalAccount? existing}) async {
    final xtream = existing?.isXtream ?? _xtream;
    final portal = existing?.portal ?? _portal.text.trim();
    if (portal.isEmpty) {
      setState(() => _error = xtream
          ? tr('请填写服务器地址。', 'Please enter the server address.')
          : tr('请填写门户地址。', 'Please enter the portal address.'));
      return;
    }

    String mac = '';
    String user = '';
    String pass = '';
    if (xtream) {
      user = existing?.username ?? _user.text.trim();
      pass = existing?.password ?? _pass.text;
      if (user.isEmpty || pass.isEmpty) {
        setState(() => _error = tr('请填写用户名和密码。', 'Please enter the username and password.'));
        return;
      }
    } else {
      final m = existing?.mac ?? normalizeMac(_mac.text);
      if (m == null) {
        setState(() => _error = tr('MAC 格式不对，应为 12 位十六进制，例如 00:1A:79:12:34:56。', 'Invalid MAC. Use 12 hex digits, for example 00:1A:79:12:34:56.'));
        return;
      }
      mac = m;
    }

    setState(() {
      _busy = true;
      _error = null;
      _report = null;
    });
    final PortalClient client = xtream
        ? XtreamClient(serverInput: portal, username: user, password: pass)
        : StalkerClient(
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
      final report = await _buildReport(portal, xtream ? '' : mac, xtream ? user : '', e, client.log);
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
          name: _name.text.trim().isEmpty ? tr('我的账号', 'My account') : _name.text.trim(),
          portal: portal,
          mac: mac,
          type: xtream ? 'xtream' : 'stalker',
          username: xtream ? user : null,
          password: xtream ? pass : null,
          serialNumber: xtream || _serial.text.trim().isEmpty ? null : _serial.text.trim(),
          deviceId: xtream || _deviceId.text.trim().isEmpty ? null : _deviceId.text.trim(),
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

  void _fill(PortalAccount a) {
    _xtream = a.isXtream;
    _portal.text = a.portal;
    if (!a.isXtream) _mac.text = a.mac;
    _user.text = a.username ?? '';
    _pass.text = a.password ?? '';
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
      SnackBar(content: Text(tr('MAC 已复制，可以发给服务商开通', 'MAC copied. Send it to your provider to activate.'))),
    );
  }

  Future<void> _login({PortalAccount? existing}) async {
    final portal = existing?.portal ?? _portal.text.trim();
    final mac = existing?.mac ?? normalizeMac(_mac.text);
    if (portal.isEmpty) {
      setState(() => _error = tr('请填写门户地址。', 'Please enter the portal address.'));
      return;
    }
    if (mac == null) {
      setState(() => _error = tr('MAC 格式不对，应为 12 位十六进制，例如 00:1A:79:12:34:56。', 'Invalid MAC. Use 12 hex digits, for example 00:1A:79:12:34:56.'));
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
          name: _name.text.trim().isEmpty ? tr('我的账号', 'My account') : _name.text.trim(),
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
      String portal, String mac, String user, PortalException e, List<String> log) async {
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
      if (mac.isNotEmpty) ...[
        '登录方式：MAC',
        'MAC：$masked',
        '高级选项：序列号${_serial.text.trim().isEmpty ? '未填' : '已填'}，设备 ID${_deviceId.text.trim().isEmpty ? '未填' : '已填'}',
      ] else ...[
        '登录方式：Xtream Codes',
        '用户名：${user.length > 2 ? '${user.substring(0, 2)}***' : '***'}（密码不记录）',
      ],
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
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('诊断信息已复制', 'Diagnostics copied'))));
  }

  Future<void> _shareReport() async {
    if (_report == null) return;
    // 先复制，邮件里没带上内容时可以直接粘贴。
    await Clipboard.setData(ClipboardData(text: _report!));
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(tr('报告已复制，邮件里没有内容时长按粘贴即可',
              'Report copied. If the email is empty, long-press and paste.'))));
    }
    await Share.share(_report!, subject: 'IPTV 诊断报告');
  }

  InputDecoration _field(String label, {String? hint}) => InputDecoration(
        labelText: label,
        hintText: hint,
        isDense: true,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
      );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // 横屏一屏放下：左边填写，右边是登录按钮和已保存的账号。
    final form = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        Text(tr('添加账号', 'Add account'), style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold)),
        const Spacer(),
        SegmentedButton<bool>(
          style: const ButtonStyle(visualDensity: VisualDensity.compact),
          segments: [
            ButtonSegment(value: false, label: Text(tr('MAC 登录', 'MAC'))),
            const ButtonSegment(value: true, label: Text('Xtream')),
          ],
          selected: {_xtream},
          onSelectionChanged: _busy ? null : (v) => setState(() {
            _xtream = v.first;
            _error = null;
            _report = null;
          }),
        ),
      ]),
      const SizedBox(height: 10),
      TextField(
        controller: _portal,
        keyboardType: TextInputType.url,
        autocorrect: false,
        decoration: _xtream
            ? _field(tr('服务器地址', 'Server address'), hint: tr('http://域名:端口', 'http://host:port'))
            : _field(tr('门户地址', 'Portal address'), hint: tr('http://域名:端口/c/', 'http://host:port/c/')),
      ),
      const SizedBox(height: 10),
      if (_xtream) ...[
        TextField(
          controller: _user,
          autocorrect: false,
          decoration: _field(tr('用户名', 'Username')),
        ),
        const SizedBox(height: 10),
        TextField(
          controller: _pass,
          obscureText: _hidePass,
          autocorrect: false,
          enableSuggestions: false,
          decoration: _field(tr('密码', 'Password')).copyWith(
            suffixIcon: IconButton(
              tooltip: _hidePass ? tr('显示密码', 'Show password') : tr('隐藏密码', 'Hide password'),
              icon: Icon(_hidePass ? Icons.visibility : Icons.visibility_off, size: 20),
              onPressed: () => setState(() => _hidePass = !_hidePass),
            ),
          ),
        ),
      ] else Row(children: [
        Expanded(
          child: TextField(
            controller: _mac,
            autocorrect: false,
            textCapitalization: TextCapitalization.characters,
            decoration: _field(tr('MAC 地址', 'MAC address')),
          ),
        ),
        IconButton(
          tooltip: tr('重新生成 MAC', 'Generate new MAC'),
          onPressed: _busy ? null : _regenerate,
          icon: const Icon(Icons.refresh, size: 20),
        ),
        IconButton(
          tooltip: tr('复制 MAC，发给服务商开通', 'Copy MAC to send to your provider'),
          onPressed: _copyMac,
          icon: const Icon(Icons.copy, size: 20),
        ),
      ]),
      const SizedBox(height: 10),
      TextField(controller: _name, decoration: _field(tr('账号名称（可不填）', 'Account name (optional)'))),
      if (!_xtream) Align(
        alignment: Alignment.centerLeft,
        child: TextButton.icon(
          style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
          onPressed: () => setState(() => _showAdvanced = !_showAdvanced),
          icon: Icon(_showAdvanced ? Icons.expand_less : Icons.expand_more, size: 18),
          label: Text(tr('高级选项：序列号、设备 ID', 'Advanced: serial number, device ID')),
        ),
      ),
      if (_showAdvanced && !_xtream)
        Row(children: [
          Expanded(child: TextField(controller: _serial, decoration: _field(tr('序列号', 'Serial number')))),
          const SizedBox(width: 8),
          Expanded(child: TextField(controller: _deviceId, decoration: _field(tr('设备 ID', 'Device ID')))),
        ]),
    ]);

    final side = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SizedBox(
        height: 48,
        child: FilledButton(
          onPressed: _busy ? null : () => _login(),
          child: _busy
              ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2))
              : Text(tr('登录', 'Log in'), style: const TextStyle(fontSize: 16)),
        ),
      ),
      if (_error != null) ...[
        const SizedBox(height: 8),
        Text(_error!,
            maxLines: 4,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: theme.colorScheme.error, fontSize: 13)),
        if (_report != null)
          Row(children: [
            TextButton.icon(
              onPressed: _copyReport,
              icon: const Icon(Icons.copy, size: 16),
              label: Text(tr('复制诊断信息', 'Copy diagnostics')),
            ),
            TextButton.icon(
              onPressed: _shareReport,
              icon: const Icon(Icons.send, size: 16),
              label: Text(tr('发送诊断报告', 'Send report')),
            ),
          ]),
      ],
      const SizedBox(height: 12),
      Text(tr('已保存的账号', 'Saved accounts'), style: theme.textTheme.titleSmall),
      const SizedBox(height: 4),
      Expanded(
        child: _saved.isEmpty
            ? Text(tr('登录成功后会保存在这里', 'Accounts appear here after you log in'), style: theme.textTheme.bodySmall)
            : ListView(children: [
                for (final a in _saved)
                  ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: Text(a.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                    subtitle: Text(a.isXtream ? 'Xtream · ${a.username ?? ''}' : a.mac),
                    onTap: _busy ? null : () => setState(() => _fill(a)),
                    trailing: OutlinedButton(
                      onPressed: _busy ? null : () => _login(existing: a),
                      child: Text(tr('登录', 'Log in')),
                    ),
                  ),
              ]),
      ),
    ]);

    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(flex: 3, child: SingleChildScrollView(child: form)),
            const SizedBox(width: 20),
            Expanded(flex: 2, child: side),
          ]),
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
    _user.dispose();
    _pass.dispose();
    super.dispose();
  }
}
