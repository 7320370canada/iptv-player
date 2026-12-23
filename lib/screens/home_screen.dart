import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../accounts/account_store.dart';
import '../player/live_player.dart';
import '../player/player_view.dart';
import '../portal/stalker_client.dart';
import 'account_screen.dart';
import '../l10n.dart';

const String _all = '__all__';
const String _fav = '__fav__';

/// 横屏主界面：左右各占一半。右边固定是播放窗口和节目单；
/// 左边先显示分组，点一个分组后换成这个分组的频道，左上“分组”按钮再回到分组列表。
class HomeScreen extends StatefulWidget {
  const HomeScreen({
    super.key,
    required this.client,
    required this.account,
    required this.info,
    required this.store,
  });

  final PortalClient client;
  final PortalAccount account;
  final PortalAccountInfo info;
  final AccountStore store;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  late final LivePlayer _live = LivePlayer(widget.client);
  final _search = TextEditingController();

  List<Genre> _genres = [];
  List<Channel> _channels = [];
  Set<String> _favorites = {};
  String _group = _all;
  bool _showGroups = true;
  bool _searching = false;
  bool _loading = true;
  String? _error;

  List<EpgItem> _epg = [];
  bool _epgLoading = false;
  int _epgRequest = 0;

  // 遥控器数字键换台：按下的数字先攒着，1.5 秒没再按就跳到这个频道号。
  String _digits = '';
  Timer? _digitTimer;

  static const _panel = Color(0xFF151A21);
  static const _muted = Color(0xFF9AA4B2);

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final favorites = await widget.store.favorites(widget.account);
      List<Genre> genres = [];
      try {
        genres = await widget.client.getGenres();
      } on PortalException {
        // 没有分类也能看频道。
      }
      final channels = await widget.client.getChannels();
      // 频道带分组但分组没读到（比如服务器刚才限流），再读一次。
      if (genres.isEmpty && channels.any((c) => c.genreId.isNotEmpty)) {
        try {
          genres = await widget.client.getGenres();
        } on PortalException {
          // 仍然失败就只显示“全部”。
        }
      }
      if (!mounted) return;
      setState(() {
        _favorites = favorites;
        _genres = genres.where((g) => channels.any((c) => c.inGenre(g.id))).toList();
        _channels = channels;
        _loading = false;
        if (channels.isEmpty) _error = tr('门户没有返回任何频道。', 'The portal returned no channels.');
      });
    } on PortalException catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e.message;
      });
    }
  }

  List<Channel> get _visible {
    Iterable<Channel> list = _channels;
    if (_group == _fav) {
      list = list.where((c) => _favorites.contains(c.id));
    } else if (_group != _all) {
      list = list.where((c) => c.inGenre(_group));
    }
    return searchChannels(list.toList(), _search.text);
  }

  int _countIn(String group) {
    if (group == _all) return _channels.length;
    if (group == _fav) return _channels.where((c) => _favorites.contains(c.id)).length;
    return _channels.where((c) => c.inGenre(group)).length;
  }

  Future<void> _select(Channel c) async {
    if (_live.current?.id == c.id) {
      _openFullscreen();
      return;
    }
    _live.play(c);
    final req = ++_epgRequest;
    setState(() {
      _epg = [];
      _epgLoading = true;
    });
    final epg = await widget.client.getShortEpg(c);
    if (!mounted || req != _epgRequest) return;
    setState(() {
      _epg = epg;
      _epgLoading = false;
    });
  }

  void _openFullscreen() {
    if (_live.current == null) return;
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => FullscreenPlayer(live: _live, channels: _visible),
    ));
  }

  Future<void> _toggleFavorite(Channel c) async {
    setState(() {
      if (!_favorites.remove(c.id)) _favorites.add(c.id);
    });
    await widget.store.setFavorites(widget.account, _favorites);
  }

  void _backToGroups() => setState(() {
        _showGroups = true;
        _searching = false;
        _search.clear();
      });

  void _stepChannel(int delta) {
    final list = _visible;
    if (list.isEmpty) return;
    final i = list.indexWhere((c) => c.id == _live.current?.id);
    _select(list[((i < 0 ? 0 : i) + delta + list.length) % list.length]);
  }

  static const _digitKeys = {
    LogicalKeyboardKey.digit0: '0', LogicalKeyboardKey.digit1: '1', LogicalKeyboardKey.digit2: '2',
    LogicalKeyboardKey.digit3: '3', LogicalKeyboardKey.digit4: '4', LogicalKeyboardKey.digit5: '5',
    LogicalKeyboardKey.digit6: '6', LogicalKeyboardKey.digit7: '7', LogicalKeyboardKey.digit8: '8',
    LogicalKeyboardKey.digit9: '9', LogicalKeyboardKey.numpad0: '0', LogicalKeyboardKey.numpad1: '1',
    LogicalKeyboardKey.numpad2: '2', LogicalKeyboardKey.numpad3: '3', LogicalKeyboardKey.numpad4: '4',
    LogicalKeyboardKey.numpad5: '5', LogicalKeyboardKey.numpad6: '6', LogicalKeyboardKey.numpad7: '7',
    LogicalKeyboardKey.numpad8: '8', LogicalKeyboardKey.numpad9: '9',
  };

  /// 遥控器上的数字键和频道加减键。焦点在搜索框里时不会走到这里。
  KeyEventResult _onKey(FocusNode node, KeyEvent e) {
    if (e is! KeyDownEvent) return KeyEventResult.ignored;
    final d = _digitKeys[e.logicalKey];
    if (d != null && _channels.isNotEmpty) {
      _digitTimer?.cancel();
      setState(() => _digits = (_digits + d).length > 5 ? d : _digits + d);
      _digitTimer = Timer(const Duration(milliseconds: 1500), () {
        final n = int.tryParse(_digits);
        setState(() => _digits = '');
        if (n == null) return;
        final match = _channels.where((c) => c.number == n);
        if (match.isNotEmpty) _select(match.first);
      });
      return KeyEventResult.handled;
    }
    if (e.logicalKey == LogicalKeyboardKey.channelUp) {
      _stepChannel(-1);
      return KeyEventResult.handled;
    }
    if (e.logicalKey == LogicalKeyboardKey.channelDown) {
      _stepChannel(1);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      // 在频道列表里按返回键，先回到分组列表。
      canPop: _showGroups || _loading || _error != null,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _backToGroups();
      },
      child: Focus(
        onKeyEvent: _onKey,
        child: Stack(children: [
          _scaffold(),
          if (_digits.isNotEmpty)
            Positioned(
              top: 16,
              right: 24,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
                decoration: BoxDecoration(color: Colors.black87, borderRadius: BorderRadius.circular(10)),
                child: Text(_digits,
                    style: const TextStyle(fontSize: 32, fontWeight: FontWeight.w700, color: Colors.white,
                        decoration: TextDecoration.none)),
              ),
            ),
        ]),
      ),
    );
  }

  Widget _scaffold() {
    return Scaffold(
      body: SafeArea(
        child: _loading
            ? const Center(child: CircularProgressIndicator())
            : _error != null
                ? _errorView()
                : Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    Expanded(child: _showGroups ? _groupColumn() : _channelColumn()),
                    const VerticalDivider(width: 1),
                    Expanded(child: _playerColumn()),
                  ]),
      ),
    );
  }

  Widget _errorView() => Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(_error!, textAlign: TextAlign.center),
          const SizedBox(height: 12),
          OutlinedButton(onPressed: _load, child: Text(tr('重试', 'Retry'))),
        ]),
      );

  // 左栏：分组
  Widget _groupColumn() {
    final groups = <MapEntry<String, String>>[
      MapEntry(_all, tr('全部', 'All')),
      MapEntry(_fav, tr('收藏', 'Favorites')),
      for (final g in _genres) MapEntry(g.id, g.title),
    ];
    return Container(
      color: _panel,
      child: Column(children: [
        ListTile(
          dense: true,
          title: Text(widget.account.name, maxLines: 1, overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w700)),
          trailing: Row(mainAxisSize: MainAxisSize.min, children: [
            IconButton(
              tooltip: tr('账号信息', 'Account info'),
              icon: const Icon(Icons.person_outline, size: 20),
              onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                builder: (_) => AccountScreen(account: widget.account, info: widget.info, log: widget.client.log),
              )),
            ),
            IconButton(
              tooltip: tr('切换账号', 'Switch account'),
              icon: const Icon(Icons.swap_horiz, size: 20),
              onPressed: () => Navigator.of(context).pop(),
            ),
          ]),
        ),
        const Divider(height: 1),
        Expanded(
          child: ListView.builder(
            itemCount: groups.length,
            itemBuilder: (context, i) {
              final g = groups[i];
              final selected = g.key == _group;
              final tile = ListTile(
                dense: true,
                autofocus: selected,
                selected: selected,
                selectedTileColor: Theme.of(context).colorScheme.primary.withValues(alpha: 0.18),
                title: Text(g.value, maxLines: 1, overflow: TextOverflow.ellipsis),
                trailing: Text('${_countIn(g.key)}',
                    style: const TextStyle(fontSize: 12, color: _muted)),
                onTap: () => setState(() {
                  _group = g.key;
                  _showGroups = false;
                }),
              );
              return Focus(
                canRequestFocus: false,
                skipTraversal: true,
                onKeyEvent: (node, e) {
                  // 遥控器右键打开这个分组。
                  if (e is KeyDownEvent && e.logicalKey == LogicalKeyboardKey.arrowRight) {
                    setState(() {
                      _group = g.key;
                      _showGroups = false;
                    });
                    return KeyEventResult.handled;
                  }
                  return KeyEventResult.ignored;
                },
                child: tile,
              );
            },
          ),
        ),
      ]),
    );
  }

  // 中栏：频道
  Widget _channelColumn() {
    final list = _visible;
    final groupName = _group == _all
        ? tr('全部', 'All')
        : _group == _fav
            ? tr('收藏', 'Favorites')
            : _genres.firstWhere((g) => g.id == _group, orElse: () => Genre(id: _group, title: '')).title;
    return Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(8, 6, 4, 6),
        child: Row(children: [
          FilledButton.tonalIcon(
            onPressed: _backToGroups,
            icon: const Icon(Icons.chevron_left, size: 18),
            label: Text(tr('分组', 'Groups')),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(groupName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
          ),
          IconButton(
            tooltip: _searching ? tr('关闭搜索', 'Close search') : tr('搜索频道', 'Search channels'),
            icon: Icon(_searching ? Icons.close : Icons.search, size: 20),
            onPressed: () => setState(() {
              _searching = !_searching;
              if (!_searching) _search.clear();
            }),
          ),
        ]),
      ),
      if (_searching)
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 0, 8, 6),
          child: TextField(
            controller: _search,
            autofocus: true,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              hintText: tr('搜索频道名或频道号', 'Search by name or number'),
              prefixIcon: const Icon(Icons.search, size: 20),
              isDense: true,
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
            ),
          ),
        ),
      const Divider(height: 1),
      Expanded(
        child: list.isEmpty
            ? Center(child: Text(_group == _fav ? tr('还没有收藏的频道', 'No favorite channels yet') : tr('没有找到频道', 'No channels found')))
            : ListenableBuilder(
                listenable: _live,
                builder: (context, _) => ListView.builder(
                  itemCount: list.length,
                  itemBuilder: (context, i) {
                    final c = list[i];
                    final playing = _live.current?.id == c.id;
                    final fav = _favorites.contains(c.id);
                    final focusHere = playing || (i == 0 && list.every((x) => x.id != _live.current?.id));
                    return Focus(
                      canRequestFocus: false,
                      skipTraversal: true,
                      onKeyEvent: (node, e) {
                        // 遥控器左键回到分组列表。
                        if (e is KeyDownEvent && e.logicalKey == LogicalKeyboardKey.arrowLeft && !_searching) {
                          _backToGroups();
                          return KeyEventResult.handled;
                        }
                        return KeyEventResult.ignored;
                      },
                      child: ListTile(
                      dense: true,
                      autofocus: focusHere && !_searching,
                      onLongPress: () => _toggleFavorite(c),
                      selected: playing,
                      selectedTileColor:
                          Theme.of(context).colorScheme.primary.withValues(alpha: 0.18),
                      onTap: () => _select(c),
                      leading: Row(mainAxisSize: MainAxisSize.min, children: [
                        SizedBox(
                          width: 40,
                          child: Text(c.number.toString().padLeft(4, '0'),
                              style: const TextStyle(fontSize: 12, color: _muted)),
                        ),
                        const SizedBox(width: 6),
                        _Logo(url: c.logo, name: c.name),
                      ]),
                      title: Text(c.name, maxLines: 1, overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w600)),
                      trailing: IconButton(
                        tooltip: fav ? tr('取消收藏', 'Remove favorite') : tr('收藏', 'Add to favorites'),
                        icon: Icon(fav ? Icons.star : Icons.star_border,
                            size: 20, color: fav ? const Color(0xFFF59E0B) : null),
                        onPressed: () => _toggleFavorite(c),
                      ),
                    ));
                  },
                ),
              ),
      ),
    ]);
  }

  // 右栏：播放窗口 + 节目单
  Widget _playerColumn() {
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      AspectRatio(
        aspectRatio: 16 / 9,
        child: GestureDetector(
          onTap: _openFullscreen,
          child: Stack(fit: StackFit.expand, children: [
            PlayerView(live: _live),
            Positioned(
              right: 4,
              bottom: 4,
              child: IconButton(
                tooltip: tr('全屏', 'Fullscreen'),
                color: Colors.white,
                icon: const Icon(Icons.fullscreen),
                onPressed: _openFullscreen,
              ),
            ),
          ]),
        ),
      ),
      ListenableBuilder(
        listenable: _live,
        builder: (context, _) {
          final c = _live.current;
          return Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
            child: Text(c == null ? tr('还没有播放', 'Nothing playing') : c.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
          );
        },
      ),
      Expanded(child: _epgView()),
    ]);
  }

  Widget _epgView() {
    if (_live.current == null) return const SizedBox.shrink();
    if (_epgLoading) {
      return const Center(child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)));
    }
    if (_epg.isEmpty) {
      return Padding(
        padding: const EdgeInsets.all(12),
        child: Text(tr('这个频道没有节目单', 'No program guide for this channel'), style: const TextStyle(color: _muted)),
      );
    }
    final now = DateTime.now();
    return ListView.builder(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      itemCount: _epg.length,
      itemBuilder: (context, i) {
        final e = _epg[i];
        final current = e.isNow(now);
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              SizedBox(
                width: 96,
                child: Text('${e.startText}–${e.endText}',
                    style: TextStyle(
                        fontSize: 12,
                        color: current ? Theme.of(context).colorScheme.primary : _muted)),
              ),
              Expanded(
                child: Text(e.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontWeight: current ? FontWeight.w700 : FontWeight.w400)),
              ),
            ]),
            if (current && e.description != null)
              Padding(
                padding: const EdgeInsets.only(left: 96, top: 2),
                child: Text(e.description!,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 12, color: _muted)),
              ),
          ]),
        );
      },
    );
  }

  @override
  void dispose() {
    _digitTimer?.cancel();
    _search.dispose();
    _live.dispose();
    widget.client.close();
    super.dispose();
  }
}

class _Logo extends StatelessWidget {
  const _Logo({required this.url, required this.name});

  final String? url;
  final String name;

  @override
  Widget build(BuildContext context) {
    final fallback = Container(
      width: 36,
      height: 36,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: const Color(0xFF222936), borderRadius: BorderRadius.circular(6)),
      child: Text(name.characters.take(2).toString(),
          style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold)),
    );
    if (url == null) return fallback;
    return ClipRRect(
      borderRadius: BorderRadius.circular(6),
      child: Image.network(url!, width: 36, height: 36, fit: BoxFit.contain,
          errorBuilder: (_, __, ___) => fallback),
    );
  }
}
