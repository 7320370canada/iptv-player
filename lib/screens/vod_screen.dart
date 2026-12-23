import 'package:flutter/material.dart';

import '../app_config.dart';
import '../l10n.dart';
import '../player/vod_player.dart';
import '../portal/stalker_client.dart';

const _panel = Color(0xFF151A21);
const _muted = Color(0xFF9AA4B2);

/// 点播：左边分类，右边影片海报。Xtream 还有“电影 / 剧集”切换。
class VodScreen extends StatefulWidget {
  const VodScreen({super.key, required this.client});

  final PortalClient client;

  @override
  State<VodScreen> createState() => _VodScreenState();
}

class _VodScreenState extends State<VodScreen> {
  bool _series = false;
  List<VodCategory> _cats = [];
  String? _cat;
  bool _loadingCats = true;
  String? _catError;

  final List<VodItem> _items = [];
  bool _loadingItems = false;
  bool _hasMore = false;
  int _page = 0;
  String? _itemError;
  int _req = 0;
  final _search = TextEditingController();

  @override
  void initState() {
    super.initState();
    _loadCats();
  }

  Future<void> _loadCats() async {
    setState(() {
      _loadingCats = true;
      _catError = null;
      _cats = [];
      _items.clear();
    });
    try {
      final cats = await widget.client.getVodCategories(series: _series);
      if (!mounted) return;
      setState(() {
        _cats = cats;
        _loadingCats = false;
      });
      if (cats.isNotEmpty) _pick(cats.first.id);
    } on PortalException catch (e) {
      if (!mounted) return;
      setState(() {
        _loadingCats = false;
        _catError = e.message;
      });
    }
  }

  void _pick(String id) {
    if (_cat == id && _items.isNotEmpty) return;
    setState(() {
      _cat = id;
      _items.clear();
      _page = 0;
      _hasMore = true;
      _itemError = null;
      _search.clear();
    });
    _more();
  }

  Future<void> _more() async {
    final cat = _cat;
    if (cat == null || _loadingItems || !_hasMore) return;
    final req = ++_req;
    setState(() => _loadingItems = true);
    try {
      final page = await widget.client.getVodItems(cat, series: _series, page: _page + 1);
      if (!mounted || req != _req) return;
      final seen = _items.map((e) => e.id).toSet();
      setState(() {
        _page++;
        _items.addAll(page.items.where((i) => seen.add(i.id)));
        _hasMore = page.hasMore && page.items.isNotEmpty;
        _loadingItems = false;
      });
    } on PortalException catch (e) {
      if (!mounted || req != _req) return;
      setState(() {
        _loadingItems = false;
        _hasMore = false;
        _itemError = e.message;
      });
    }
  }

  List<VodItem> get _visible {
    final q = _search.text.trim().toLowerCase();
    if (q.isEmpty) return _items;
    return _items.where((i) => i.name.toLowerCase().contains(q)).toList();
  }

  void _open(VodItem item) {
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => item.isSeries
          ? SeriesScreen(client: widget.client, series: item)
          : VodPlayerScreen(client: widget.client, item: item),
    ));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SizedBox(width: MediaQuery.sizeOf(context).width * 0.26, child: _catColumn()),
          const VerticalDivider(width: 1),
          Expanded(child: _itemColumn()),
        ]),
      ),
    );
  }

  Widget _catColumn() {
    return Container(
      color: _panel,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          IconButton(
            tooltip: tr('回到直播', 'Back to live TV'),
            icon: const Icon(Icons.arrow_back),
            onPressed: () => Navigator.of(context).pop(),
          ),
          Text(tr('点播', 'Movies & series'), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
        ]),
        if (widget.client.hasSeparateSeries)
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 0, 8, 6),
            child: SegmentedButton<bool>(
              showSelectedIcon: false,
              segments: [
                ButtonSegment(value: false, label: Text(tr('电影', 'Movies'))),
                ButtonSegment(value: true, label: Text(tr('剧集', 'Series'))),
              ],
              selected: {_series},
              onSelectionChanged: (s) {
                setState(() {
                  _series = s.first;
                  _cat = null;
                });
                _loadCats();
              },
            ),
          ),
        const Divider(height: 1),
        Expanded(
          child: _loadingCats
              ? const Center(child: CircularProgressIndicator())
              : _catError != null
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Column(mainAxisSize: MainAxisSize.min, children: [
                          Text(_catError!, textAlign: TextAlign.center),
                          TextButton(onPressed: _loadCats, child: Text(tr('重试', 'Retry'))),
                        ]),
                      ),
                    )
                  : _cats.isEmpty
                      ? Center(child: Text(tr('没有点播内容', 'No movies or series'), style: const TextStyle(color: _muted)))
                      : ListView.builder(
                          itemCount: _cats.length,
                          itemBuilder: (context, i) {
                            final c = _cats[i];
                            return ListTile(
                              dense: true,
                              autofocus: isTvApp && i == 0,
                              selected: c.id == _cat,
                              selectedTileColor: Theme.of(context).colorScheme.primary.withValues(alpha: 0.18),
                              title: Text(c.title, maxLines: 2, overflow: TextOverflow.ellipsis),
                              // 电视上焦点停在哪个分类，右边就换成这个分类。
                              onFocusChange: isTvApp ? (has) { if (has) _pick(c.id); } : null,
                              onTap: () {
                                _pick(c.id);
                                if (isTvApp) FocusScope.of(context).focusInDirection(TraversalDirection.right);
                              },
                            );
                          },
                        ),
        ),
      ]),
    );
  }

  Widget _itemColumn() {
    final list = _visible;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (!isTvApp)
        Padding(
          padding: const EdgeInsets.fromLTRB(10, 8, 10, 4),
          child: TextField(
            controller: _search,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              isDense: true,
              prefixIcon: const Icon(Icons.search, size: 20),
              hintText: tr('在这个分类里搜索', 'Search this category'),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
            ),
          ),
        ),
      Expanded(
        child: list.isEmpty
            ? Center(
                child: _loadingItems
                    ? const CircularProgressIndicator()
                    : Text(_itemError ?? tr('这个分类里没有内容', 'Nothing in this category'),
                        style: const TextStyle(color: _muted)),
              )
            : NotificationListener<ScrollNotification>(
                onNotification: (n) {
                  if (n.metrics.pixels > n.metrics.maxScrollExtent - 400) _more();
                  return false;
                },
                child: GridView.builder(
                  padding: const EdgeInsets.all(10),
                  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 130,
                    childAspectRatio: 0.56,
                    crossAxisSpacing: 10,
                    mainAxisSpacing: 10,
                  ),
                  itemCount: list.length + (_loadingItems ? 1 : 0),
                  itemBuilder: (context, i) {
                    if (i >= list.length) return const Center(child: CircularProgressIndicator());
                    // 遥控器往下翻到底时接着加载下一页。
                    if (i >= list.length - 6) WidgetsBinding.instance.addPostFrameCallback((_) => _more());
                    return _PosterCard(item: list[i], onTap: () => _open(list[i]));
                  },
                ),
              ),
      ),
    ]);
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }
}

class _PosterCard extends StatelessWidget {
  const _PosterCard({required this.item, required this.onTap});

  final VodItem item;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    return Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(8),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        focusColor: accent.withValues(alpha: 0.45),
        child: Padding(
          padding: const EdgeInsets.all(3),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Expanded(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: item.poster == null
                    ? _placeholder()
                    : Image.network(item.poster!, fit: BoxFit.cover, errorBuilder: (_, __, ___) => _placeholder()),
              ),
            ),
            const SizedBox(height: 4),
            Text(item.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12)),
            if (item.year != null || item.rating != null)
              Text([if (item.year != null) item.year!, if (item.rating != null) '★ ${item.rating}'].join('  '),
                  maxLines: 1, style: const TextStyle(fontSize: 11, color: _muted)),
          ]),
        ),
      ),
    );
  }

  Widget _placeholder() => Container(
        color: const Color(0xFF222832),
        alignment: Alignment.center,
        child: Icon(item.isSeries ? Icons.tv : Icons.movie, color: _muted, size: 36),
      );
}

/// 一部剧：左边海报和简介，右边选季、选集。
class SeriesScreen extends StatefulWidget {
  const SeriesScreen({super.key, required this.client, required this.series});

  final PortalClient client;
  final VodItem series;

  @override
  State<SeriesScreen> createState() => _SeriesScreenState();
}

class _SeriesScreenState extends State<SeriesScreen> {
  List<VodSeason> _seasons = [];
  int _season = 0;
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
      final s = await widget.client.getSeasons(widget.series);
      if (!mounted) return;
      setState(() {
        _seasons = s;
        _loading = false;
      });
    } on PortalException catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e.message;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.series;
    return Scaffold(
      appBar: AppBar(title: Text(s.name, maxLines: 1, overflow: TextOverflow.ellipsis)),
      body: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SizedBox(
          width: MediaQuery.sizeOf(context).width * 0.28,
          child: ListView(padding: const EdgeInsets.all(12), children: [
            if (s.poster != null)
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: Image.network(s.poster!, fit: BoxFit.cover, errorBuilder: (_, __, ___) => const SizedBox()),
              ),
            if (s.plot != null) ...[
              const SizedBox(height: 8),
              Text(s.plot!, style: const TextStyle(fontSize: 12, color: _muted)),
            ],
          ]),
        ),
        const VerticalDivider(width: 1),
        Expanded(
          child: _loading
              ? const Center(child: CircularProgressIndicator())
              : _error != null || _seasons.isEmpty
                  ? Center(
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                        Text(_error ?? tr('没有找到剧集', 'No episodes found'), textAlign: TextAlign.center),
                        TextButton(onPressed: _load, child: Text(tr('重试', 'Retry'))),
                      ]),
                    )
                  : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      SizedBox(
                        height: 52,
                        child: ListView(
                          scrollDirection: Axis.horizontal,
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                          children: [
                            for (var i = 0; i < _seasons.length; i++)
                              Padding(
                                padding: const EdgeInsets.only(right: 6),
                                child: ChoiceChip(
                                  label: Text(_seasons[i].title),
                                  selected: i == _season,
                                  onSelected: (_) => setState(() => _season = i),
                                ),
                              ),
                          ],
                        ),
                      ),
                      const Divider(height: 1),
                      Expanded(
                        child: ListView.builder(
                          itemCount: _seasons[_season].episodes.length,
                          itemBuilder: (context, i) {
                            final e = _seasons[_season].episodes[i];
                            return ListTile(
                              autofocus: isTvApp && i == 0,
                              leading: const Icon(Icons.play_circle_outline),
                              title: Text(e.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                              onTap: () => Navigator.of(context).push(MaterialPageRoute(
                                builder: (_) => VodPlayerScreen(client: widget.client, item: s, episode: e),
                              )),
                            );
                          },
                        ),
                      ),
                    ]),
        ),
      ]),
    );
  }
}
