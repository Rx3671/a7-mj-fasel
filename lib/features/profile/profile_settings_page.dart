import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import 'package:fasel_plus/core/models/domain_models.dart';
import 'package:fasel_plus/core/theme/design_system.dart';
import 'package:fasel_plus/core/utils/top_notification.dart';
import 'package:fasel_plus/core/widgets/app_cached_image.dart';
import 'package:fasel_plus/core/widgets/tv_text_field.dart';
import 'package:fasel_plus/features/profile/avatar_picker_sheet.dart';
import 'package:fasel_plus/features/profile/widgets/settings_primitives.dart';
import 'package:fasel_plus/services/services.dart';

/// Local profile settings: avatar and profile name.
///
/// Split from the account screen on purpose — the account holds credentials
/// (e-mail, password), this holds what is shown in the app. Both edit the same
/// local account record; nothing here touches the transport account.
class ProfileSettingsPage extends StatefulWidget {
  const ProfileSettingsPage({super.key});

  @override
  State<ProfileSettingsPage> createState() => _ProfileSettingsPageState();
}

class _ProfileSettingsPageState extends State<ProfileSettingsPage> {
  LocalAccount? _account;
  bool _busy = false;
  final _name = TextEditingController();
  String _avatar = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final account = await LocalAccountStore.current();
    if (!mounted) return;
    setState(() {
      _account = account;
      _name.text = account?.name ?? '';
      _avatar = account?.avatarUrl ?? '';
    });
  }

  /// Opens the avatar sheet and saves the chosen image immediately.
  ///
  /// The old flow pushed the whole avatar screen (which also asks for a name)
  /// just to change a picture; here the images appear in place and one tap is
  /// the entire edit.
  Future<void> _pickAvatar() async {
    final chosen = await showAvatarPickerSheet(
      context,
      currentAvatarUrl: _avatar,
    );
    if (!mounted || chosen == null || chosen.isEmpty) return;
    setState(() => _avatar = chosen);
    await _save();
  }

  Future<void> _save() async {
    if (_busy) return;
    setState(() => _busy = true);
    final error = await LocalAccountStore.updateProfile(
      name: _name.text,
      avatarUrl: _avatar,
    );
    if (!mounted) return;
    setState(() => _busy = false);

    TopNotification.show(
      context,
      title: error == null ? 'تم' : 'تنبيه',
      message: error ?? 'تم حفظ التغييرات.',
      type: error == null ? NotificationType.success : NotificationType.error,
    );
    if (error == null) await _load();
  }

  @override
  Widget build(BuildContext context) {
    final account = _account;
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: AppColors.background,
        appBar: AppBar(
          backgroundColor: AppColors.background,
          elevation: 0,
          centerTitle: true,
          title: const Text(
            'الملف الشخصي',
            style: TextStyle(fontFamily: 'ThmanyahSans', fontSize: 18),
          ),
        ),
        body: account == null
            ? const Center(
                child: Text(
                  'ما لقينا حساب مسجّل.',
                  style: TextStyle(color: Colors.white54),
                ),
              )
            : Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 560),
                  child: ListView(
                    padding: const EdgeInsets.all(24),
                    children: [
                      const SettingsPageIntro(
                        title: 'صورتك واسم البروفايل',
                        description:
                            'عدّل الاسم والصورة اللي تظهر لك داخل التطبيق.',
                        icon: CupertinoIcons.person_crop_circle,
                        padding: EdgeInsets.only(bottom: 16),
                      ),
                      Center(
                        child: GestureDetector(
                          onTap: _pickAvatar,
                          child: CircleAvatar(
                            radius: 52,
                            backgroundColor: AppColors.surface,
                            child: _avatar.isEmpty
                                ? const Icon(
                                    CupertinoIcons.person,
                                    size: 44,
                                    color: Colors.white38,
                                  )
                                : ClipOval(
                                    child: AppCachedImage(
                                      imageUrl: _avatar,
                                      width: 104,
                                      height: 104,
                                    ),
                                  ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Center(
                        child: TextButton(
                          onPressed: _pickAvatar,
                          child: const Text(
                            'غيّر صورتك الشخصية',
                            style: TextStyle(color: AppColors.primary),
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      const Padding(
                        padding: EdgeInsets.only(bottom: 8),
                        child: Text(
                          'اسم البروفايل',
                          style: TextStyle(
                            color: AppColors.textSecondary,
                            fontSize: 13,
                          ),
                        ),
                      ),
                      TVTextField(
                        controller: _name,
                        placeholder: 'اسم البروفايل',
                        icon: CupertinoIcons.person,
                      ),
                      const SizedBox(height: 20),
                      SizedBox(
                        height: 50,
                        child: ElevatedButton(
                          onPressed: _busy ? null : _save,
                          style: ElevatedButton.styleFrom(
                            backgroundColor: AppColors.primary,
                            foregroundColor: Colors.black,
                            disabledBackgroundColor: AppColors.surface,
                            shape: const StadiumBorder(),
                          ),
                          child: const Text(
                            'حفظ',
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 15,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
      ),
    );
  }
}

/// Convenience builder for callers that only want a route.
Route<void> profileSettingsRoute() =>
    CupertinoPageRoute(builder: (_) => const ProfileSettingsPage());

/// Small helper used by the settings list to keep a typed profile object.
UserProfile localProfileOf(LocalAccount account) => UserProfile(
  uuid: 'local',
  name: account.name,
  avatarUrl: account.avatarUrl,
);
