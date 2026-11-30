import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import 'package:fasel_plus/core/theme/design_system.dart';
import 'package:fasel_plus/core/widgets/app_cached_image.dart';
import 'package:fasel_plus/core/widgets/tv_text_field.dart';
import 'package:fasel_plus/services/base_service.dart';

/// Avatars offered to a brand-new local account.
///
/// These are the content server's own avatar set (same relative paths the
/// account manager uses), so a new account looks like it belongs. The chosen
/// URL is stored on the account and later swapped for a cached file path.
const String kAvatarBasePath =
    '/wp-content/themes/Faselplus/Assets/imgs/avatars';

/// Relative avatar paths that actually resolve today.
///
/// An audit of `1.png` … `19.png` against the live server found only **10–19**
/// return an image; `1`–`9` answer `302 → /onboarding` (an HTML page), so they
/// render as broken images. Keep this range in step with what the server serves.
final List<String> kAvatarPaths = List.generate(
  kAvatarCount,
  (i) => '$kAvatarBasePath/${kAvatarFirstIndex + i}.png',
);

/// First avatar number the server still serves.
const int kAvatarFirstIndex = 10;

/// How many consecutive avatars exist, starting at [kAvatarFirstIndex].
const int kAvatarCount = 10;

/// Turns a relative avatar path into a full URL against [baseUrl].
String avatarUrlFor(String relativePath, String baseUrl) {
  if (relativePath.isEmpty) return '';
  if (relativePath.startsWith('http')) return relativePath;
  final base = baseUrl.endsWith('/')
      ? baseUrl.substring(0, baseUrl.length - 1)
      : baseUrl;
  return relativePath.startsWith('/') ? '$base$relativePath' : '$base/$relativePath';
}

/// Result of the avatar screen.
class AvatarChoice {
  const AvatarChoice({required this.name, required this.avatarUrl});

  final String name;
  final String avatarUrl;
}

/// Post-registration step: pick an avatar and a profile name.
///
/// Returned through `Navigator.pop` as [AvatarChoice]; the caller stores it on
/// the local account.
class AvatarPickerPage extends StatefulWidget {
  const AvatarPickerPage({super.key, required this.suggestedName});

  final String suggestedName;

  @override
  State<AvatarPickerPage> createState() => _AvatarPickerPageState();
}

class _AvatarPickerPageState extends State<AvatarPickerPage> {
  late final TextEditingController _nameController;
  int _selected = 0;
  String? _error;

  String get _baseUrl => BaseService.baseUrl;
  String _urlAt(int i) => avatarUrlFor(kAvatarPaths[i], _baseUrl);

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController(text: widget.suggestedName);
  }

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  void _confirm() {
    final name = _nameController.text.trim();
    if (name.length < 2) {
      setState(() => _error = 'اكتب اسماً من حرفين على الأقل');
      return;
    }
    if (name.length > 20) {
      setState(() => _error = 'الاسم يجب ألا يزيد عن 20 حرفاً');
      return;
    }
    Navigator.pop(
      context,
      AvatarChoice(name: name, avatarUrl: _urlAt(_selected)),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: AppColors.background,
        appBar: AppBar(
          backgroundColor: AppColors.background,
          elevation: 0,
          centerTitle: true,
          title: const Text(
            'بروفايلك',
            style: TextStyle(fontFamily: 'ThmanyahSans', fontSize: 18),
          ),
        ),
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.all(24),
            children: [
              const Text(
                'اختر افتار واسماً لبروفايلك',
                style: TextStyle(color: AppColors.textSecondary, fontSize: 15),
              ),
              const SizedBox(height: 20),
              Center(
                child: CircleAvatar(
                  radius: 56,
                  backgroundColor: AppColors.surface,
                  backgroundImage: NetworkImage(_urlAt(_selected)),
                ),
              ),
              const SizedBox(height: 20),
              TVTextField(
                controller: _nameController,
                placeholder: 'اسم البروفايل',
                icon: CupertinoIcons.person,
              ),
              const SizedBox(height: 20),
              GridView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                itemCount: kAvatarPaths.length,
                gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                  maxCrossAxisExtent: 88,
                  mainAxisSpacing: 12,
                  crossAxisSpacing: 12,
                ),
                itemBuilder: (context, i) {
                  final selected = i == _selected;
                  return GestureDetector(
                    onTap: () => setState(() => _selected = i),
                    child: Container(
                      padding: const EdgeInsets.all(3),
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: selected ? AppColors.primary : Colors.transparent,
                          width: 2.5,
                        ),
                      ),
                      child: ClipOval(
                        child: AppCachedImage(
                          imageUrl: _urlAt(i),
                          fit: BoxFit.cover,
                        ),
                      ),
                    ),
                  );
                },
              ),
              if (_error != null) ...[
                const SizedBox(height: 12),
                Text(
                  _error!,
                  style: const TextStyle(color: Colors.redAccent, fontSize: 13),
                ),
              ],
              const SizedBox(height: 24),
              SizedBox(
                height: 52,
                child: ElevatedButton(
                  onPressed: _confirm,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.primary,
                    foregroundColor: Colors.white,
                    shape: const StadiumBorder(),
                  ),
                  child: const Text(
                    'حفظ ومتابعة',
                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
