import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../accounts/account_store.dart';
import '../player/live_player.dart';
import '../player/player_view.dart';
import '../portal/stalker_client.dart';
import '../portal/channel_data.dart';
import 'account_screen.dart';
import 'vod_screen.dart';
import 'login_screen.dart';
import '../widgets/tv_focus.dart';
import '../l10n.dart';

const String _all = '__all__';
const String _fav = '__fav__';

/// 电视盒子版主界面（遥控器操作）：右半边是播放窗口和节目单；
/// 左半边最上面是菜单栏，下面整块是频道列表。在频道列表按左键弹出分组列表。
class TvHomeScreen extends StatefulWidget {
  const TvHomeScreen({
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
  State<TvHomeScreen> createState() => _TvHomeScreenState();
}

class _TvHomeScreenState extends State<TvHomeScreen> {
  late final LivePlayer _live = LivePlayer(widget.client);
  final _search = TextEditingController();

  List<Genre> _genres = [];
  List<Channel> _channels = [];
  Set<String> _favorites = {};
  String _group = _all;
  bool _searching = false;
  bool _loading = true;
  bool _refreshing = false;
  Map<String, int> _counts = {};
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
    _favorites = await widget.store.favorites(widget.account);
    // 先显示上次存在本机的频道列表，马上能看；新列表在后台下载好再换上。
    final cached = await ChannelCache.load(widget.account);
    if (!mounted) return;
    if (cached != null) {
      setState(() {
        _apply(cached);
        _loading = false;
        _refreshing = true;
      });
    }
    try {
      final fresh = await fetchChannelData(widget.client);
      if (!mounted) return;
      setState(() {
        _loading = false;
        _refreshing = false;
        if (fresh.channels.isEmpty) {
          if (cached == null) _error = tr('门户没有返回任何频道。', 'The portal returned no channels.');
        } else {
          _apply(fresh);
        }
      });
      if (fresh.channels.isNotEmpty) await ChannelCache.save(widget.account, fresh);
    } on PortalException catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _refreshing = false;
        if (cached == null) _error = e.message;
      });
      if (cached != null) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(tr('频道列表没更新成功，显示的是上次的列表：${e.message}',
                'Couldn\'t refresh the channel list, showing the saved one: ${e.message}'))));
      }
    }
  }

  void _apply(ChannelData d) {
    _genres = d.genres;
    _channels = d.channels;
    _counts = countByGenre(d.channels);
    if (_group != _all && _group != _fav && !_genres.any((g) => g.id == _group)) _group = _all;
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
    return _counts[group] ?? 0;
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

  /// 打开点播。进去时先停下直播，回来再接着播。
  Future<void> _openVod({required bool series}) async {
    final wasPlaying = _live.current != null;
    await _live.player.pause();
    if (!mounted) return;
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => VodScreen(client: widget.client, series: series)));
    if (mounted && wasPlaying) _live.retry();
  }

  Future<void> _toggleFavorite(Channel c) async {
    setState(() {
      if (!_favorites.remove(c.id)) _favorites.add(c.id);
    });
    await widget.store.setFavorites(widget.account, _favorites);
  }

  void _closeSearch() => setState(() {
        _searching = false;
        _search.clear();
      });

  void _stepChannel(int delta) {
    final list = _visible;
    if (list.isEmpty) return;
    final i = list.indexWhere((c) => c.id == _live.current?.id);
    _select(list[((i < 0 ? 0 : i) + delta + list.length) % list.length]);
  }

  static final _digitKeys = {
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

  /// 返回键和“切换账号”：打开登录页盖在主界面上面。在登录页按返回键回到这里，不用重新加载。
  Future<void> _goLogin() async {
    final wasPlaying = _live.current != null;
    await _live.player.pause();
    if (!mounted) return;
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => LoginScreen(store: widget.store, returnable: true),
    ));
    // 在登录页登录了别的账号时，这个主界面已经被换掉，不再恢复播放。
    if (mounted && (ModalRoute.of(context)?.isActive ?? false) && wasPlaying) _live.retry();
  }

  void _onBack() {
    if (_showGroups) {
      _closeGroups();
    } else if (_searching) {
      _closeSearch();
      _focusChannels();
    } else {
      _goLogin();
    }
  }

  // 分组列表：在频道列表按左键弹出，选好分组按 OK 回到频道列表。
  final _groupScroll = ScrollController();
  final _channelScroll = ScrollController();
  final _groupTarget = FocusNode();
  final _channelTarget = FocusNode();
  int _channelTargetIndex = 0;
  bool _showGroups = false;
  static const double _groupRow = 48;
  static const double _channelRow = 56;

  List<MapEntry<String, String>> get _groupEntries => [
        MapEntry(_all, tr('全部', 'All')),
        MapEntry(_fav, tr('收藏', 'Favorites')),
        for (final g in _genres) MapEntry(g.id, g.title),
      ];

  String get _groupName => _group == _all
      ? tr('全部', 'All')
      : _group == _fav
          ? tr('收藏', 'Favorites')
          : _genres.firstWhere((g) => g.id == _group, orElse: () => Genre(id: _group, title: '')).title;

  void _openGroups() {
    final i = _groupEntries.indexWhere((g) => g.key == _group);
    setState(() => _showGroups = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_groupScroll.hasClients) {
        _groupScroll.jumpTo((i < 0 ? 0.0 : i * _groupRow - _groupRow * 3)
            .clamp(0.0, _groupScroll.position.maxScrollExtent));
      }
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _groupTarget.requestFocus();
      });
    });
  }

  void _closeGroups({String? pick}) {
    final changed = pick != null && pick != _group;
    setState(() {
      _showGroups = false;
      if (changed) {
        _group = pick;
        _search.clear();
        _searching = false;
      }
    });
    _focusChannels(top: changed);
  }

  /// 焦点放回频道列表：换了分组就从第一个频道开始，否则回到正在播放的频道。
  void _focusChannels({bool top = false}) {
    final list = _visible;
    var i = top ? 0 : list.indexWhere((c) => c.id == _live.current?.id);
    if (i < 0) i = 0;
    setState(() => _channelTargetIndex = i);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_channelScroll.hasClients) {
        _channelScroll.jumpTo((i * _channelRow - _channelRow * 3)
            .clamp(0.0, _channelScroll.position.maxScrollExtent));
      }
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && list.isNotEmpty) _channelTarget.requestFocus();
      });
    });
  }

  Future<void> _toggleFavoriteWithNote(Channel c) async {
    final adding = !_favorites.contains(c.id);
    await _toggleFavorite(c);
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        duration: const Duration(seconds: 2),
        content: Text(adding
            ? tr('已收藏：${c.name}', 'Added to favorites: ${c.name}')
            : tr('已取消收藏：${c.name}', 'Removed from favorites: ${c.name}')),
      ));
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      // 返回键：先关分组列表或搜索，再打开登录页（主界面留着，回来不用重新加载）。
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _onBack();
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
            : Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Expanded(
                  child: Container(
                    color: _panel,
                    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      _menuBar(),
                      // 先显示的是上次存的列表时，顶部一条细进度条表示正在后台更新。
                      _refreshing ? const LinearProgressIndicator(minHeight: 2) : const Divider(height: 1),
                      Expanded(
                        child: _error != null
                            ? _errorView()
                            : Stack(children: [
                                Positioned.fill(child: _channelColumn()),
                                if (_showGroups) Positioned.fill(child: _groupPopup()),
                              ]),
                      ),
                    ]),
                  ),
                ),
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

  // 左半边最上面的菜单栏，一直显示。
  Widget _menuBar() {
    Widget item(IconData icon, String label, VoidCallback onPressed, {bool active = false}) => Expanded(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 2),
            child: TvMenuButton(icon: icon, label: label, onPressed: onPressed, active: active),
          ),
        );
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 4, 4, 4),
      child: Row(children: [
        item(Icons.movie_outlined, tr('电影', 'Movies'), () => _openVod(series: false)),
        item(Icons.video_library_outlined, tr('剧集', 'Series'), () => _openVod(series: true)),
        item(Icons.search, tr('搜索', 'Search'), () {
          if (_showGroups) setState(() => _showGroups = false);
          setState(() {
            _searching = !_searching;
            if (!_searching) _search.clear();
          });
          if (!_searching) _focusChannels();
        }, active: _searching),
        item(Icons.person_outline, tr('账号', 'Account'), () => Navigator.of(context).push(MaterialPageRoute(
              builder: (_) => AccountScreen(account: widget.account, info: widget.info, log: widget.client.log),
            ))),
        item(Icons.swap_horiz, tr('切换账号', 'Switch'), _goLogin),
      ]),
    );
  }

  // 弹出的分组列表，盖在频道列表上面。
  Widget _groupPopup() {
    final groups = _groupEntries;
    final current = groups.indexWhere((g) => g.key == _group);
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: (node, e) {
        if (e is! KeyDownEvent) return KeyEventResult.ignored;
        // 左右键不换分组，直接回到频道列表。
        if (e.logicalKey == LogicalKeyboardKey.arrowRight || e.logicalKey == LogicalKeyboardKey.arrowLeft) {
          _closeGroups();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: Material(
        color: _panel,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 8, 14, 8),
            child: Text(tr('选择分组', 'Choose a group'),
                style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
          ),
          const Divider(height: 1),
          Expanded(
            child: ListView.builder(
              controller: _groupScroll,
              itemExtent: _groupRow,
              itemCount: groups.length,
              itemBuilder: (context, i) {
                final g = groups[i];
                return TvFocusTile(
                  focusNode: i == (current < 0 ? 0 : current) ? _groupTarget : null,
                  selected: g.key == _group,
                  title: g.value,
                  trailing: Text('${_countIn(g.key)}', style: const TextStyle(fontSize: 12, color: _muted)),
                  onTap: () => _closeGroups(pick: g.key),
                );
              },
            ),
          ),
        ]),
      ),
    );
  }

  // 频道列表：占满左半边。按左键弹出分组列表。
  Widget _channelColumn() {
    final list = _visible;
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: (node, e) {
        if (e is KeyDownEvent && e.logicalKey == LogicalKeyboardKey.arrowLeft && !_showGroups) {
          // 搜索框里的左键留给光标移动。
          final primary = FocusManager.instance.primaryFocus;
          if (primary?.context?.findAncestorStateOfType<EditableTextState>() != null) {
            return KeyEventResult.ignored;
          }
          _openGroups();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
          child: Row(children: [
            Expanded(
              child: Text('${tr('分组', 'Group')}: $_groupName (${list.length})',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
            ),
            Text(tr('‹ 左键选分组  ☰ 收藏', '‹ Groups   ☰ Favorite'),
                style: const TextStyle(fontSize: 12, color: _muted)),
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
              ? Center(
                  child: Text(_group == _fav
                      ? tr('还没有收藏的频道。在频道上按菜单键 ☰ 收藏', 'No favorites yet. Press ☰ on a channel to add it.')
                      : tr('没有找到频道', 'No channels found'),
                      textAlign: TextAlign.center))
              : ListenableBuilder(
                  listenable: _live,
                  builder: (context, _) => ListView.builder(
                    controller: _channelScroll,
                    itemExtent: _channelRow,
                    itemCount: list.length,
                    itemBuilder: (context, i) {
                      final c = list[i];
                      final playing = _live.current?.id == c.id;
                      final fav = _favorites.contains(c.id);
                      return TvFocusTile(
                        focusNode: i == _channelTargetIndex ? _channelTarget : null,
                        autofocus: i == 0 && _live.current == null,
                        selected: playing,
                        bold: true,
                        onTap: () => _select(c),
                        // 遥控器菜单键（☰）收藏或取消收藏；触摸屏长按也可以。
                        onMenuKey: () => _toggleFavoriteWithNote(c),
                        onLongPress: () => _toggleFavoriteWithNote(c),
                        leading: Row(mainAxisSize: MainAxisSize.min, children: [
                          SizedBox(
                            width: 40,
                            child: Text(c.number.toString().padLeft(4, '0'),
                                style: const TextStyle(fontSize: 12, color: _muted)),
                          ),
                          const SizedBox(width: 6),
                          _Logo(url: c.logo, name: c.name),
                        ]),
                        title: c.name,
                        trailing: fav ? const Icon(Icons.star, size: 18, color: Color(0xFFF59E0B)) : null,
                      );
                    },
                  ),
                ),
        ),
      ]),
    );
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
    _groupScroll.dispose();
    _channelScroll.dispose();
    _groupTarget.dispose();
    _channelTarget.dispose();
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
