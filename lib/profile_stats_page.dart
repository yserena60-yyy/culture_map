// "My journey" page opened from the four numbers on the profile page:
// Stamps / Landmarks / Routes / Contributions, one tab each.
// The counting rules match _MePageState._loadStats in main.dart.

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'moderation.dart' show tr;
import 'my_drafts_page.dart';
import 'solitude_explorer_theme.dart';
import 'year_precision.dart';

class ProfileStatsPage extends StatefulWidget {
  /// 0 = stamps, 1 = landmarks, 2 = routes, 3 = contributions
  final int initialTab;

  const ProfileStatsPage({super.key, this.initialTab = 0});

  @override
  State<ProfileStatsPage> createState() => _ProfileStatsPageState();
}

class _StampSummary {
  final String id;
  final String name;
  final String? imageUrl;
  final bool isRoute;
  final DateTime firstVisit;
  final int stopsVisited;
  final int totalStops;
  _StampSummary({
    required this.id,
    required this.name,
    required this.imageUrl,
    required this.isRoute,
    required this.firstVisit,
    required this.stopsVisited,
    required this.totalStops,
  });
  bool get isComplete => totalStops > 0 && stopsVisited >= totalStops;
}

class _ProfileStatsPageState extends State<ProfileStatsPage> {
  bool _loading = true;
  String? _error;

  List<_StampSummary> _stamps = [];
  List<Map<String, dynamic>> _visits = []; // one per stamp stop, newest first
  List<Map<String, dynamic>> _comments = [];
  List<Map<String, dynamic>> _places = [];
  List<Map<String, dynamic>> _routes = [];
  List<Map<String, dynamic>> _photoCheckins = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  DateTime _date(dynamic v) =>
      DateTime.tryParse(v?.toString() ?? '')?.toLocal() ?? DateTime(2000);

  String _fmt(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  Future<void> _load() async {
    final client = Supabase.instance.client;
    final uid = client.auth.currentUser?.id;
    if (uid == null) {
      setState(() => _loading = false);
      return;
    }
    try {
      final checkins = List<Map<String, dynamic>>.from(await client
          .from('stamp_checkins')
          .select(
              'stamp_id, waypoint_index, photo_url, note, checked_in_at, stamps(name, image_url, type)')
          .eq('user_id', uid)
          .order('checked_in_at', ascending: false));

      final waypoints = List<Map<String, dynamic>>.from(await client
          .from('stamp_route_waypoints')
          .select('stamp_id, step_order, name'));
      final stopNames = <String, String>{};
      final stopsByStamp = <String, Set<int>>{};
      for (final w in waypoints) {
        final sid = w['stamp_id'].toString();
        final order = (w['step_order'] as num).toInt();
        stopNames['$sid:$order'] = w['name'] as String? ?? '';
        stopsByStamp.putIfAbsent(sid, () => <int>{}).add(order);
      }

      // Landmarks: one entry per distinct stop (latest visit kept).
      final seenStops = <String>{};
      final visits = <Map<String, dynamic>>[];
      for (final c in checkins) {
        final key = '${c['stamp_id']}:${c['waypoint_index'] ?? 0}';
        if (seenStops.add(key)) visits.add(c);
      }

      // Stamps: one entry per stamp.
      final byStamp = <String, List<Map<String, dynamic>>>{};
      for (final c in checkins) {
        byStamp.putIfAbsent(c['stamp_id'].toString(), () => []).add(c);
      }
      final stamps = byStamp.entries.map((e) {
        final info = e.value.first['stamps'] as Map<String, dynamic>? ?? {};
        final visited = e.value
            .map((c) => (c['waypoint_index'] as num?)?.toInt() ?? 0)
            .toSet();
        final allStops = stopsByStamp[e.key] ?? <int>{};
        final firstVisit = e.value
            .map((c) => _date(c['checked_in_at']))
            .reduce((a, b) => a.isBefore(b) ? a : b);
        return _StampSummary(
          id: e.key,
          name: info['name'] as String? ?? '',
          imageUrl: info['image_url'] as String?,
          isRoute: info['type'] == 'route',
          firstVisit: firstVisit,
          stopsVisited: allStops.isEmpty
              ? visited.length
              : visited.intersection(allStops).length,
          totalStops: allStops.length,
        );
      }).toList()
        ..sort((a, b) => b.firstVisit.compareTo(a.firstVisit));

      final comments = List<Map<String, dynamic>>.from(await client
          .from('comments')
          .select('id, place_name, content, rating, image_url, created_at')
          .eq('user_id', uid)
          .order('created_at', ascending: false));
      final places = List<Map<String, dynamic>>.from(await client
          .from('places')
          .select('id, name, category, year, year_precision, created_at')
          .eq('creator_id', uid)
          .isFilter('wikidata_entity_id', null)
          .order('created_at', ascending: false));
      final routes = List<Map<String, dynamic>>.from(await client
          .from('routes')
          .select('id, title, description, created_at, route_nodes(id)')
          .eq('creator_id', uid)
          .order('created_at', ascending: false));

      if (!mounted) return;
      setState(() {
        _stamps = stamps;
        _visits = visits
            .map((v) => {
                  ...v,
                  '_stop_name': stopNames[
                      '${v['stamp_id']}:${v['waypoint_index'] ?? 0}'],
                })
            .toList();
        _comments = comments;
        _places = places;
        _routes = routes;
        _photoCheckins = checkins
            .where((c) => (c['photo_url'] as String?)?.isNotEmpty ?? false)
            .toList();
        _loading = false;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = '$e';
          _loading = false;
        });
      }
    }
  }

  // ---------------------------------------------------------------- UI

  @override
  Widget build(BuildContext context) {
    final completedRoutes =
        _stamps.where((s) => s.isRoute && s.isComplete).length;
    final contributions = _comments.length +
        _places.length +
        _routes.length +
        _photoCheckins.length;

    return DefaultTabController(
      length: 4,
      initialIndex: widget.initialTab.clamp(0, 3),
      child: Scaffold(
        backgroundColor: SolitudeExplorerTheme.agedYellow,
        appBar: AppBar(
          backgroundColor: SolitudeExplorerTheme.agedYellow,
          elevation: 0,
          foregroundColor: SolitudeExplorerTheme.inkBlack,
          title: Text(tr(context, 'My Journey', '我的足迹'),
              style: GoogleFonts.crimsonText(
                  fontSize: 20, fontWeight: FontWeight.w700)),
          centerTitle: true,
          bottom: TabBar(
            labelColor: SolitudeExplorerTheme.burgundyRed,
            unselectedLabelColor: SolitudeExplorerTheme.fadedInk,
            indicatorColor: SolitudeExplorerTheme.burgundyRed,
            tabs: [
              Tab(text: '${tr(context, 'Stamps', '印章')} ${_loading ? '' : _stamps.length}'),
              Tab(text: '${tr(context, 'Landmarks', '地标')} ${_loading ? '' : _visits.length}'),
              Tab(text: '${tr(context, 'Routes', '路线')} ${_loading ? '' : completedRoutes}'),
              Tab(text: '${tr(context, 'Contrib.', '贡献')} ${_loading ? '' : contributions}'),
            ],
          ),
        ),
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : _error != null
                ? _message(tr(context, 'Could not load: $_error',
                    '加载失败：$_error'))
                : TabBarView(children: [
                    _stampsTab(),
                    _landmarksTab(),
                    _routesTab(),
                    _contribTab(),
                  ]),
      ),
    );
  }

  Widget _message(String text) => Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Text(text,
              textAlign: TextAlign.center,
              style: const TextStyle(
                  color: SolitudeExplorerTheme.fadedInk, height: 1.5)),
        ),
      );

  Widget _thumb(String? url, {IconData fallback = Icons.approval_rounded}) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: SizedBox(
        width: 52,
        height: 52,
        child: (url != null && url.isNotEmpty)
            ? Image.network(url,
                fit: BoxFit.cover,
                errorBuilder: (_, __, ___) => _fallbackIcon(fallback))
            : _fallbackIcon(fallback),
      ),
    );
  }

  Widget _fallbackIcon(IconData icon) => Container(
        color: SolitudeExplorerTheme.weatheredTan,
        child: Icon(icon, color: SolitudeExplorerTheme.burgundyRed),
      );

  Widget _card({required Widget child, VoidCallback? onTap}) => Card(
        color: SolitudeExplorerTheme.stainedPaper,
        elevation: 0,
        margin: const EdgeInsets.only(bottom: 10),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: const BorderSide(color: SolitudeExplorerTheme.stainedPaperEdge),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: onTap,
          child: Padding(padding: const EdgeInsets.all(10), child: child),
        ),
      );

  void _showPhoto(String url, String? caption) {
    showDialog(
      context: context,
      builder: (ctx) => Dialog(
        clipBehavior: Clip.antiAlias,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Image.network(url, fit: BoxFit.contain),
            if (caption != null && caption.isNotEmpty)
              Padding(
                padding: const EdgeInsets.all(12),
                child: Text(caption),
              ),
          ],
        ),
      ),
    );
  }

  // ------------------------------------------------------------- tabs

  Widget _stampsTab() {
    if (_stamps.isEmpty) {
      return _message(tr(
          context,
          'No stamps yet. Walk to a stamp location on the map and check in to collect one.',
          '还没有印章。在地图上走到印章地点附近打卡，就能收集印章。'));
    }
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        for (final s in _stamps)
          _card(
            child: Row(children: [
              _thumb(s.imageUrl),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(s.name,
                        style: const TextStyle(
                            fontWeight: FontWeight.w600, fontSize: 15)),
                    const SizedBox(height: 4),
                    Text(
                      s.isRoute
                          ? tr(context,
                              'Route · ${s.stopsVisited}/${s.totalStops} stops · first visit ${_fmt(s.firstVisit)}',
                              '路线 · 已打卡 ${s.stopsVisited}/${s.totalStops} 站 · 首次 ${_fmt(s.firstVisit)}')
                          : tr(context, 'Collected ${_fmt(s.firstVisit)}',
                              '${_fmt(s.firstVisit)} 收集'),
                      style: const TextStyle(
                          fontSize: 12, color: SolitudeExplorerTheme.fadedInk),
                    ),
                  ],
                ),
              ),
            ]),
          ),
      ],
    );
  }

  Widget _landmarksTab() {
    if (_visits.isEmpty) {
      return _message(tr(context, 'No check-ins yet.', '还没有打卡记录。'));
    }
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        for (final v in _visits)
          Builder(builder: (context) {
            final stamp = v['stamps'] as Map<String, dynamic>? ?? {};
            final stampName = stamp['name'] as String? ?? '';
            final stopName = v['_stop_name'] as String?;
            final title =
                (stopName != null && stopName.isNotEmpty) ? stopName : stampName;
            final photo = v['photo_url'] as String?;
            final note = v['note'] as String?;
            return _card(
              onTap: (photo != null && photo.isNotEmpty)
                  ? () => _showPhoto(photo, note)
                  : null,
              child: Row(children: [
                _thumb(photo, fallback: Icons.location_on_rounded),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title,
                          style: const TextStyle(
                              fontWeight: FontWeight.w600, fontSize: 15)),
                      const SizedBox(height: 4),
                      Text(
                        [
                          if (title != stampName) stampName,
                          _fmt(_date(v['checked_in_at'])),
                        ].join(' · '),
                        style: const TextStyle(
                            fontSize: 12,
                            color: SolitudeExplorerTheme.fadedInk),
                      ),
                      if (note != null && note.isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Text(note,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 13)),
                      ],
                    ],
                  ),
                ),
              ]),
            );
          }),
      ],
    );
  }

  Widget _routesTab() {
    final routeStamps = _stamps.where((s) => s.isRoute).toList();
    final done = routeStamps.where((s) => s.isComplete).toList();
    final inProgress = routeStamps.where((s) => !s.isComplete).toList();
    if (routeStamps.isEmpty) {
      return _message(tr(
          context,
          'No routes yet. Check in at every stop of a route stamp to complete it.',
          '还没有路线。路线印章的每一站都打卡后，就算走完这条路线。'));
    }
    Widget routeCard(_StampSummary s) => _card(
          child: Row(children: [
            _thumb(s.imageUrl, fallback: Icons.timeline_rounded),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(s.name,
                      style: const TextStyle(
                          fontWeight: FontWeight.w600, fontSize: 15)),
                  const SizedBox(height: 6),
                  LinearProgressIndicator(
                    value: s.totalStops == 0
                        ? 0
                        : s.stopsVisited / s.totalStops,
                    color: SolitudeExplorerTheme.burgundyRed,
                    backgroundColor: SolitudeExplorerTheme.weatheredTan,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    tr(context, '${s.stopsVisited}/${s.totalStops} stops',
                        '${s.stopsVisited}/${s.totalStops} 站'),
                    style: const TextStyle(
                        fontSize: 12, color: SolitudeExplorerTheme.fadedInk),
                  ),
                ],
              ),
            ),
          ]),
        );
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        _sectionHeader(tr(context, 'Completed', '已走完'), done.length),
        if (done.isEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 16),
            child: Text(tr(context, 'None yet.', '暂时还没有。'),
                style: const TextStyle(color: SolitudeExplorerTheme.fadedInk)),
          ),
        ...done.map(routeCard),
        if (inProgress.isNotEmpty) ...[
          const SizedBox(height: 8),
          _sectionHeader(tr(context, 'In progress', '进行中'), inProgress.length),
          ...inProgress.map(routeCard),
        ],
      ],
    );
  }

  Widget _sectionHeader(String title, int count) => Padding(
        padding: const EdgeInsets.only(bottom: 8, top: 4),
        child: Text('$title · $count',
            style: GoogleFonts.crimsonText(
                fontSize: 16,
                fontWeight: FontWeight.w700,
                color: SolitudeExplorerTheme.inkBlack)),
      );

  Widget _contribTab() {
    final total = _comments.length +
        _places.length +
        _routes.length +
        _photoCheckins.length;
    if (total == 0) {
      return _message(tr(
          context,
          'Nothing yet. Comments, places you add, routes you publish and check-in photos all count here.',
          '还没有贡献。写评论、添加地点、发布路线和带照片的打卡都会算在这里。'));
    }
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        // Comments
        Row(children: [
          Expanded(
              child: _sectionHeader(
                  tr(context, 'Comments', '评论'), _comments.length)),
          if (_comments.isNotEmpty)
            TextButton(
              onPressed: () => Navigator.push(context,
                  MaterialPageRoute(builder: (_) => const MyDraftsPage())),
              child: Text(tr(context, 'Manage', '管理')),
            ),
        ]),
        for (final c in _comments)
          _card(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(children: [
                  Expanded(
                    child: Text(c['place_name'] as String? ?? '',
                        style: const TextStyle(fontWeight: FontWeight.w600)),
                  ),
                  if (c['rating'] != null)
                    Text('★' * ((c['rating'] as num).toInt()),
                        style: const TextStyle(
                            color: SolitudeExplorerTheme.compassGold)),
                ]),
                if ((c['content'] as String?)?.isNotEmpty ?? false) ...[
                  const SizedBox(height: 4),
                  Text(c['content'] as String,
                      maxLines: 3, overflow: TextOverflow.ellipsis),
                ],
                const SizedBox(height: 4),
                Text(_fmt(_date(c['created_at'])),
                    style: const TextStyle(
                        fontSize: 12, color: SolitudeExplorerTheme.fadedInk)),
              ],
            ),
          ),
        const SizedBox(height: 8),

        // Places
        _sectionHeader(tr(context, 'Places added', '添加的地点'), _places.length),
        for (final p in _places)
          _card(
            child: Row(children: [
              const Icon(Icons.add_location_alt_outlined,
                  color: SolitudeExplorerTheme.burgundyRed),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(p['name'] as String? ?? '',
                        style: const TextStyle(fontWeight: FontWeight.w600)),
                    Text(
                      [
                        if (p['category'] != null) p['category'] as String,
                        if (p['year'] != null)
                          YearSpan((p['year'] as num).toInt(),
                                  datePrecisionFromName(
                                      p['year_precision'] as String?))
                              .label(context),
                      ].join(' · '),
                      style: const TextStyle(
                          fontSize: 12, color: SolitudeExplorerTheme.fadedInk),
                    ),
                  ],
                ),
              ),
            ]),
          ),
        const SizedBox(height: 8),

        // Routes
        _sectionHeader(
            tr(context, 'Routes published', '发布的路线'), _routes.length),
        for (final r in _routes)
          _card(
            child: Row(children: [
              const Icon(Icons.timeline_rounded,
                  color: SolitudeExplorerTheme.burgundyRed),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(r['title'] as String? ?? '',
                        style: const TextStyle(fontWeight: FontWeight.w600)),
                    Text(
                      tr(
                          context,
                          '${(r['route_nodes'] as List?)?.length ?? 0} stops · ${_fmt(_date(r['created_at']))}',
                          '${(r['route_nodes'] as List?)?.length ?? 0} 站 · ${_fmt(_date(r['created_at']))}'),
                      style: const TextStyle(
                          fontSize: 12, color: SolitudeExplorerTheme.fadedInk),
                    ),
                  ],
                ),
              ),
            ]),
          ),
        const SizedBox(height: 8),

        // Check-in photos
        _sectionHeader(
            tr(context, 'Check-in photos', '打卡照片'), _photoCheckins.length),
        if (_photoCheckins.isNotEmpty)
          GridView.count(
            crossAxisCount: 3,
            mainAxisSpacing: 6,
            crossAxisSpacing: 6,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            children: [
              for (final c in _photoCheckins)
                GestureDetector(
                  onTap: () => _showPhoto(c['photo_url'] as String,
                      (c['stamps'] as Map<String, dynamic>?)?['name'] as String?),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: Image.network(c['photo_url'] as String,
                        fit: BoxFit.cover,
                        errorBuilder: (_, __, ___) =>
                            _fallbackIcon(Icons.broken_image_outlined)),
                  ),
                ),
            ],
          ),
      ],
    );
  }
}
