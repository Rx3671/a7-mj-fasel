import 'dart:async';

import 'package:dio/dio.dart';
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
  return relativePath.startsWith('/')
      ? '$base$relativePath'
      : '$base/$relativePath';
}

/// Probes the live avatar directory and returns the images the host serves.
///
/// The fixed 10–19 range is a snapshot; after the host changed its set the
/// picker showed empty tiles. Asking the content host directly keeps the list
/// current, and callers fall back to the static range when the probe fails.
Future<List<String>> fetchAvailableAvatars() async {
  final client = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 4),
      receiveTimeout: const Duration(seconds: 4),
      validateStatus: (_) => true,
    ),
  );
  final found = <String>[];
  await Future.wait([
    for (var number = 1; number <= 30; number++)
      () async {
        final url = avatarUrlFor(
          '$kAvatarBasePath/$number.png',
          BaseService.baseUrl,
        );
        try {
          final response = await client.head(url);
          final type = response.headers.value('content-type') ?? '';
          if (response.statusCode == 200 && type.startsWith('image')) {
            found.add(url);
          }
        } catch (_) {
          // A missing avatar is not an error.
        }
      }(),
  ]);
  found.sort();
  return found;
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
  late List<String> _avatars = [
    for (final path in kAvatarPaths) avatarUrlFor(path, BaseService.baseUrl),
  ];

  String _urlAt(int i) => i >= 0 && i < _avatars.length ? _avatars[i] : '';

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController(text: widget.suggestedName);
    unawaited(_discoverAvatars());
  }

  /// Replaces the static list with the avatars the host really serves.
  Future<void> _discoverAvatars() async {
    final live = await fetchAvailableAvatars();
    if (!mounted || live.isEmpty) return;
    setState(() {
      _avatars = live;
      if (_selected >= _avatars.length) _selected = 0;
    });
  }

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  void _confirm() {
    final name = _nameController.text.trim();
    if (name.length < 2) {
      setState(() => _error = 'أدخل اسمًا يتكوّن من حرفين على الأقل');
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
            'ملفك الشخصي',
            style: TextStyle(fontFamily: 'ThmanyahSans', fontSize: 18),
          ),
        ),
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.all(24),
            children: [
              const Text(
                'اختر صورة واسمًا لملفك الشخصي',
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
                placeholder: 'اسم الملف الشخصي',
                icon: CupertinoIcons.person,
              ),
              const SizedBox(height: 20),
              GridView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                itemCount: _avatars.length,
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
                          color: selected
                              ? AppColors.primary
                              : Colors.transparent,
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
                    foregroundColor: Colors.black,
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
