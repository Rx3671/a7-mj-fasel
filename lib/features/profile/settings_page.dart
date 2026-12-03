import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:fasel_plus/core/utils/top_notification.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:fasel_plus/core/theme/design_system.dart';
import 'package:fasel_plus/core/widgets/content_column.dart';
import 'package:fasel_plus/core/widgets/app_loader.dart';
import 'package:fasel_plus/core/widgets/update_dialog.dart';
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
import 'package:fasel_plus/services/subscription_access.dart';
import 'package:fasel_plus/services/subscription_status_service.dart';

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

  bool _checkingUpdate = false;
  String _appVersion = '';

  final SubscriptionStatusService _subscriptionService =
      SubscriptionStatusService();
  SubscriptionSnapshot? _subscription;
  bool _loadingSubscription = true;

  static final RegExp _codePattern = RegExp(r'^MJ-[A-Z0-9]{5}-[A-Z0-9]{5}$');

  @override
  void initState() {
    super.initState();
    _currentProfile = widget.profile;
    _loadResumeFlag();
    _loadLocalAccount();
    _loadAppVersion();
    _loadSubscription();
  }

  Future<void> _loadSubscription() async {
    if (mounted) setState(() => _loadingSubscription = true);
    final snapshot = await _subscriptionService.load();
    if (!mounted) return;
    setState(() {
      _subscription = snapshot;
      _loadingSubscription = false;
    });
  }

  @override
  void dispose() {
    _subscriptionService.close();
    super.dispose();
  }

  Future<void> _loadAppVersion() async {
    final version = await UpdateService.instance.currentVersion();
    if (mounted && version.isNotEmpty) {
      setState(() => _appVersion = version);
    }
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

  /// Manual update check: always asks the published manifest and reports the
  /// result — an update dialog when a newer build exists, otherwise a toast.
  Future<void> _checkForUpdates() async {
    if (_checkingUpdate) return;
    setState(() => _checkingUpdate = true);
    final manifest = await UpdateService.instance.checkNow();
    if (!mounted) return;
    setState(() => _checkingUpdate = false);

    if (manifest == null) {
      TopNotification.show(
        context,
        title: 'التحديثات',
        message: 'تعذّر التحقق من التحديثات، تحقق من الاتصال',
        type: NotificationType.error,
      );
      return;
    }

    final currentBuild = await UpdateService.instance.currentBuild();
    if (!mounted) return;

    if (manifest.build > currentBuild) {
      await UpdateService.instance.markNotified(manifest);
      if (!mounted) return;
      await showAppUpdateDialog(context, manifest);
    } else {
      TopNotification.show(
        context,
        title: 'التحديثات',
        message: 'أنت على أحدث إصدار (${manifest.version})',
        type: NotificationType.success,
      );
    }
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

  /// Authorship plate shown at the very bottom, under sign out.
  ///
  /// No gold anywhere: the accent belongs to actions, not to a signature. It is
  /// built from the neutral steps the rest of the app already uses — the raised
  /// surface, the standard border, white type — so it sits inside the palette
  /// instead of competing with it.
  Widget _buildCreditBadge() {
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSizes.paddingMedium,
        vertical: AppSizes.paddingSmall,
      ),
      child: Container(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(AppRadius.md),
          color: AppColors.surfaceElevated,
          border: Border.all(color: AppColors.border),
        ),
        child: Column(
          children: [
            Row(
              children: [
                // Seal: plain white mark, no accent colour.
                Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: Colors.white.withValues(alpha: 0.10),
                    border: Border.all(
                      color: Colors.white.withValues(alpha: 0.22),
                    ),
                  ),
                  child: const Icon(
                    CupertinoIcons.checkmark_seal_fill,
                    size: 16,
                    color: AppColors.textPrimary,
                  ),
                ),
                const SizedBox(width: 12),
                const Expanded(
                  child: Text(
                    // The store mark sits on the credit line, not on the button.
                    'تم تطويره من قبل متجر A7',
                    textAlign: TextAlign.right,
                    style: TextStyle(
                      color: AppColors.textPrimary,
                      fontSize: 13,
                      height: 1.5,
                      fontWeight: FontWeight.w700,
                      fontFamily: 'ThmanyahSans',
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),

            // Hairline in white, fading at both ends.
            Container(
              height: 1,
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: [
                    Colors.transparent,
                    Colors.white.withValues(alpha: 0.20),
                    Colors.transparent,
                  ],
                ),
              ),
            ),
            const SizedBox(height: 10),

            // Build signature.
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  CupertinoIcons.hammer_fill,
                  size: 11,
                  color: AppColors.textSecondary,
                ),
                const SizedBox(width: 7),
                Text(
                  'build by MJEED',
                  textDirection: TextDirection.ltr,
                  style: TextStyle(
                    color: AppColors.textPrimary.withValues(alpha: 0.88),
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 1.8,
                    fontFamily: 'ThmanyahSans',
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),

            // Contact the developer on WhatsApp.
            SizedBox(
              width: double.infinity,
              height: 38,
              child: OutlinedButton.icon(
                onPressed: _openDeveloperWhatsApp,
                icon: const Icon(
                  CupertinoIcons.chat_bubble_text,
                  size: 15,
                  color: AppColors.textPrimary,
                ),
                label: const Text(
                  // The mark belongs to the credit line above, not this button.
                  'المتجر',
                  style: TextStyle(
                    color: AppColors.textPrimary,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    fontFamily: 'ThmanyahSans',
                  ),
                ),
                style: OutlinedButton.styleFrom(
                  side: BorderSide(
                    color: Colors.white.withValues(alpha: 0.22),
                  ),
                  shape: const StadiumBorder(),
                  padding: EdgeInsets.zero,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Support contact for the store's customers.
  static const String developerWhatsAppUrl =
      'https://web.whatsapp.com/send/?phone=966563888398&text&type=phone_number&app_absent=0';

  Future<void> _openDeveloperWhatsApp() async {
    final uri = Uri.parse(developerWhatsAppUrl);
    try {
      if (await canLaunchUrl(uri)) {
        await launchUrl(uri, mode: LaunchMode.externalApplication);
        return;
      }
    } catch (_) {
      // Fall through to the notice below.
    }
    if (!mounted) return;
    TopNotification.show(
      context,
      title: 'واتساب',
      message: 'تعذّر فتح واتساب على هذا الجهاز',
      type: NotificationType.error,
    );
  }

  /// Subscription status + end date, with the renew action under them.
  ///
  /// Renew is disabled while the server reports an active subscription and
  /// enabled once it expires (or when there is none). Pressing it asks for the
  /// renewal code instead of calling the server for anything else.
  Widget _buildSubscriptionCard() {
    final snapshot = _subscription;
    final loading = _loadingSubscription && snapshot == null;
    final active = snapshot?.isActive ?? false;
    final canRenew = !loading && (snapshot?.canRenew ?? true);
    final statusColor = active
        ? Colors.green
        : snapshot?.status == SubscriptionStatus.expired
        ? Colors.orange
        : Colors.grey;
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSizes.paddingMedium,
        vertical: AppSizes.paddingSmall,
      ),
      child: Container(
        padding: const EdgeInsets.all(AppSizes.paddingMedium),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(AppRadius.md),
          color: AppColors.surfaceElevated,
          border: Border.all(color: AppColors.border),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(
                  CupertinoIcons.creditcard,
                  size: 18,
                  color: AppColors.textPrimary,
                ),
                const SizedBox(width: 10),
                const Expanded(
                  child: Text(
                    'الاشتراك',
                    style: TextStyle(
                      color: AppColors.textPrimary,
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      fontFamily: 'ThmanyahSans',
                    ),
                  ),
                ),
                if (loading)
                  const AppLoader(size: AppLoader.tiny, centered: false)
                else
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: statusColor.withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(
                        color: statusColor.withValues(alpha: 0.5),
                      ),
                    ),
                    child: Text(
                      snapshot?.statusLabel ?? 'غير معروف',
                      style: TextStyle(
                        color: statusColor,
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        fontFamily: 'ThmanyahSans',
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Icon(
                  CupertinoIcons.time,
                  size: 15,
                  color: AppColors.textSecondary,
                ),
                const SizedBox(width: 8),
                Text(
                  'تاريخ الانتهاء',
                  style: TextStyle(
                    color: AppColors.textSecondary,
                    fontSize: 13,
                    fontFamily: 'ThmanyahSans',
                  ),
                ),
                const Spacer(),
                Text(
                  loading ? '…' : snapshot?.expiresLabel ?? '—',
                  textDirection: TextDirection.ltr,
                  style: const TextStyle(
                    color: AppColors.textPrimary,
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    fontFamily: 'ThmanyahSans',
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            SizedBox(
              height: 40,
              child: FilledButton.icon(
                onPressed: canRenew ? _openRenewDialog : null,
                icon: const Icon(CupertinoIcons.refresh, size: 16),
                label: const Text(
                  'تجديد الاشتراك',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    fontFamily: 'ThmanyahSans',
                  ),
                ),
                style: FilledButton.styleFrom(
                  backgroundColor: AppColors.primary,
                  disabledBackgroundColor: Colors.white.withValues(alpha: 0.08),
                  disabledForegroundColor: AppColors.textSecondary.withValues(
                    alpha: 0.6,
                  ),
                  shape: const StadiumBorder(),
                ),
              ),
            ),
            if (active) ...[
              const SizedBox(height: 8),
              Text(
                'التجديد يتاح عند انتهاء الاشتراك الحالي.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: AppColors.textSecondary,
                  fontSize: 11.5,
                  fontFamily: 'ThmanyahSans',
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  /// Asks for the renewal code, validates its shape locally, then redeems it.
  Future<void> _openRenewDialog() async {
    final user = await _subscriptionService.user();
    if (!mounted) return;
    if (user == null) {
      TopNotification.show(
        context,
        title: 'الاشتراك',
        message: 'سجّل الدخول أولًا لتجديد الاشتراك.',
        type: NotificationType.error,
      );
      return;
    }
    final controller = TextEditingController();
    var checking = false;
    String? error;
    final renewed = await showDialog<bool>(
      context: context,
      barrierDismissible: true,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) {
          Future<void> submit() async {
            if (checking) return;
            final code = controller.text.trim().toUpperCase();
            if (!_codePattern.hasMatch(code)) {
              setDialogState(
                () => error = 'صيغة الكود غير صحيحة. المثال: MJ-ABCDE-12345.',
              );
              return;
            }
            setDialogState(() {
              checking = true;
              error = null;
            });
            final snapshot = await _subscriptionService.redeem(user, code);
            if (!dialogContext.mounted) return;
            if (snapshot.status == SubscriptionStatus.active) {
              Navigator.of(dialogContext).pop(true);
              return;
            }
            setDialogState(() {
              checking = false;
              error = switch (snapshot.status) {
                SubscriptionStatus.invalidCode =>
                  'الكود غير صالح أو سبق استخدامه.',
                SubscriptionStatus.otherDevice =>
                  'الحساب مفعّل على جهاز آخر.',
                SubscriptionStatus.required => 'لم يُعثر على اشتراك لهذا الحساب.',
                _ => 'تعذّر التحقق من الكود. تحقق من الاتصال وحاول مرة أخرى.',
              };
            });
          }

          return Directionality(
            textDirection: TextDirection.rtl,
            child: AlertDialog(
              title: const Text('تجديد الاشتراك'),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text(
                    'أدخل كود التجديد للمتابعة.',
                    style: TextStyle(fontSize: 13),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: controller,
                    enabled: !checking,
                    autofocus: true,
                    textDirection: TextDirection.ltr,
                    autocorrect: false,
                    enableSuggestions: false,
                    maxLength: 15,
                    decoration: InputDecoration(
                      hintText: 'MJ-XXXXX-XXXXX',
                      labelText: 'كود التجديد',
                      counterText: '',
                      errorText: error,
                    ),
                    onSubmitted: (_) => submit(),
                  ),
                  if (checking) const LinearProgressIndicator(),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: checking
                      ? null
                      : () => Navigator.of(dialogContext).pop(false),
                  child: const Text('إلغاء'),
                ),
                FilledButton(
                  onPressed: checking ? null : submit,
                  child: const Text('تجديد'),
                ),
              ],
            ),
          );
        },
      ),
    );
    controller.dispose();
    if (!mounted) return;
    if (renewed == true) {
      await _loadSubscription();
      if (!mounted) return;
      TopNotification.show(
        context,
        title: 'الاشتراك',
        message: 'تم تجديد الاشتراك بنجاح.',
        type: NotificationType.success,
      );
    }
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

    final content = RefreshIndicator(
      onRefresh: _loadSubscription,
      color: AppColors.primary,
      child: ListView(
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

            // Subscription status, end date and the renew action.
            _buildSubscriptionCard(),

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

            // App Section
            _buildSettingsGroup([
              ListTile(
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: AppSizes.paddingMedium,
                  vertical: 4,
                ),
                leading: Container(
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(
                    color: AppColors.primary.withValues(alpha: 0.15),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(
                    CupertinoIcons.arrow_down_circle,
                    color: AppColors.primary,
                    size: 22,
                  ),
                ),
                title: const Text(
                  'التحقق من التحديثات',
                  style: TextStyle(
                    color: AppColors.onSurface,
                    fontSize: AppSizes.bodyLarge,
                  ),
                ),
                subtitle: Text(
                  _appVersion.isEmpty
                      ? 'آخر إصدار من المتجر'
                      : 'الإصدار $_appVersion',
                  style: const TextStyle(
                    color: Colors.white54,
                    fontSize: 12,
                    fontFamily: 'ThmanyahSans',
                  ),
                ),
                trailing: _checkingUpdate
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: AppLoader(
                          size: AppLoader.tiny,
                          centered: false,
                        ),
                      )
                    : const Icon(
                        CupertinoIcons.chevron_forward,
                        color: Colors.white38,
                        size: 18,
                      ),
                onTap: _checkForUpdates,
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

            // Craft credit — the closing note of the page, under sign out.
            _buildCreditBadge(),

            const SizedBox(height: 32),
          ],
      ),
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
