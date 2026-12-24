import 'package:flutter/material.dart';

import '../accounts/account_store.dart';
import '../player/live_player.dart';
import '../player/player_view.dart';
import '../portal/stalker_client.dart';
import '../portal/channel_data.dart';
import 'account_screen.dart';
import 'vod_screen.dart';
import 'login_screen.dart';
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
  bool _refreshing = false;
  Map<String, int> _counts = {};
  String? _error;

  List<EpgItem> _epg = [];
  bool _epgLoading = false;
  int _epgRequest = 0;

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

  /// 返回键：先关搜索，再回到分组列表，最后打开登录页。
  void _onBack() {
    if (_searching) {
      setState(() {
        _searching = false;
        _search.clear();
      });
    } else if (!_showGroups) {
      setState(() => _showGroups = true);
    } else {
      _goLogin();
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _onBack();
      },
      child: _scaffold(),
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
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                        // 先显示的是上次存的列表时，顶部一条细进度条表示正在后台更新。
                        if (_refreshing) const LinearProgressIndicator(minHeight: 2),
                        Expanded(child: _showGroups ? _groupColumn() : _channelColumn()),
                      ]),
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
              tooltip: tr('电影', 'Movies'),
              icon: const Icon(Icons.movie_outlined, size: 20),
              onPressed: () => _openVod(series: false),
            ),
            IconButton(
              tooltip: tr('剧集', 'TV series'),
              icon: const Icon(Icons.video_library_outlined, size: 20),
              onPressed: () => _openVod(series: true),
            ),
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
              onPressed: _goLogin,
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
              return ListTile(
                dense: true,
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
            onPressed: () => setState(() {
              _showGroups = true;
              _searching = false;
              _search.clear();
            }),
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
                    return ListTile(
                      dense: true,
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
                    );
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
