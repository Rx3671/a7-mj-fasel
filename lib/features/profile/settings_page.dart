import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:fasel_plus/core/widgets/content_column.dart';
import 'package:fasel_plus/core/widgets/app_loader.dart';
import 'package:cached_network_image/cached_network_image.dart';

import 'package:fasel_plus/features/profile/account_settings_page.dart';
import 'package:fasel_plus/core/constants/app_constants.dart';
import 'package:fasel_plus/features/profile/downloads_page.dart';
import 'package:fasel_plus/features/profile/login_page.dart';
import 'package:fasel_plus/features/home/home_page.dart';
import 'package:fasel_plus/core/models/domain_models.dart';
import 'package:fasel_plus/features/profile/profile_settings_page.dart';
import 'package:fasel_plus/services/services.dart';
import 'package:fasel_plus/core/widgets/app_back_button.dart';
import 'package:fasel_plus/features/profile/local_list_page.dart';
import 'package:fasel_plus/features/profile/local_backup_page.dart';
import 'package:url_launcher/url_launcher.dart';

class SettingsPage extends StatefulWidget {
  static const String channelUrl = 'https://t.me/mjtvapp';

  final FaselService service;
  final UserProfile? profile;
  final bool embedded;
  final ValueChanged<UserProfile>? onProfileChanged;

  const SettingsPage({
    super.key,
    required this.service,
    this.profile,
    this.embedded = false,
    this.onProfileChanged,
  });

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  late UserProfile? _currentProfile;
  bool _isGuest = false;
  bool _accountReady = false;

  @override
  void initState() {
    super.initState();
    _currentProfile = widget.profile;
    _isGuest = widget.profile?.uuid == 'guest';
    _loadResumeFlag();
    _loadLocalAccount();
  }

  bool _resumeEnabled = true;

  Future<void> _loadResumeFlag() async {
    final on = await ResumeStore.isEnabled();
    if (mounted) setState(() => _resumeEnabled = on);
  }

  /// The header shows only the signed-in local account, never the transport
  /// account or a stored account whose session is closed.
  Future<void> _loadLocalAccount() async {
    final signedIn = await LocalAccountStore.isSignedIn();
    final account = signedIn ? await LocalAccountStore.current() : null;
    if (!mounted) return;
    setState(() {
      _isGuest = widget.profile?.uuid == 'guest' || account?.activated != true;
      _accountReady = true;
      _currentProfile = _isGuest
          ? UserProfile(uuid: 'guest', name: 'زائر', avatarUrl: '')
          : localProfileOf(account!);
    });
  }

  @override
  void didUpdateWidget(SettingsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.profile != widget.profile) {
      _currentProfile = widget.profile;
      _isGuest = widget.profile?.uuid == 'guest';
      _accountReady = false;
      _loadLocalAccount();
    }
  }

  void _openLogin() {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => LoginPage(service: widget.service, allowBack: true),
      ),
    );
  }

  Future<void> _openChannel() async {
    final uri = Uri.parse(SettingsPage.channelUrl);
    try {
      if (await launchUrl(uri, mode: LaunchMode.externalApplication)) return;
    } catch (_) {
      // Show a user-facing message below when no external handler is available.
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('تعذّر فتح تيليجرام على هذا الجهاز.')),
    );
  }

  void _openLocalList(LocalListMode mode) {
    Navigator.push(
      context,
      CupertinoPageRoute(builder: (_) => LocalListPage(mode: mode)),
    );
  }

  /// Opens the local profile screen (avatar + name).
  ///
  /// The faselplus profile manager is bypassed: the app has one local profile
  /// now, and its fields live in the local account.
  Future<void> _openManageProfiles() async {
    await Navigator.push(context, profileSettingsRoute());
    if (!mounted) return;
    final account = await LocalAccountStore.current();
    if (!mounted || account == null) return;
    final profile = localProfileOf(account);
    setState(() => _currentProfile = profile);
    widget.onProfileChanged?.call(profile);
  }

  /// Groups tiles on one rounded surface.
  ///
  /// This is a `Material`, not a decorated `Container`: `ListTile` paints its
  /// background and ink splash on the nearest Material ancestor, and a coloured
  /// `DecoratedBox` in between hides them — Flutter asserts against exactly that.
  Widget _buildSettingsGroup(List<Widget> children) {
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSizes.paddingMedium,
        vertical: 6,
      ),
      child: Material(
        color: const Color(0xFF1C1C1E),
        borderRadius: BorderRadius.circular(14),
        clipBehavior: Clip.antiAlias,
        child: Column(children: children),
      ),
    );
  }

  /// Small quiet heading above a group, so the page reads as sections instead
  /// of one long list.
  Widget _sectionLabel(String text) => Padding(
    padding: const EdgeInsetsDirectional.fromSTEB(
      AppSizes.paddingMedium + 4,
      14,
      AppSizes.paddingMedium + 4,
      2,
    ),
    child: Text(
      text,
      style: const TextStyle(
        color: AppColors.textMuted,
        fontSize: 11.5,
        fontWeight: FontWeight.w600,
        fontFamily: 'ThmanyahSans',
      ),
    ),
  );

  /// Switch for the local continue-watching feature. On by default.
  Widget _buildResumeSwitch() {
    return Column(
      children: [
        ListTile(
          contentPadding: const EdgeInsets.symmetric(
            horizontal: AppSizes.paddingMedium,
            vertical: 4,
          ),
          leading: Container(
            padding: const EdgeInsets.all(6),
            decoration: BoxDecoration(
              color: Colors.grey.withValues(alpha: 0.2),
              borderRadius: BorderRadius.circular(8),
            ),
            child: const Icon(
              CupertinoIcons.gobackward_15,
              color: Colors.grey,
              size: 20,
            ),
          ),
          title: const Text(
            'إكمال المشاهدة',
            style: TextStyle(fontFamily: 'ThmanyahSans', fontSize: 16),
          ),
          subtitle: const Text(
            'استئناف من آخر موضع عند إعادة فتح العنوان',
            style: TextStyle(
              fontFamily: 'ThmanyahSans',
              fontSize: 12,
              color: Colors.white54,
            ),
          ),
          // Apple's own switch, not Material's: on iOS the platform look is the
          // design, and Material's track/thumb proportions read as foreign.
          trailing: CupertinoSwitch(
            value: _resumeEnabled,
            activeTrackColor: AppColors.primary,
            onChanged: (v) async {
              setState(() => _resumeEnabled = v);
              await ResumeStore.setEnabled(v);
            },
          ),
        ),
      ],
    );
  }

  Widget _buildSettingsTile({
    required IconData icon,
    required Color iconColor, // Keep parameter for compatibility but override
    required String title,
    required VoidCallback onTap,
    String? subtitle,
    bool showDivider = true,
    Color? textColor,
  }) {
    return Column(
      children: [
        ListTile(
          dense: true,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: AppSizes.paddingMedium,
            vertical: 2,
          ),
          leading: Container(
            padding: const EdgeInsets.all(5),
            decoration: BoxDecoration(
              color: iconColor.withValues(alpha: 0.15),
              shape: BoxShape.circle,
            ),
            child: Icon(icon, color: iconColor, size: 19),
          ),
          title: Text(
            title,
            style: TextStyle(
              color: textColor ?? AppColors.onSurface,
              fontSize: 14.5,
              fontFamily: 'ThmanyahSans',
            ),
          ),
          subtitle: subtitle == null
              ? null
              : Text(
                  subtitle,
                  style: const TextStyle(
                    color: AppColors.textSecondary,
                    fontSize: 12,
                    fontFamily: 'ThmanyahSans',
                  ),
                ),
          trailing: const Icon(
            CupertinoIcons.chevron_forward,
            color: Colors.white38,
            size: 15,
          ),
          onTap: onTap,
        ),
        if (showDivider)
          const Padding(
            // Directional, so the inset always starts after the leading icon
            // instead of always sitting on the physical right.
            padding: EdgeInsetsDirectional.only(start: 56),
            child: Divider(height: 1, color: Color(0x1FFFFFFF)),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final topPad = widget.embedded
        ? MediaQuery.paddingOf(context).top + 16.0
        : 0.0;

    final content = ListView(
      physics: const AlwaysScrollableScrollPhysics(
        parent: BouncingScrollPhysics(),
      ),
      padding: EdgeInsets.only(
        top: topPad,
        bottom: AppSizes.paddingXLarge + (widget.embedded ? 80.0 : 0.0),
      ),
      children: [
        if (widget.embedded) ...[
          const Padding(
            padding: EdgeInsets.fromLTRB(
              AppSizes.paddingMedium,
              AppSizes.paddingSmall,
              AppSizes.paddingMedium,
              AppSizes.paddingMedium,
            ),
            child: Text(
              'الإعدادات',
              style: TextStyle(
                fontSize: 28,
                fontWeight: FontWeight.bold,
                color: Colors.white,
                fontFamily: 'ThmanyahSans',
              ),
            ),
          ),
        ],
        // Profile Header
        if (_currentProfile != null) ...[
          Container(
            margin: const EdgeInsets.all(AppSizes.paddingMedium),
            padding: const EdgeInsets.all(AppSizes.paddingMedium),
            decoration: BoxDecoration(
              color: const Color(0xFF1C1C1E),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              children: [
                Container(
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(color: AppColors.primary, width: 2),
                  ),
                  child: CircleAvatar(
                    backgroundImage: _currentProfile!.avatarUrl.isEmpty
                        ? null
                        : CachedNetworkImageProvider(
                            _currentProfile!.avatarUrl,
                          ),
                    radius: 35,
                    child: _currentProfile!.avatarUrl.isEmpty
                        ? const Icon(
                            CupertinoIcons.person,
                            color: Colors.white70,
                          )
                        : null,
                  ),
                ),
                const SizedBox(width: AppSizes.paddingMedium),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _currentProfile!.name,
                        style: TextStyle(
                          fontSize: AppSizes.h3,
                          fontWeight: FontWeight.bold,
                          color: AppColors.onSurface,
                        ),
                      ),
                    ],
                  ),
                ),
                if (_accountReady && !_isGuest)
                  Container(
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(AppSizes.radiusSmall),
                    ),
                    child: IconButton(
                      icon: const Icon(
                        CupertinoIcons.pencil,
                        color: Colors.white,
                      ),
                      onPressed: _openManageProfiles,
                    ),
                  ),
              ],
            ),
          ),
        ],

        _sectionLabel('المشاهدة'),
        // Watch Section
        _buildSettingsGroup([
          _buildSettingsTile(
            icon: CupertinoIcons.play_circle,
            iconColor: Colors.grey,
            title: 'متابعة المشاهدة',
            onTap: () => _openLocalList(LocalListMode.continueWatching),
          ),
          _buildSettingsTile(
            icon: CupertinoIcons.checkmark_circle,
            iconColor: Colors.grey,
            title: 'تمت مشاهدتها',
            onTap: () => _openLocalList(LocalListMode.finished),
          ),
          _buildSettingsTile(
            icon: CupertinoIcons.clock,
            iconColor: Colors.grey,
            title: 'سجل المشاهدة',
            // Local history only: the server history belongs to the
            // transport account and must not be shown.
            onTap: () => _openLocalList(LocalListMode.history),
          ),
          _buildSettingsTile(
            icon: CupertinoIcons.cloud_download,
            iconColor: Colors.grey,
            title: 'التنزيلات',
            onTap: () {
              Navigator.push(
                context,
                CupertinoPageRoute(builder: (_) => const DownloadsPage()),
              );
            },
          ),
          _buildResumeSwitch(),
        ]),

        _sectionLabel('الحساب'),
        // A guest can still use local viewing settings; only account controls
        // require an activated viewer identity.
        _buildSettingsGroup([
          if (_accountReady && _isGuest)
            _buildSettingsTile(
              icon: CupertinoIcons.person_crop_circle_badge_plus,
              iconColor: Colors.grey,
              title: 'تسجيل الدخول',
              subtitle: 'سجّل الدخول للوصول إلى إعدادات الحساب',
              onTap: _openLogin,
              showDivider: false,
            ),
          if (_accountReady && !_isGuest) ...[
            _buildSettingsTile(
              icon: CupertinoIcons.person_crop_circle_badge_plus,
              iconColor: Colors.grey,
              title: 'الملف الشخصي',
              onTap: _openManageProfiles,
            ),
            _buildSettingsTile(
              icon: CupertinoIcons.gear,
              iconColor: Colors.grey,
              title: 'إعدادات الحساب',
              onTap: () {
                Navigator.push(
                  context,
                  CupertinoPageRoute(
                    builder: (_) => const AccountSettingsPage(),
                  ),
                );
              },
              showDivider: false,
            ),
          ],
        ]),

        _sectionLabel('البيانات'),
        // Backup Section
        _buildSettingsGroup([
          _buildSettingsTile(
            icon: CupertinoIcons.archivebox,
            iconColor: Colors.grey,
            title: 'النسخة الاحتياطية',
            onTap: () {
              Navigator.push(
                context,
                CupertinoPageRoute(builder: (_) => const LocalBackupPage()),
              );
            },
            showDivider: false,
          ),
        ]),

        _sectionLabel('القناة'),
        _buildSettingsGroup([
          _buildSettingsTile(
            icon: CupertinoIcons.paperplane_fill,
            iconColor: Colors.grey,
            title: 'قناة MJ TV',
            subtitle: 'انضم إلى القناة على تيليجرام',
            showDivider: false,
            onTap: _openChannel,
          ),
        ]),

        // Only a signed-in account has a session to end.
        if (_accountReady && !_isGuest)
          _buildSettingsGroup([
            _buildSettingsTile(
              icon: CupertinoIcons.square_arrow_right,
              iconColor: Colors.grey,
              title: 'تسجيل الخروج',
              textColor: Colors.red,
              onTap: () async {
                final confirm = await showDialog<bool>(
                  context: context,
                  builder: (BuildContext context) {
                    return Directionality(
                      textDirection: TextDirection.rtl,
                      child: Dialog(
                        backgroundColor: const Color(0xFF1C1C1E),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(28),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.all(28.0),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              const Text(
                                'تسجيل الخروج',
                                style: TextStyle(
                                  color: Colors.white,
                                  fontSize: 22,
                                  fontWeight: FontWeight.bold,
                                  fontFamily: 'ThmanyahSans',
                                ),
                                textAlign: TextAlign.center,
                              ),
                              const SizedBox(height: 16),
                              const Text(
                                'هل ترغب في تسجيل الخروج من حسابك؟ ستبقى بياناتك المحفوظة على هذا الجهاز.',
                                style: TextStyle(
                                  color: Colors.white70,
                                  fontSize: 15,
                                  fontFamily: 'ThmanyahSans',
                                ),
                                textAlign: TextAlign.center,
                              ),
                              const SizedBox(height: 28),
                              Row(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceEvenly,
                                children: [
                                  Expanded(
                                    child: TextButton(
                                      style: TextButton.styleFrom(
                                        foregroundColor: Colors.red,
                                      ),
                                      onPressed: () =>
                                          Navigator.of(context).pop(true),
                                      child: const Text(
                                        'تسجيل الخروج',
                                        style: TextStyle(
                                          fontSize: 16,
                                          fontWeight: FontWeight.bold,
                                          fontFamily: 'ThmanyahSans',
                                        ),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 16),
                                  Expanded(
                                    child: TextButton(
                                      style: TextButton.styleFrom(
                                        foregroundColor: Colors.white60,
                                      ),
                                      onPressed: () =>
                                          Navigator.of(context).pop(false),
                                      child: const Text(
                                        'إلغاء',
                                        style: TextStyle(
                                          fontSize: 16,
                                          fontFamily: 'ThmanyahSans',
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                );

                if (confirm != true) return;

                if (!context.mounted) return;
                final navigator = Navigator.of(context);

                // Show loading
                showDialog(
                  context: context,
                  barrierDismissible: false,
                  builder: (ctx) => const Center(child: AppLoader()),
                );

                // Local sign-out only: the transport bridge keeps its own
                // session, so no server logout is needed here.
                await LocalAuthPath.signOut();

                if (mounted) {
                  navigator.pop(); // Close loading
                  final guest = UserProfile(
                    uuid: 'guest',
                    name: 'زائر',
                    avatarUrl: '',
                  );
                  widget.service.auth.setCurrentProfile(guest);
                  navigator.pushAndRemoveUntil(
                    MaterialPageRoute(
                      builder: (_) =>
                          HomePage(service: widget.service, profile: guest),
                    ),
                    (route) => false,
                  );
                }
              },
              showDivider: false,
            ),
          ]),

        const SizedBox(height: 24),
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: AppSizes.paddingMedium),
          child: Text(
            'هذا التطبيق مستقل.',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: AppColors.textSecondary,
              fontFamily: 'ThmanyahSans',
              fontSize: 12,
            ),
          ),
        ),
        const SizedBox(height: 32),
      ],
    );

    if (widget.embedded) {
      return content;
    }

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) {
          Navigator.of(context).pop(_currentProfile);
        }
      },
      child: Scaffold(
        backgroundColor: AppColors.background,
        appBar: AppBar(
          backgroundColor: AppColors.background,
          automaticallyImplyLeading: false,
          title: const Text('الإعدادات'),
          centerTitle: true,
          leading: AppBackButton(
            onPressed: () => Navigator.pop(context, _currentProfile),
          ),
        ),
        // Centred column: settings rows stay a comfortable width on a tablet.
        body: ContentColumn(maxWidth: 720, child: content),
      ),
    );
  }
}
