import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:fasel_plus/core/theme/design_system.dart';
import 'package:fasel_plus/core/widgets/content_column.dart';
import 'package:fasel_plus/core/widgets/app_loader.dart';
import 'package:cached_network_image/cached_network_image.dart';

import 'package:fasel_plus/features/profile/account_settings_page.dart';
import 'package:fasel_plus/core/constants/app_constants.dart';
import 'package:fasel_plus/features/profile/downloads_page.dart';
import 'package:fasel_plus/features/profile/login_page.dart';
import 'package:fasel_plus/core/models/domain_models.dart';
import 'package:fasel_plus/features/profile/profile_settings_page.dart';
import 'package:fasel_plus/services/services.dart';
import 'package:fasel_plus/core/widgets/app_back_button.dart';
import 'package:fasel_plus/features/profile/contact_page.dart';
import 'package:fasel_plus/features/profile/request_content_page.dart';
import 'package:fasel_plus/features/profile/local_list_page.dart';
import 'package:fasel_plus/services/local_backup_service.dart';
import 'package:fasel_plus/core/utils/top_notification.dart';

class SettingsPage extends StatefulWidget {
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

  @override
  void initState() {
    super.initState();
    _currentProfile = widget.profile;
    _loadResumeFlag();
    _loadLocalAccount();
  }

  bool _resumeEnabled = true;


  Future<void> _loadResumeFlag() async {
    final on = await ResumeStore.isEnabled();
    if (mounted) setState(() => _resumeEnabled = on);
  }

  /// The header shows the local account (name + avatar), never the transport
  /// one.
  Future<void> _loadLocalAccount() async {
    final account = await LocalAccountStore.current();
    if (!mounted || account == null) return;
    setState(() {
      _currentProfile = UserProfile(
        uuid: 'local',
        name: account.name,
        avatarUrl: account.avatarUrl,
      );
    });
  }

  @override
  void didUpdateWidget(SettingsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.profile != widget.profile) {
      setState(() {
        _currentProfile = widget.profile;
      });
    }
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
        vertical: AppSizes.paddingSmall,
      ),
      child: Material(
        color: const Color(0xFF1C1C1E),
        borderRadius: BorderRadius.circular(12),
        clipBehavior: Clip.antiAlias,
        child: Column(children: children),
      ),
    );
  }

  /// Switch for the local continue-watching feature. On by default.
  Widget _buildResumeSwitch() {    return Column(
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

  /// Manual command for the protected on-device backup.
  ///
  /// The backup also runs automatically on launch and when the home screen
  /// opens; this is the explicit, always-available command so the viewer never
  /// depends on those hooks. Restore only fills records newer than the local
  /// ones, so it cannot roll back fresher progress.
  Future<void> _runBackup({required bool restore}) async {
    if (mounted) setState(() => _backupBusy = true);
    try {
      if (restore) {
        await LocalBackupService.instance.restoreNow();
      } else {
        await LocalBackupService.instance.backupNow();
      }
      if (!mounted) return;
      TopNotification.show(
        context,
        title: 'النسخة الاحتياطية',
        message: restore
            ? 'تمت استعادة البيانات المحلية المحمية'
            : 'تم إنشاء نسخة احتياطية محمية على هذا الجهاز',
        type: NotificationType.success,
      );
    } catch (_) {
      if (!mounted) return;
      TopNotification.show(
        context,
        title: 'النسخة الاحتياطية',
        message: 'تعذّر إكمال العملية، حاول مرة أخرى',
        type: NotificationType.error,
      );
    } finally {
      if (mounted) setState(() => _backupBusy = false);
    }
  }

  bool _backupBusy = false;

  Widget _buildSettingsTile({
    required IconData icon,
    required Color iconColor, // Keep parameter for compatibility but override
    required String title,
    required VoidCallback onTap,
    bool showDivider = true,
    Color? textColor,
  }) {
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
              color: iconColor.withValues(alpha: 0.15),
              shape: BoxShape.circle,
            ),
            child: Icon(icon, color: iconColor, size: 22),
          ),
          title: Text(
            title,
            style: TextStyle(
              color: textColor ?? AppColors.onSurface,
              fontSize: AppSizes.bodyLarge,
            ),
          ),
          trailing: const Icon(
            CupertinoIcons.chevron_forward,
            color: Colors.white38,
            size: 18,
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
                        backgroundImage: CachedNetworkImageProvider(
                          _currentProfile!.avatarUrl,
                        ),
                        radius: 35,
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
                    Container(
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(
                          AppSizes.radiusSmall,
                        ),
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
                title: 'التحميلات',
                onTap: () {
                  Navigator.push(
                    context,
                    CupertinoPageRoute(builder: (_) => const DownloadsPage()),
                  );
                },
              ),
              _buildResumeSwitch(),
            ]),

            // Profile Section
            _buildSettingsGroup([
              _buildSettingsTile(
                icon: CupertinoIcons.person_crop_circle_badge_plus,
                iconColor: Colors.grey,
                title: 'البروفايل',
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
            ]),

            // Backup Section
            _buildSettingsGroup([
              _buildSettingsTile(
                icon: CupertinoIcons.archivebox,
                iconColor: Colors.grey,
                title: _backupBusy
                    ? 'جارٍ إنشاء النسخة…'
                    : 'إنشاء نسخة احتياطية الآن',
                onTap: _backupBusy
                    ? () {}
                    : () => _runBackup(restore: false),
              ),
              _buildSettingsTile(
                icon: CupertinoIcons.arrow_counterclockwise,
                iconColor: Colors.grey,
                title: 'استعادة من النسخة المحلية',
                onTap: _backupBusy
                    ? () {}
                    : () => _runBackup(restore: true),
                showDivider: false,
              ),
            ]),

            // Support Section
            _buildSettingsGroup([
              _buildSettingsTile(
                icon: CupertinoIcons.chat_bubble_2,
                iconColor: Colors.grey,
                title: 'تواصل معنا',
                onTap: () {
                  Navigator.push(
                    context,
                    CupertinoPageRoute(builder: (_) => const ContactPage()),
                  );
                },
              ),
              _buildSettingsTile(
                icon: CupertinoIcons.plus_app,
                iconColor: Colors.grey,
                title: 'طلب مسلسل أو فيلم',
                showDivider: false,
                onTap: () {
                  Navigator.push(
                    context,
                    CupertinoPageRoute(
                      builder: (_) => const RequestContentPage(),
                    ),
                  );
                },
              ),
            ]),


            // Sign Out Section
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
                                  'هل أنت متأكد من أنك تريد تسجيل الخروج؟',
                                  style: TextStyle(
                                    color: Colors.white70,
                                    fontSize: 15,
                                    fontFamily: 'ThmanyahSans',
                                  ),
                                  textAlign: TextAlign.center,
                                ),
                                const SizedBox(height: 28),
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                                  children: [
                                    Expanded(
                                      child: TextButton(
                                        style: TextButton.styleFrom(
                                          foregroundColor: Colors.red,
                                        ),
                                        onPressed: () => Navigator.of(context).pop(true),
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
                                        onPressed: () => Navigator.of(context).pop(false),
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
                    navigator.pushAndRemoveUntil(
                      MaterialPageRoute(builder: (_) => const LoginPage()),
                      (route) => false,
                    );
                  }
                },
                showDivider: false,
              ),
            ]),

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
