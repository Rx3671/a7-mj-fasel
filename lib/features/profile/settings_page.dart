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
import 'package:fasel_plus/features/profile/home_customization_page.dart';
import 'package:fasel_plus/services/services.dart';
import 'package:fasel_plus/core/widgets/app_back_button.dart';
import 'package:fasel_plus/features/profile/widgets/settings_primitives.dart';
import 'package:fasel_plus/features/profile/local_list_page.dart';
import 'package:fasel_plus/features/profile/local_backup_page.dart';
import 'package:url_launcher/url_launcher.dart';

class SettingsPage extends StatefulWidget {
  static const String channelUrl = 'https://t.me/mjtvapp';

  final FaselService service;
  final UserProfile? profile;
  final bool embedded;
  final ValueChanged<UserProfile>? onProfileChanged;
  final List<SliderSection> homeSections;

  const SettingsPage({
    super.key,
    required this.service,
    this.profile,
    this.embedded = false,
    this.onProfileChanged,
    this.homeSections = const <SliderSection>[],
  });

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  late UserProfile? _currentProfile;
  bool _isGuest = false;
  bool _accountReady = false;

  String? get _accountRequiredHint => !_accountReady
      ? 'نتأكد من حسابك…'
      : _isGuest
      ? 'سجّل الدخول عشان تفتح هالقائمة.'
      : null;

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
          ? UserProfile(uuid: 'guest', name: 'ضيف', avatarUrl: '')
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
      const SnackBar(content: Text('ما قدرنا نفتح تيليجرام على هذا الجهاز.')),
    );
  }

  void _openLocalList(LocalListMode mode) {
    Navigator.push(
      context,
      CupertinoPageRoute(builder: (_) => LocalListPage(mode: mode)),
    );
  }

  void _openHomeCustomization() {
    Navigator.push(
      context,
      CupertinoPageRoute(
        builder: (_) => HomeCustomizationPage(
          service: widget.service,
          sections: widget.homeSections,
        ),
      ),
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

  /// Keeps related settings on one quiet surface while retaining ListTile ink.
  Widget _buildSettingsGroup(List<Widget> children) =>
      SettingsPanel(children: children);

  /// Gives each group a clear scan point without adding another enclosing card.
  Widget _sectionLabel(String text) => SettingsSectionHeading(title: text);

  /// Switch for the local continue-watching feature. On by default.
  Widget _buildResumeSwitch() {
    final enabled = _accountReady && !_isGuest;
    return Column(
      children: [
        ListTile(
          enabled: enabled,
          minVerticalPadding: 7,
          contentPadding: const EdgeInsetsDirectional.fromSTEB(14, 3, 14, 3),
          leading: Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: AppColors.surfaceElevated,
              borderRadius: BorderRadius.circular(AppSizes.radiusSmall),
            ),
            alignment: Alignment.center,
            child: Icon(
              CupertinoIcons.gobackward_15,
              color: enabled ? AppColors.primaryMuted : AppColors.textSecondary,
              size: 18,
            ),
          ),
          title: Text(
            'إكمال المشاهدة',
            style: TextStyle(
              fontFamily: 'ThmanyahSans',
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: enabled ? AppColors.textPrimary : AppColors.textSecondary,
            ),
          ),
          subtitle: Text(
            enabled
                ? 'كمّل من آخر نقطة وقفت عندها لما ترجع.'
                : 'سجّل الدخول عشان تتابع من آخر نقطة.',
            style: const TextStyle(
              fontFamily: 'ThmanyahSans',
              fontSize: 11.5,
              height: 1.35,
              color: AppColors.textSecondary,
            ),
          ),
          trailing: CupertinoSwitch(
            value: _resumeEnabled,
            activeTrackColor: AppColors.primary,
            onChanged: enabled
                ? (v) async {
                    setState(() => _resumeEnabled = v);
                    await ResumeStore.setEnabled(v);
                  }
                : null,
          ),
        ),
      ],
    );
  }

  Widget _buildSettingsTile({
    required IconData icon,
    required Color
    iconColor, // Kept at call sites; the shared row owns icon tint.
    required String title,
    required VoidCallback? onTap,
    String? subtitle,
    bool showDivider = true,
    Color? textColor,
  }) => SettingsNavigationRow(
    icon: icon,
    title: title,
    subtitle: subtitle,
    onTap: onTap,
    showDivider: showDivider,
    destructive: textColor == Colors.red,
    iconColor: onTap == null ? AppColors.textSecondary : iconColor,
    textColor: textColor,
  );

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
        if (widget.embedded)
          const SettingsPageIntro(
            title: 'الإعدادات',
            description: 'عدّل إعدادات المشاهدة والحساب من هنا.',
            icon: CupertinoIcons.slider_horizontal_3,
          ),
        if (_currentProfile != null)
          Container(
            margin: const EdgeInsetsDirectional.fromSTEB(16, 0, 16, 4),
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(AppSizes.radiusLarge),
              border: Border.all(color: AppColors.border),
            ),
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(2),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: AppColors.primaryMuted.withValues(alpha: 0.7),
                      width: 1.5,
                    ),
                  ),
                  child: CircleAvatar(
                    backgroundColor: AppColors.surfaceElevated,
                    backgroundImage: _currentProfile!.avatarUrl.isEmpty
                        ? null
                        : CachedNetworkImageProvider(
                            _currentProfile!.avatarUrl,
                          ),
                    radius: 27,
                    child: _currentProfile!.avatarUrl.isEmpty
                        ? const Icon(
                            CupertinoIcons.person_fill,
                            color: AppColors.primaryMuted,
                            size: 22,
                          )
                        : null,
                  ),
                ),
                const SizedBox(width: 13),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'ملفك',
                        style: TextStyle(
                          color: AppColors.textSecondary,
                          fontFamily: 'ThmanyahSans',
                          fontSize: 11,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        _currentProfile!.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: AppColors.textPrimary,
                          fontSize: 17,
                          height: 1.25,
                          fontWeight: FontWeight.w700,
                          fontFamily: 'ThmanyahSans',
                        ),
                      ),
                      const SizedBox(height: 7),
                      SettingsStatePill(
                        label: !_accountReady
                            ? 'نتأكد من حسابك'
                            : _isGuest
                            ? 'ضيف'
                            : 'حساب فاصل+',
                        icon: !_accountReady
                            ? CupertinoIcons.clock
                            : _isGuest
                            ? CupertinoIcons.person
                            : CupertinoIcons.checkmark_seal,
                      ),
                    ],
                  ),
                ),
                if (_accountReady && !_isGuest)
                  IconButton(
                    tooltip: 'تعديل الملف الشخصي',
                    constraints: const BoxConstraints.tightFor(
                      width: 44,
                      height: 44,
                    ),
                    style: IconButton.styleFrom(
                      backgroundColor: AppColors.surfaceElevated,
                      foregroundColor: AppColors.textPrimary,
                    ),
                    icon: const Icon(CupertinoIcons.pencil, size: 17),
                    onPressed: _openManageProfiles,
                  ),
              ],
            ),
          ),

        if (_accountReady) ...[
          _sectionLabel('الحساب'),
          // Guests can sign in here; active accounts can edit their profile.
          _buildSettingsGroup([
            if (_isGuest)
              _buildSettingsTile(
                icon: CupertinoIcons.person_crop_circle_badge_plus,
                iconColor: Colors.grey,
                title: 'تسجيل الدخول',
                subtitle: 'سجّل الدخول عشان تدير حسابك.',
                onTap: _openLogin,
                showDivider: false,
              ),
            if (!_isGuest) ...[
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
        ],

        _sectionLabel('المشاهدة'),
        // Watch Section
        _buildSettingsGroup([
          _buildSettingsTile(
            icon: CupertinoIcons.play_circle,
            iconColor: Colors.grey,
            title: 'متابعة المشاهدة',
            subtitle: _accountRequiredHint,
            onTap: _accountReady && !_isGuest
                ? () => _openLocalList(LocalListMode.continueWatching)
                : null,
          ),
          _buildSettingsTile(
            icon: CupertinoIcons.checkmark_circle,
            iconColor: Colors.grey,
            title: 'تمت مشاهدتها',
            subtitle: _accountRequiredHint,
            onTap: _accountReady && !_isGuest
                ? () => _openLocalList(LocalListMode.finished)
                : null,
          ),
          _buildSettingsTile(
            icon: CupertinoIcons.clock,
            iconColor: Colors.grey,
            title: 'سجل المشاهدة',
            subtitle: _accountRequiredHint,
            // Local history only: the server history belongs to the
            // transport account and must not be shown.
            onTap: _accountReady && !_isGuest
                ? () => _openLocalList(LocalListMode.history)
                : null,
          ),
          _buildSettingsTile(
            icon: CupertinoIcons.cloud_download,
            iconColor: Colors.grey,
            title: 'التنزيلات',
            subtitle: _accountRequiredHint,
            onTap: _accountReady && !_isGuest
                ? () {
                    Navigator.push(
                      context,
                      CupertinoPageRoute(builder: (_) => const DownloadsPage()),
                    );
                  }
                : null,
          ),
          _buildResumeSwitch(),
        ]),

        _sectionLabel('الواجهة الرئيسية'),
        _buildSettingsGroup([
          _buildSettingsTile(
            icon: CupertinoIcons.slider_horizontal_3,
            iconColor: Colors.white70,
            title: 'تخصيص الواجهة الرئيسية',
            subtitle: 'اختر الأقسام اللي تبيها في الصفحة الرئيسية.',
            showDivider: false,
            onTap: _openHomeCustomization,
          ),
        ]),

        _sectionLabel('البيانات والدعم'),
        _buildSettingsGroup([
          _buildSettingsTile(
            icon: CupertinoIcons.archivebox,
            iconColor: Colors.grey,
            title: 'النسخة الاحتياطية',
            subtitle: !_accountReady
                ? _accountRequiredHint
                : _isGuest
                ? 'سجّل الدخول عشان تستخدم النسخة الاحتياطية.'
                : null,
            onTap: _accountReady && !_isGuest
                ? () {
                    Navigator.push(
                      context,
                      CupertinoPageRoute(
                        builder: (_) => const LocalBackupPage(),
                      ),
                    );
                  }
                : null,
          ),
          _buildSettingsTile(
            icon: CupertinoIcons.paperplane_fill,
            iconColor: Colors.grey,
            title: 'قناة MJTV',
            subtitle: 'تابع قناة MJTV على تيليجرام.',
            showDivider: false,
            onTap: _openChannel,
          ),
        ]),

        // Only a signed-in account has a session to end.
        if (_accountReady && !_isGuest)
          _buildSettingsGroup([
            _buildSettingsTile(
              icon: CupertinoIcons.square_arrow_right,
              iconColor: AppColors.accent,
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
                                'تبي تسجّل خروجك؟ بياناتك بتبقى محفوظة على هذا الجهاز.',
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
                    name: 'ضيف',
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
            'فاصل+ تطبيق مستقل عن موقع فاصل.',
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
