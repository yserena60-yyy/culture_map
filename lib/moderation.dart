// Reporting content, blocking users and deleting the account.
//
// Database side: supabase/migrations/20261207_moderation_and_account.sql
//  - reports:        one row per report (reporter is filled in by the server)
//  - blocked_users:  content from blocked users is filtered out by the
//                    database itself, so every screen respects it
//  - delete_my_account(): removes the user's rows and the login itself

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'solitude_explorer_theme.dart';

/// Very small bilingual helper: Chinese when the app runs in Chinese,
/// English otherwise.
String tr(BuildContext context, String en, String zh) =>
    Localizations.localeOf(context).languageCode == 'zh' ? zh : en;

class ModerationService {
  ModerationService._();

  static SupabaseClient get _client => Supabase.instance.client;

  static String? get currentUserId => _client.auth.currentUser?.id;

  /// Returns false when the user had already reported this item.
  static Future<bool> report({
    required String contentType,
    required String contentId,
    required String reason,
    String? details,
  }) async {
    try {
      await _client.from('reports').insert({
        'content_type': contentType,
        'content_id': contentId,
        'reason': reason,
        if (details != null && details.trim().isNotEmpty)
          'details': details.trim(),
      });
      return true;
    } on PostgrestException catch (e) {
      if (e.code == '23505') return false; // already reported
      rethrow;
    }
  }

  static Future<void> blockUser(String userId) async {
    await _client
        .from('blocked_users')
        .upsert({'blocker_id': currentUserId, 'blocked_id': userId});
  }

  static Future<void> unblockUser(String userId) async {
    await _client
        .from('blocked_users')
        .delete()
        .eq('blocker_id', currentUserId!)
        .eq('blocked_id', userId);
  }

  static Future<List<String>> blockedUserIds() async {
    final uid = currentUserId;
    if (uid == null) return [];
    final rows = await _client
        .from('blocked_users')
        .select('blocked_id')
        .eq('blocker_id', uid);
    return (rows as List).map((r) => r['blocked_id'] as String).toList();
  }

  /// Deletes the user's uploaded files, then all their data and the login.
  static Future<void> deleteMyAccount() async {
    final uid = currentUserId;
    if (uid == null) throw Exception('Not signed in');

    final storage = _client.storage.from('user-content');
    final paths = <String>[];

    // Current layout: <uid>/<folder>/<file>
    for (final folder in ['avatars', 'checkins', 'comments']) {
      try {
        final files = await storage.list(path: '$uid/$folder');
        paths.addAll(files.map((f) => '$uid/$folder/${f.name}'));
      } catch (_) {}
    }
    // Older layout: <folder>/<uid>_<timestamp>.jpg
    for (final folder in ['avatars', 'checkins', 'comments']) {
      try {
        final files = await storage.list(
          path: folder,
          searchOptions: SearchOptions(search: '${uid}_', limit: 1000),
        );
        paths.addAll(files
            .where((f) => f.name.startsWith('${uid}_'))
            .map((f) => '$folder/${f.name}'));
      } catch (_) {}
    }

    if (paths.isNotEmpty) {
      try {
        await storage.remove(paths);
      } catch (e) {
        debugPrint('Could not remove some files: $e');
      }
    }

    await _client.rpc('delete_my_account');
    await _client.auth.signOut();
  }
}

const _reportReasons = <String, List<String>>{
  'spam': ['Spam or advertising', '垃圾信息或广告'],
  'offensive': ['Offensive, hateful or harassing', '冒犯、仇恨或骚扰'],
  'misleading': ['False or misleading history', '历史信息错误或误导'],
  'personal_info': ['Shares someone\'s personal information', '泄露他人个人信息'],
  'other': ['Something else', '其他'],
};

/// Bottom sheet with "Report" and, when the author is known and is not
/// the current user, "Hide content from this user".
/// [onChanged] runs after a block so the caller can reload its list.
Future<void> showContentActions(
  BuildContext context, {
  required String contentType,
  required String contentId,
  String? authorId,
  VoidCallback? onChanged,
}) async {
  final uid = ModerationService.currentUserId;
  if (uid == null) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(tr(context, 'Please sign in to report or hide content.',
          '请先登录，才能举报或屏蔽内容。')),
    ));
    return;
  }
  final canBlock = authorId != null && authorId != uid;

  await showModalBottomSheet(
    context: context,
    backgroundColor: SolitudeExplorerTheme.stainedPaper,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
    ),
    builder: (sheetCtx) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            leading: const Icon(Icons.flag_outlined),
            title: Text(tr(context, 'Report', '举报')),
            onTap: () {
              Navigator.pop(sheetCtx);
              _showReportDialog(context, contentType, contentId);
            },
          ),
          if (canBlock)
            ListTile(
              leading: const Icon(Icons.block),
              title: Text(tr(context, 'Hide content from this user',
                  '不再看到此用户的内容')),
              onTap: () async {
                Navigator.pop(sheetCtx);
                await _confirmBlock(context, authorId, onChanged);
              },
            ),
        ],
      ),
    ),
  );
}

Future<void> _confirmBlock(
    BuildContext context, String authorId, VoidCallback? onChanged) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: SolitudeExplorerTheme.stainedPaper,
      title: Text(tr(context, 'Hide this user?', '屏蔽这个用户？')),
      content: Text(tr(
          context,
          'You will no longer see their comments or places. You can undo this in Settings > Privacy & Security.',
          '你将不再看到对方的评论和添加的地点。可以在 设置 > 隐私与安全 里取消。')),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(tr(context, 'Cancel', '取消'))),
        FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(tr(context, 'Hide', '屏蔽'))),
      ],
    ),
  );
  if (ok != true || !context.mounted) return;
  try {
    await ModerationService.blockUser(authorId);
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(tr(context, 'User hidden.', '已屏蔽该用户。'))));
    onChanged?.call();
  } catch (e) {
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(tr(context, 'Could not hide user: $e', '屏蔽失败：$e'))));
  }
}

Future<void> _showReportDialog(
    BuildContext context, String contentType, String contentId) async {
  String? reason;
  final detailsCtrl = TextEditingController();

  final submitted = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setLocal) => AlertDialog(
        backgroundColor: SolitudeExplorerTheme.stainedPaper,
        title: Text(tr(context, 'Report content', '举报内容')),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final entry in _reportReasons.entries)
                RadioListTile<String>(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  value: entry.key,
                  groupValue: reason,
                  title: Text(tr(context, entry.value[0], entry.value[1])),
                  onChanged: (v) => setLocal(() => reason = v),
                ),
              const SizedBox(height: 8),
              TextField(
                controller: detailsCtrl,
                maxLines: 3,
                maxLength: 500,
                decoration: InputDecoration(
                  hintText: tr(context, 'More details (optional)',
                      '补充说明（可选）'),
                  border: const OutlineInputBorder(),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(tr(context, 'Cancel', '取消'))),
          FilledButton(
            onPressed: reason == null ? null : () => Navigator.pop(ctx, true),
            child: Text(tr(context, 'Submit', '提交')),
          ),
        ],
      ),
    ),
  );

  final details = detailsCtrl.text;
  detailsCtrl.dispose();
  if (submitted != true || reason == null || !context.mounted) return;

  try {
    final isNew = await ModerationService.report(
      contentType: contentType,
      contentId: contentId,
      reason: reason!,
      details: details,
    );
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(isNew
          ? tr(context, 'Thanks. We will review this report.',
              '感谢反馈，我们会尽快处理。')
          : tr(context, 'You have already reported this.', '你已经举报过这条内容。')),
    ));
  } catch (e) {
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(tr(context, 'Could not send report: $e', '举报失败：$e'))));
  }
}
