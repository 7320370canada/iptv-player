import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';

import '../diag/stream_diag.dart';

import '../app_config.dart';
import '../l10n.dart';
import '../player/vod_player.dart';
import '../portal/stalker_client.dart';
import '../widgets/tv_focus.dart';

const _panel = Color(0xFF151A21);
const _muted = Color(0xFF9AA4B2);

/// 点播：左边分类，右边海报。电影和剧集是两个入口，各有自己的分类。
class VodScreen extends StatefulWidget {
  const VodScreen({super.key, required this.client, this.series = false});

  final PortalClient client;
  final bool series;

  @override
  State<VodScreen> createState() => _VodScreenState();
}

class _VodScreenState extends State<VodScreen> {
  late final bool _series = widget.series;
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
  int _emptyPages = 0;
  bool _mixed = false;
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
      _emptyPages = 0;
      _mixed = false;
    });
    _more();
  }

  Future<void> _more() async {
    final cat = _cat;
    if (cat == null || _loadingItems || !_hasMore) return;
    final req = ++_req;
    setState(() => _loadingItems = true);
    try {
      final page = await widget.client.getVodItems(cat, series: _series, page: _page + 1, mixed: _mixed);
      if (!mounted || req != _req) return;
      final seen = _items.map((e) => e.id).toSet();
      setState(() {
        _page++;
        _items.addAll(page.items.where((i) => seen.add(i.id)));
        _hasMore = page.hasMore;
        _loadingItems = false;
      });
      // 剧集混在点播里时，有的页筛完是空的，接着往后翻，最多连翻 10 页。
      if (page.items.isEmpty && _items.isEmpty && (!_hasMore || _emptyPages >= 4) && !_mixed) {
        // 筛完整个分类都是空的：这个门户把电影和剧混在一起，干脆整个分类都显示。
        setState(() {
          _mixed = true;
          _page = 0;
          _hasMore = true;
          _emptyPages = 0;
        });
        _more();
      } else if (page.items.isEmpty && _hasMore) {
        _emptyPages++;
        if (_emptyPages < 10) {
          _more();
        } else {
          setState(() => _hasMore = false);
        }
      } else {
        _emptyPages = 0;
      }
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

  Future<void> _sendReport() async {
    final cat = _cats.where((c) => c.id == _cat).map((c) => c.title).firstOrNull ?? _cat ?? '';
    final text = await playbackReport(
        '${_series ? '剧集' : '电影'}分类「$cat」没有内容${_mixed ? '（已改为显示整个分类）' : ''}', widget.client.log);
    await Clipboard.setData(ClipboardData(text: text));
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(tr('报告已复制，邮件里没有内容时长按粘贴即可', 'Report copied. If the email is empty, long-press and paste.'))));
    }
    await Share.share(text, subject: 'IPTV 诊断报告');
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
          Text(_series ? tr('剧集', 'TV series') : tr('电影', 'Movies'), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
        ]),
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
                      ? Center(child: Text(_series ? tr('没有剧集', 'No series') : tr('没有电影', 'No movies'), style: const TextStyle(color: _muted)))
                      : ListView.builder(
                          itemCount: _cats.length,
                          itemBuilder: (context, i) {
                            final c = _cats[i];
                            if (isTvApp) {
                              // 电视上焦点停在哪个分类，右边就换成这个分类；焦点所在的分类蓝底显示。
                              return TvFocusTile(
                                autofocus: i == 0,
                                selected: c.id == _cat,
                                title: c.title,
                                titleMaxLines: 2,
                                onFocusChange: (has) { if (has) _pick(c.id); },
                                onTap: () {
                                  _pick(c.id);
                                  FocusScope.of(context).focusInDirection(TraversalDirection.right);
                                },
                              );
                            }
                            return ListTile(
                              dense: true,
                              selected: c.id == _cat,
                              selectedTileColor: Theme.of(context).colorScheme.primary.withValues(alpha: 0.18),
                              title: Text(c.title, maxLines: 2, overflow: TextOverflow.ellipsis),
                              onTap: () => _pick(c.id),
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
                    : Column(mainAxisSize: MainAxisSize.min, children: [
                        Text(_itemError ?? tr('这个分类里没有内容', 'Nothing in this category'),
                            textAlign: TextAlign.center, style: const TextStyle(color: _muted)),
                        const SizedBox(height: 12),
                        OutlinedButton.icon(
                          onPressed: _sendReport,
                          icon: const Icon(Icons.send, size: 18),
                          label: Text(tr('发送诊断报告', 'Send report')),
                        ),
                      ]),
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
  List<VodEpisode> _episodes = [];
  bool _loadingEps = false;
  int _epReq = 0;

  Future<void> _pickSeason(int i) async {
    final req = ++_epReq;
    setState(() {
      _season = i;
      _episodes = _seasons[i].episodes;
      _loadingEps = _episodes.isEmpty;
    });
    if (_episodes.isNotEmpty) return;
    try {
      final eps = await widget.client.getEpisodes(widget.series, _seasons[i]);
      if (!mounted || req != _epReq) return;
      setState(() {
        _episodes = eps;
        _loadingEps = false;
      });
    } on PortalException {
      if (!mounted || req != _epReq) return;
      setState(() => _loadingEps = false);
    }
  }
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
      if (s.isNotEmpty) _pickSeason(0);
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
                                  onSelected: (_) => _pickSeason(i),
                                ),
                              ),
                          ],
                        ),
                      ),
                      const Divider(height: 1),
                      Expanded(
                        child: _loadingEps
                            ? const Center(child: CircularProgressIndicator())
                            : ListView.builder(
                          itemCount: _episodes.length,
                          itemBuilder: (context, i) {
                            final e = _episodes[i];
                            void open() => Navigator.of(context).push(MaterialPageRoute(
                                  builder: (_) => VodPlayerScreen(client: widget.client, item: s, episode: e),
                                ));
                            if (isTvApp) {
                              return TvFocusTile(
                                autofocus: i == 0,
                                leading: const Icon(Icons.play_circle_outline),
                                title: e.title,
                                onTap: open,
                              );
                            }
                            return ListTile(
                              leading: const Icon(Icons.play_circle_outline),
                              title: Text(e.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                              onTap: open,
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
