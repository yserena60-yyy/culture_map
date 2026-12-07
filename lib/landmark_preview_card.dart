import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:geolocator/geolocator.dart';
import 'solitude_explorer_theme.dart';
import 'comments_page.dart';
import 'moderation.dart';
import 'year_precision.dart';

class LandmarkPreviewCard extends StatefulWidget {
  final String name;
  final String category;
  final int builtYear;
  /// How precise [builtYear] is (exact, about, decade, century...).
  final DatePrecision yearPrecision;
  final String? imageUrl;
  final String? description;
  final String? wikipediaUrl;
  final String? wikidataEntityId;
  final String? placeId;
  final double? latitude;
  final double? longitude;
  final VoidCallback onTap;
  final VoidCallback? onCommentTap;
  final VoidCallback? onNavigateTap;

  /// Shown as "Report this place" for places added by users.
  final VoidCallback? onReport;

  const LandmarkPreviewCard({
    super.key,
    required this.name,
    required this.category,
    required this.builtYear,
    this.yearPrecision = DatePrecision.exact,
    this.imageUrl,
    this.description,
    this.wikipediaUrl,
    this.wikidataEntityId,
    this.placeId,
    this.latitude,
    this.longitude,
    required this.onTap,
    this.onCommentTap,
    this.onNavigateTap,
    this.onReport,
  });

  @override
  State<LandmarkPreviewCard> createState() => _LandmarkPreviewCardState();
}

class _LandmarkPreviewCardState extends State<LandmarkPreviewCard> {
  bool _isBookmarked = false;
  bool _isLoading = false;
  List<Map<String, dynamic>> _recentComments = [];
  int _totalComments = 0;
  double? _averageRating;
  int _ratingCount = 0;

  // "I've been here"
  DateTime? _visitedAt;
  bool _markingVisit = false;

  /// 'wd:<id>' for Wikidata landmarks, 'place:<id>' for user places.
  String? get _landmarkKey => widget.wikidataEntityId != null
      ? 'wd:${widget.wikidataEntityId}'
      : (widget.placeId != null ? 'place:${widget.placeId}' : null);

  @override
  void initState() {
    super.initState();
    debugPrint('LandmarkPreviewCard: ${widget.name}');
    debugPrint('  placeId: ${widget.placeId}');
    debugPrint('  wikidataEntityId: ${widget.wikidataEntityId}');
    _checkBookmarkStatus();
    _loadRecentComments();
    _loadVisit();
  }

  Future<void> _loadVisit() async {
    final key = _landmarkKey;
    final userId = Supabase.instance.client.auth.currentUser?.id;
    if (key == null || userId == null) return;
    try {
      final row = await Supabase.instance.client
          .from('landmark_visits')
          .select('visited_at')
          .eq('user_id', userId)
          .eq('landmark_key', key)
          .maybeSingle();
      if (row != null && mounted) {
        setState(() =>
            _visitedAt = DateTime.tryParse(row['visited_at'] as String)?.toLocal());
      }
    } catch (e) {
      debugPrint('Error loading visit: $e');
    }
  }

  Future<void> _markVisited() async {
    final key = _landmarkKey;
    if (key == null || widget.latitude == null || widget.longitude == null) {
      return;
    }
    if (Supabase.instance.client.auth.currentUser == null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(tr(context, 'Please sign in first.', '请先登录。'))));
      return;
    }
    setState(() => _markingVisit = true);
    try {
      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        throw tr(context, 'Location permission is needed.', '需要定位权限。');
      }
      final pos = await Geolocator.getCurrentPosition(
        locationSettings:
            const LocationSettings(accuracy: LocationAccuracy.high),
      );
      final distance = Geolocator.distanceBetween(pos.latitude, pos.longitude,
          widget.latitude!, widget.longitude!);
      if (distance > 500) {
        final km = distance >= 1000
            ? '${(distance / 1000).toStringAsFixed(1)} km'
            : '${distance.round()} m';
        throw tr(context, 'You are $km away. Get within 500 m to mark it.',
            '你距离这里还有 $km，走到 500 米以内才能标记。');
      }
      await Supabase.instance.client.from('landmark_visits').insert({
        'landmark_key': key,
        'name': widget.name,
        'lat': widget.latitude,
        'lng': widget.longitude,
        'user_lat': pos.latitude,
        'user_lng': pos.longitude,
      });
      if (!mounted) return;
      setState(() => _visitedAt = DateTime.now());
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(tr(context, 'Added to your landmarks.', '已记入你的地标。'))));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
    } finally {
      if (mounted) setState(() => _markingVisit = false);
    }
  }

  Future<void> _checkBookmarkStatus() async {
    final identifier = widget.placeId ?? widget.wikidataEntityId;
    if (identifier == null) return;

    try {
      final userId = Supabase.instance.client.auth.currentUser?.id;
      if (userId == null) return;

      final idColumn = widget.placeId != null ? 'place_id' : 'wikidata_entity_id';

      final response = await Supabase.instance.client
          .from('bookmarks')
          .select()
          .eq('user_id', userId)
          .eq(idColumn, identifier)
          .maybeSingle();

      if (mounted) {
        setState(() {
          _isBookmarked = response != null;
        });
      }
    } catch (e) {
      debugPrint('Error checking bookmark: $e');
    }
  }

  Future<void> _loadRecentComments() async {
    try {
      String? identifier;
      String? idColumn;

      if (widget.placeId != null) {
        identifier = widget.placeId;
        idColumn = 'place_id';
      } else if (widget.wikidataEntityId != null) {
        identifier = widget.wikidataEntityId;
        idColumn = 'wikidata_entity_id';
      }

      debugPrint('Loading comments for: $idColumn = $identifier');

      if (identifier == null || idColumn == null) {
        debugPrint('No identifier found, skipping comment load');
        return;
      }

      final response = await Supabase.instance.client
          .from('comments')
          .select()
          .eq(idColumn, identifier)
          .order('created_at', ascending: false);

      debugPrint('Comments loaded: ${response.length} comments found');

      final allComments = List<Map<String, dynamic>>.from(response);
      final ratings = allComments
          .map((c) => c['rating'] as int?)
          .whereType<int>()
          .toList();
      final avgRating = ratings.isEmpty
          ? null
          : ratings.reduce((a, b) => a + b) / ratings.length;

      if (mounted) {
        setState(() {
          _recentComments = allComments.take(3).toList();
          _totalComments = allComments.length;
          _averageRating = avgRating;
          _ratingCount = ratings.length;
        });
      }
    } catch (e) {
      debugPrint('Error loading comments: $e');
    }
  }

  Future<void> _toggleBookmark() async {
    final identifier = widget.placeId ?? widget.wikidataEntityId;
    if (identifier == null) return;

    final userId = Supabase.instance.client.auth.currentUser?.id;
    if (userId == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please sign in to bookmark places')),
      );
      return;
    }

    setState(() => _isLoading = true);

    try {
      final idColumn = widget.placeId != null ? 'place_id' : 'wikidata_entity_id';

      if (_isBookmarked) {
        // Remove bookmark
        await Supabase.instance.client
            .from('bookmarks')
            .delete()
            .eq('user_id', userId)
            .eq(idColumn, identifier);

        if (mounted) {
          setState(() => _isBookmarked = false);
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Bookmark removed')),
          );
        }
      } else {
        // Add bookmark with full place data
        final bookmarkData = {
          'user_id': userId,
          'place_name': widget.name,
          'place_category': widget.category,
          'place_year': widget.builtYear,
          'place_year_precision': widget.yearPrecision.name,
          'place_image_url': widget.imageUrl,
          'place_description': widget.description,
          'place_wikipedia_url': widget.wikipediaUrl,
          'place_lat': widget.latitude,
          'place_lng': widget.longitude,
          'created_at': DateTime.now().toIso8601String(),
        };

        // Add the appropriate identifier field
        if (widget.placeId != null) {
          bookmarkData['place_id'] = widget.placeId!;
        } else {
          bookmarkData['wikidata_entity_id'] = widget.wikidataEntityId!;
        }

        await Supabase.instance.client.from('bookmarks').insert(bookmarkData);

        if (mounted) {
          setState(() => _isBookmarked = true);
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Bookmark saved')),
          );
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error: $e')),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isLoading = false);
      }
    }
  }

  void _navigateToLocation() {
    if (widget.latitude != null && widget.longitude != null) {
      showModalBottomSheet(
        context: context,
        backgroundColor: Colors.transparent,
        builder: (context) => Container(
          decoration: BoxDecoration(
            color: SolitudeExplorerTheme.stainedPaper,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
            border: Border.all(color: SolitudeExplorerTheme.stainedPaperEdge, width: 2),
          ),
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Navigation Options',
                style: GoogleFonts.cinzel(
                  fontSize: 18,
                  fontWeight: FontWeight.w600,
                  color: SolitudeExplorerTheme.inkBlack,
                ),
              ),
              const SizedBox(height: 20),

              // Show route on map
              SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon(
                  onPressed: () {
                    Navigator.pop(context);
                    if (widget.onNavigateTap != null) {
                      widget.onNavigateTap!();
                    }
                  },
                  style: ElevatedButton.styleFrom(
                    backgroundColor: SolitudeExplorerTheme.compassGold,
                    foregroundColor: Colors.white,
                    elevation: 0,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                    padding: const EdgeInsets.symmetric(vertical: 16),
                  ),
                  icon: const Icon(Icons.map, size: 20),
                  label: Text(
                    'Show Route on Map',
                    style: GoogleFonts.crimsonText(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),

              const SizedBox(height: 12),

              // Open in Google Maps
              SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon(
                  onPressed: () {
                    Navigator.pop(context);
                    final url = Uri.parse(
                      'https://www.google.com/maps/dir/?api=1&destination=${widget.latitude},${widget.longitude}',
                    );
                    launchUrl(url, mode: LaunchMode.externalApplication);
                  },
                  style: ElevatedButton.styleFrom(
                    backgroundColor: SolitudeExplorerTheme.burgundyRed,
                    foregroundColor: Colors.white,
                    elevation: 0,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                    padding: const EdgeInsets.symmetric(vertical: 16),
                  ),
                  icon: const Icon(Icons.open_in_new, size: 20),
                  label: Text(
                    'Open in Google Maps',
                    style: GoogleFonts.crimsonText(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Location coordinates not available')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: SolitudeExplorerTheme.stainedPaper,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: SolitudeExplorerTheme.stainedPaperEdge, width: 2),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.12),
            blurRadius: 16,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (widget.imageUrl != null && widget.imageUrl!.isNotEmpty)
            ClipRRect(
              borderRadius: BorderRadius.circular(16),
              child: Image.network(
                widget.imageUrl!,
                height: 200,
                width: double.infinity,
                fit: BoxFit.cover,
                errorBuilder: (_, __, ___) => const SizedBox.shrink(), // Hide completely if image fails to load
              ),
            ),
          if (widget.imageUrl != null && widget.imageUrl!.isNotEmpty)
            const SizedBox(height: 20),

          // Title and bookmark
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Text(
                  widget.name,
                  style: GoogleFonts.crimsonText(
                    fontSize: 24,
                    fontWeight: FontWeight.bold,
                    color: SolitudeExplorerTheme.inkBlack,
                    height: 1.2,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              GestureDetector(
                onTap: _isLoading ? null : _toggleBookmark,
                child: Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: _isBookmarked ? SolitudeExplorerTheme.burgundyRed : Colors.transparent,
                    border: Border.all(
                      color: SolitudeExplorerTheme.inkBlack,
                      width: 2,
                    ),
                  ),
                  child: _isLoading
                      ? const SizedBox(
                          width: 22,
                          height: 22,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            valueColor: AlwaysStoppedAnimation(SolitudeExplorerTheme.inkBlack),
                          ),
                        )
                      : Icon(
                          _isBookmarked ? Icons.bookmark : Icons.bookmark_outline,
                          size: 22,
                          color: _isBookmarked ? Colors.white : SolitudeExplorerTheme.inkBlack,
                        ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),

          // Category, year and rating badges
          Wrap(
            spacing: 10,
            runSpacing: 8,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: SolitudeExplorerTheme.stainedPaperEdge),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.apartment,
                        size: 15, color: SolitudeExplorerTheme.fadedInk),
                    const SizedBox(width: 7),
                    Text(
                      widget.category,
                      style: GoogleFonts.crimsonText(
                        fontSize: 13,
                        color: SolitudeExplorerTheme.inkBlack,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                decoration: BoxDecoration(
                  color: SolitudeExplorerTheme.compassGold.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.calendar_today,
                        size: 15, color: SolitudeExplorerTheme.compassGold),
                    const SizedBox(width: 7),
                    Text(
                      YearSpan(widget.builtYear, widget.yearPrecision)
                          .label(context),
                      style: GoogleFonts.crimsonText(
                        fontSize: 13,
                        color: SolitudeExplorerTheme.compassGold,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
              if (_averageRating != null)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: SolitudeExplorerTheme.stainedPaperEdge),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.star,
                          size: 15, color: SolitudeExplorerTheme.compassGold),
                      const SizedBox(width: 5),
                      Text(
                        '${_averageRating!.toStringAsFixed(1)} ($_ratingCount)',
                        style: GoogleFonts.crimsonText(
                          fontSize: 13,
                          color: SolitudeExplorerTheme.inkBlack,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),

          if (widget.description != null && widget.description!.isNotEmpty) ...[
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.6),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                widget.description!,
                style: GoogleFonts.crimsonText(
                  fontSize: 14,
                  color: SolitudeExplorerTheme.fadedInk,
                  height: 1.6,
                  fontStyle: FontStyle.italic,
                ),
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],

          // Comments preview section
          if (_recentComments.isNotEmpty) ...[
            const SizedBox(height: 16),
            GestureDetector(
              onTap: () {
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (context) => CommentsPage(
                      placeName: widget.name,
                      placeId: widget.placeId,
                      wikidataEntityId: widget.wikidataEntityId,
                    ),
                  ),
                );
              },
              child: Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: SolitudeExplorerTheme.compassGold.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: SolitudeExplorerTheme.compassGold.withValues(alpha: 0.3),
                    width: 1,
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Icon(
                          Icons.rate_review,
                          size: 16,
                          color: SolitudeExplorerTheme.compassGold,
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            'Recent Comments ($_totalComments)',
                            style: GoogleFonts.crimsonText(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: SolitudeExplorerTheme.inkBlack,
                            ),
                          ),
                        ),
                        Icon(
                          Icons.chevron_right,
                          size: 18,
                          color: SolitudeExplorerTheme.fadedInk,
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    ...List.generate(
                      _recentComments.length > 2 ? 2 : _recentComments.length,
                      (index) {
                        final comment = _recentComments[index];
                        final rating = comment['rating'] as int?;
                        final content = comment['content'] as String? ?? '';
                        final imageUrl = comment['image_url'] as String?;

                        return Padding(
                          padding: EdgeInsets.only(bottom: index < 1 && _recentComments.length > 1 ? 10 : 0),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              if (imageUrl != null && imageUrl.isNotEmpty) ...[
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(6),
                                  child: Image.network(
                                    imageUrl,
                                    width: 36,
                                    height: 36,
                                    fit: BoxFit.cover,
                                    errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                                  ),
                                ),
                                const SizedBox(width: 8),
                              ],
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    if (rating != null)
                                      Row(
                                        children: List.generate(
                                          rating,
                                          (i) => const Icon(
                                            Icons.star,
                                            size: 12,
                                            color: SolitudeExplorerTheme.compassGold,
                                          ),
                                        ),
                                      ),
                                    if (rating != null) const SizedBox(height: 4),
                                    Text(
                                      content.isEmpty ? 'No comment text' : content,
                                      style: GoogleFonts.crimsonText(
                                        fontSize: 12,
                                        color: SolitudeExplorerTheme.fadedInk,
                                        height: 1.4,
                                      ),
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'View all comments',
                      style: GoogleFonts.crimsonText(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: SolitudeExplorerTheme.compassGold,
                        decoration: TextDecoration.underline,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],

          const SizedBox(height: 20),

          // "I've been here" (counts toward Landmarks on the profile page)
          if (_landmarkKey != null &&
              widget.latitude != null &&
              widget.longitude != null) ...[
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed:
                    (_visitedAt != null || _markingVisit) ? null : _markVisited,
                style: OutlinedButton.styleFrom(
                  foregroundColor: SolitudeExplorerTheme.compassGoldDark,
                  side: const BorderSide(
                      color: SolitudeExplorerTheme.compassGold, width: 2),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14)),
                  padding: const EdgeInsets.symmetric(vertical: 14),
                ),
                icon: _markingVisit
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2))
                    : Icon(_visitedAt != null
                        ? Icons.check_circle
                        : Icons.where_to_vote_outlined),
                label: Text(
                  _visitedAt != null
                      ? tr(
                          context,
                          'Visited · ${_visitedAt!.year}-${_visitedAt!.month.toString().padLeft(2, '0')}-${_visitedAt!.day.toString().padLeft(2, '0')}',
                          '已来过 · ${_visitedAt!.year}-${_visitedAt!.month.toString().padLeft(2, '0')}-${_visitedAt!.day.toString().padLeft(2, '0')}')
                      : tr(context, "I've been here", '我来过'),
                  style: GoogleFonts.crimsonText(
                      fontSize: 15, fontWeight: FontWeight.w600),
                ),
              ),
            ),
            const SizedBox(height: 12),
          ],

          // Wikipedia button (top, outlined)
          if (widget.wikipediaUrl != null && widget.wikipediaUrl!.isNotEmpty)
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: () async {
                  final url = Uri.parse(widget.wikipediaUrl!);
                  if (await canLaunchUrl(url)) {
                    await launchUrl(url, mode: LaunchMode.externalApplication);
                  }
                },
                style: OutlinedButton.styleFrom(
                  foregroundColor: SolitudeExplorerTheme.burgundyRed,
                  side: const BorderSide(
                    color: SolitudeExplorerTheme.burgundyRed,
                    width: 2,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                  padding: const EdgeInsets.symmetric(vertical: 14),
                ),
                icon: const Icon(Icons.open_in_new, size: 18),
                label: Text(
                  'View on Wikipedia',
                  style: GoogleFonts.crimsonText(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),

          if (widget.wikipediaUrl != null && widget.wikipediaUrl!.isNotEmpty)
            const SizedBox(height: 12),

          // Comment Button (middle, full width, gold background)
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              onPressed: widget.onCommentTap,
              style: ElevatedButton.styleFrom(
                backgroundColor: SolitudeExplorerTheme.compassGold,
                foregroundColor: Colors.white,
                elevation: 0,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
                padding: const EdgeInsets.symmetric(vertical: 16),
              ),
              icon: Container(
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.3),
                  shape: BoxShape.circle,
                ),
                child: const Icon(Icons.comment, size: 14, color: Colors.white),
              ),
              label: Text(
                'Comment',
                style: GoogleFonts.crimsonText(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),

          // Navigate button (bottom, burgundy background)
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              onPressed: _navigateToLocation,
              style: ElevatedButton.styleFrom(
                backgroundColor: SolitudeExplorerTheme.burgundyRed,
                foregroundColor: Colors.white,
                elevation: 0,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
                padding: const EdgeInsets.symmetric(vertical: 16),
              ),
              icon: Container(
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.3),
                  shape: BoxShape.circle,
                ),
                child: const Icon(Icons.navigation, size: 14, color: Colors.white),
              ),
              label: Text(
                'Navigate',
                style: GoogleFonts.crimsonText(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),

          // Source credit for text and images from Wikipedia / Wikimedia.
          if (widget.wikidataEntityId != null) ...[
            const SizedBox(height: 14),
            InkWell(
              onTap: () => launchUrl(
                Uri.parse('https://creativecommons.org/licenses/by-sa/4.0/'),
                mode: LaunchMode.externalApplication,
              ),
              child: Text(
                tr(
                  context,
                  'Text and image from Wikipedia and Wikimedia Commons, CC BY-SA 4.0',
                  '文字和图片来自 Wikipedia 和 Wikimedia Commons，CC BY-SA 4.0 协议',
                ),
                textAlign: TextAlign.center,
                style: GoogleFonts.crimsonText(
                  fontSize: 11,
                  color: SolitudeExplorerTheme.fadedInk,
                  decoration: TextDecoration.underline,
                ),
              ),
            ),
          ],

          if (widget.onReport != null) ...[
            const SizedBox(height: 6),
            Center(
              child: TextButton.icon(
                onPressed: widget.onReport,
                icon: const Icon(Icons.flag_outlined, size: 16),
                label: Text(tr(context, 'Report this place', '举报这个地点')),
                style: TextButton.styleFrom(
                  foregroundColor: SolitudeExplorerTheme.fadedInk,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

}
