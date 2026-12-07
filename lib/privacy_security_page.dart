import 'package:flutter/material.dart';
import 'package:flutter/cupertino.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'solitude_explorer_theme.dart';
import 'moderation.dart';

class PrivacySecurityPage extends StatefulWidget {
  const PrivacySecurityPage({super.key});

  @override
  State<PrivacySecurityPage> createState() => _PrivacySecurityPageState();
}

class _PrivacySecurityPageState extends State<PrivacySecurityPage> {
  bool _shareLocation = true;
  bool _showProfilePublic = false;
  bool _allowDataCollection = true;
  final _newPasswordController = TextEditingController();
  final _confirmPasswordController = TextEditingController();
  bool _isChangingPassword = false;

  // Users this account has hidden: id -> display name
  Map<String, String> _blockedUsers = {};
  bool _isDeletingAccount = false;

  @override
  void initState() {
    super.initState();
    _loadPrivacySettings();
    _loadBlockedUsers();
  }

  Future<void> _loadBlockedUsers() async {
    try {
      final ids = await ModerationService.blockedUserIds();
      final names = <String, String>{
        for (final id in ids) id: 'User ${id.substring(0, 6)}'
      };
      if (ids.isNotEmpty) {
        final rows = await Supabase.instance.client
            .from('profiles')
            .select('id, username')
            .inFilter('id', ids);
        for (final r in rows as List) {
          final name = r['username'] as String?;
          if (name != null && name.isNotEmpty) names[r['id'] as String] = name;
        }
      }
      if (mounted) setState(() => _blockedUsers = names);
    } catch (e) {
      debugPrint('Could not load hidden users: $e');
    }
  }

  Future<void> _unblock(String userId) async {
    try {
      await ModerationService.unblockUser(userId);
      if (mounted) setState(() => _blockedUsers.remove(userId));
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Error: $e')));
      }
    }
  }

  Future<void> _deleteAccount() async {
    final confirmCtrl = TextEditingController();
    final confirmWord = tr(context, 'DELETE', '删除');
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          backgroundColor: SolitudeExplorerTheme.stainedPaper,
          title: Text(tr(context, 'Delete account?', '删除账号？')),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(tr(
                context,
                'This permanently deletes your profile, comments, photos, check-ins, stamps, saved places and the places you added. It cannot be undone.',
                '这会永久删除你的资料、评论、照片、打卡、印章、收藏和你添加的地点，无法恢复。',
              )),
              const SizedBox(height: 16),
              Text(tr(context, 'Type $confirmWord to confirm:',
                  '输入"$confirmWord"确认：')),
              const SizedBox(height: 8),
              TextField(
                controller: confirmCtrl,
                onChanged: (_) => setLocal(() {}),
                decoration:
                    const InputDecoration(border: OutlineInputBorder()),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(tr(context, 'Cancel', '取消')),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                  backgroundColor: SolitudeExplorerTheme.burgundyRed),
              onPressed: confirmCtrl.text.trim() == confirmWord
                  ? () => Navigator.pop(ctx, true)
                  : null,
              child: Text(tr(context, 'Delete forever', '永久删除')),
            ),
          ],
        ),
      ),
    );
    confirmCtrl.dispose();
    if (ok != true || !mounted) return;

    setState(() => _isDeletingAccount = true);
    try {
      await ModerationService.deleteMyAccount();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(tr(context, 'Your account has been deleted.',
              '你的账号已删除。'))));
      Navigator.of(context).pushNamedAndRemoveUntil('/', (route) => false);
    } catch (e) {
      if (mounted) {
        setState(() => _isDeletingAccount = false);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(tr(context, 'Could not delete account: $e',
                '删除失败：$e'))));
      }
    }
  }

  @override
  void dispose() {
    _newPasswordController.dispose();
    _confirmPasswordController.dispose();
    super.dispose();
  }

  Future<void> _loadPrivacySettings() async {
    final prefs = await SharedPreferences.getInstance();
    setState(() {
      _shareLocation = prefs.getBool('shareLocation') ?? true;
      _showProfilePublic = prefs.getBool('showProfilePublic') ?? false;
      _allowDataCollection = prefs.getBool('allowDataCollection') ?? true;
    });
  }

  Future<void> _saveSetting(String key, bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(key, value);
  }

  Future<void> _changePassword() async {
    if (_newPasswordController.text != _confirmPasswordController.text) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Passwords do not match')),
      );
      return;
    }

    if (_newPasswordController.text.length < 6) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Password must be at least 6 characters')),
      );
      return;
    }

    setState(() => _isChangingPassword = true);

    try {
      await Supabase.instance.client.auth.updateUser(
        UserAttributes(password: _newPasswordController.text),
      );

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Password updated successfully')),
        );
        _newPasswordController.clear();
        _confirmPasswordController.clear();
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error: ${e.toString()}')),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isChangingPassword = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: SolitudeExplorerTheme.agedYellow,
      appBar: AppBar(
        backgroundColor: SolitudeExplorerTheme.agedYellow,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios_new_rounded,
              color: SolitudeExplorerTheme.inkBlack, size: 20),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: Text(
          'Privacy & Security',
          style: GoogleFonts.crimsonText(
            color: SolitudeExplorerTheme.inkBlack,
            fontSize: 18,
            fontWeight: FontWeight.w700,
          ),
        ),
        centerTitle: true,
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(
            'PRIVACY',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: SolitudeExplorerTheme.fadedInk,
              letterSpacing: 0.5,
            ),
          ),
          const SizedBox(height: 8),
          Container(
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: SolitudeExplorerTheme.stainedPaperEdge),
            ),
            child: Column(
              children: [
                _buildSwitchTile(
                  icon: Icons.location_on_outlined,
                  title: 'Share Location',
                  subtitle: 'Allow app to use your location',
                  value: _shareLocation,
                  onChanged: (v) {
                    setState(() => _shareLocation = v);
                    _saveSetting('shareLocation', v);
                  },
                ),
                const Divider(height: 1, indent: 54),
                _buildSwitchTile(
                  icon: Icons.public_outlined,
                  title: 'Public Profile',
                  subtitle: 'Make your profile visible to others',
                  value: _showProfilePublic,
                  onChanged: (v) {
                    setState(() => _showProfilePublic = v);
                    _saveSetting('showProfilePublic', v);
                  },
                ),
                const Divider(height: 1, indent: 54),
                _buildSwitchTile(
                  icon: Icons.analytics_outlined,
                  title: 'Data Collection',
                  subtitle: 'Help improve the app',
                  value: _allowDataCollection,
                  onChanged: (v) {
                    setState(() => _allowDataCollection = v);
                    _saveSetting('allowDataCollection', v);
                  },
                ),
              ],
            ),
          ),
          const SizedBox(height: 24),
          Text(
            'SECURITY',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: SolitudeExplorerTheme.fadedInk,
              letterSpacing: 0.5,
            ),
          ),
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: SolitudeExplorerTheme.stainedPaperEdge),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Change Password',
                  style: GoogleFonts.crimsonText(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                    color: SolitudeExplorerTheme.inkBlack,
                  ),
                ),
                const SizedBox(height: 16),
                _buildPasswordField(
                  controller: _newPasswordController,
                  label: 'New Password',
                ),
                const SizedBox(height: 12),
                _buildPasswordField(
                  controller: _confirmPasswordController,
                  label: 'Confirm New Password',
                ),
                const SizedBox(height: 16),
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                    onPressed: _isChangingPassword ? null : _changePassword,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF3D5A3F),
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    child: _isChangingPassword
                        ? const SizedBox(
                            height: 20,
                            width: 20,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              valueColor: AlwaysStoppedAnimation(Colors.white),
                            ),
                          )
                        : Text(
                            'Update Password',
                            style: GoogleFonts.crimsonText(
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                  ),
                ),
              ],
            ),
          ),
          if (Supabase.instance.client.auth.currentUser != null) ...[
            const SizedBox(height: 24),
            Text(
              tr(context, 'HIDDEN USERS', '已屏蔽的用户'),
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: SolitudeExplorerTheme.fadedInk,
                letterSpacing: 0.5,
              ),
            ),
            const SizedBox(height: 8),
            Container(
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: SolitudeExplorerTheme.stainedPaperEdge),
              ),
              child: _blockedUsers.isEmpty
                  ? Padding(
                      padding: const EdgeInsets.all(16),
                      child: Text(
                        tr(context, 'You have not hidden anyone.',
                            '你还没有屏蔽任何人。'),
                        style: TextStyle(color: SolitudeExplorerTheme.fadedInk),
                      ),
                    )
                  : Column(
                      children: [
                        for (final entry in _blockedUsers.entries)
                          ListTile(
                            leading: const Icon(Icons.person_off_outlined),
                            title: Text(entry.value),
                            trailing: TextButton(
                              onPressed: () => _unblock(entry.key),
                              child: Text(tr(context, 'Unhide', '取消屏蔽')),
                            ),
                          ),
                      ],
                    ),
            ),
            const SizedBox(height: 24),
            Text(
              tr(context, 'ACCOUNT', '账号'),
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: SolitudeExplorerTheme.fadedInk,
                letterSpacing: 0.5,
              ),
            ),
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: _isDeletingAccount ? null : _deleteAccount,
                icon: _isDeletingAccount
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.delete_forever_outlined),
                label: Text(tr(context, 'Delete account', '删除账号')),
                style: OutlinedButton.styleFrom(
                  foregroundColor: SolitudeExplorerTheme.burgundyRed,
                  side: const BorderSide(color: SolitudeExplorerTheme.burgundyRed),
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12)),
                ),
              ),
            ),
            const SizedBox(height: 24),
          ],
        ],
      ),
    );
  }

  Widget _buildSwitchTile({
    required IconData icon,
    required String title,
    required String subtitle,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(
        children: [
          Icon(icon, size: 22, color: const Color(0xFF3D5A3F)),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w500,
                    color: SolitudeExplorerTheme.inkBlack,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: TextStyle(
                    fontSize: 12,
                    color: SolitudeExplorerTheme.fadedInk,
                  ),
                ),
              ],
            ),
          ),
          CupertinoSwitch(
            value: value,
            onChanged: onChanged,
            activeColor: const Color(0xFF3D5A3F),
          ),
        ],
      ),
    );
  }

  Widget _buildPasswordField({
    required TextEditingController controller,
    required String label,
  }) {
    return TextField(
      controller: controller,
      obscureText: true,
      decoration: InputDecoration(
        labelText: label,
        labelStyle: TextStyle(
          color: SolitudeExplorerTheme.fadedInk,
          fontSize: 14,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: SolitudeExplorerTheme.stainedPaperEdge),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: SolitudeExplorerTheme.stainedPaperEdge),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: const Color(0xFF3D5A3F), width: 2),
        ),
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      ),
    );
  }
}
