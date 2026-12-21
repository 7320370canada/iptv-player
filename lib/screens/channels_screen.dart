import 'package:flutter/material.dart';

import '../accounts/account_store.dart';
import '../portal/stalker_client.dart';
import '../player/player_screen.dart';
import 'account_screen.dart';

const String _all = '__all__';
const String _fav = '__fav__';

/// 第二阶段：频道分类、频道列表、搜索、收藏。
class ChannelsScreen extends StatefulWidget {
  const ChannelsScreen({
    super.key,
    required this.client,
    required this.account,
    required this.info,
    required this.store,
  });

  final StalkerClient client;
  final PortalAccount account;
  final PortalAccountInfo info;
  final AccountStore store;

  @override
  State<ChannelsScreen> createState() => _ChannelsScreenState();
}

class _ChannelsScreenState extends State<ChannelsScreen> {
  final _search = TextEditingController();
  List<Genre> _genres = [];
  List<Channel> _channels = [];
  Set<String> _favorites = {};
  String _genre = _all;
  bool _loading = true;
  String? _error;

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
      if (!mounted) return;
      setState(() {
        _favorites = favorites;
        _genres = genres.where((g) => channels.any((c) => c.genreId == g.id)).toList();
        _channels = channels;
        _loading = false;
        if (channels.isEmpty) _error = '门户没有返回任何频道。';
      });
    } on PortalException catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e.message;
      });
    }
  }

  Future<void> _toggleFavorite(Channel c) async {
    setState(() {
      if (!_favorites.remove(c.id)) _favorites.add(c.id);
    });
    await widget.store.setFavorites(widget.account, _favorites);
  }

  List<Channel> get _visible {
    Iterable<Channel> list = _channels;
    if (_genre == _fav) {
      list = list.where((c) => _favorites.contains(c.id));
    } else if (_genre != _all) {
      list = list.where((c) => c.genreId == _genre);
    }
    return searchChannels(list.toList(), _search.text);
  }

  void _play(List<Channel> list, int index) {
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => PlayerScreen(client: widget.client, channels: list, initialIndex: index),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.account.name),
        actions: [
          IconButton(
            tooltip: '账号信息',
            icon: const Icon(Icons.person_outline),
            onPressed: () => Navigator.of(context).push(MaterialPageRoute(
              builder: (_) => AccountScreen(account: widget.account, info: widget.info),
            )),
          ),
          IconButton(
            tooltip: '刷新频道',
            icon: const Icon(Icons.refresh),
            onPressed: _loading ? null : _load,
          ),
        ],
      ),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
          child: TextField(
            controller: _search,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              hintText: '搜索频道名或频道号',
              prefixIcon: const Icon(Icons.search),
              isDense: true,
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
            ),
          ),
        ),
        SizedBox(
          height: 44,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            children: [
              _chip(_all, '全部'),
              _chip(_fav, '收藏'),
              for (final g in _genres) _chip(g.id, g.title),
            ],
          ),
        ),
        const SizedBox(height: 4),
        Expanded(child: _body(theme)),
      ]),
    );
  }

  Widget _chip(String id, String label) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: ChoiceChip(
          label: Text(label),
          selected: _genre == id,
          onSelected: (_) => setState(() => _genre = id),
        ),
      );

  Widget _body(ThemeData theme) {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text(_error!, textAlign: TextAlign.center),
            const SizedBox(height: 12),
            OutlinedButton(onPressed: _load, child: const Text('重试')),
          ]),
        ),
      );
    }
    final list = _visible;
    if (list.isEmpty) {
      return Center(
        child: Text(_genre == _fav ? '还没有收藏的频道' : '没有找到频道'),
      );
    }
    return ListView.builder(
      itemCount: list.length,
      itemBuilder: (context, i) {
        final c = list[i];
        final fav = _favorites.contains(c.id);
        return ListTile(
          onTap: () => _play(list, i),
          leading: Row(mainAxisSize: MainAxisSize.min, children: [
            SizedBox(
              width: 36,
              child: Text('${c.number}',
                  textAlign: TextAlign.right, style: theme.textTheme.bodySmall),
            ),
            const SizedBox(width: 12),
            _Logo(url: c.logo, name: c.name),
          ]),
          title: Text(c.name, maxLines: 1, overflow: TextOverflow.ellipsis),
          trailing: IconButton(
            tooltip: fav ? '取消收藏' : '收藏',
            icon: Icon(fav ? Icons.star : Icons.star_border,
                color: fav ? const Color(0xFFF59E0B) : null),
            onPressed: () => _toggleFavorite(c),
          ),
        );
      },
    );
  }

  @override
  void dispose() {
    _search.dispose();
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
      width: 44,
      height: 44,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: const Color(0xFF222936),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        name.characters.take(2).toString(),
        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
      ),
    );
    if (url == null) return fallback;
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: Image.network(
        url!,
        width: 44,
        height: 44,
        fit: BoxFit.contain,
        errorBuilder: (_, __, ___) => fallback,
      ),
    );
  }
}
