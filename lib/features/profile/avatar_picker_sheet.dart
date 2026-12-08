import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import 'package:fasel_plus/core/theme/design_system.dart';
import 'package:fasel_plus/core/widgets/app_cached_image.dart';
import 'package:fasel_plus/features/profile/avatar_picker_page.dart';
import 'package:fasel_plus/services/base_service.dart';

/// Shows the avatar set in a bottom sheet and returns the chosen URL.
///
/// Changing an avatar is a one-field edit: sending the user to a full screen
/// (with the name field again) for it was the wrong flow. This sheet shows the
/// images themselves, and tapping one is the whole interaction.
///
/// Returns null when dismissed without a choice.
Future<String?> showAvatarPickerSheet(
  BuildContext context, {
  String? currentAvatarUrl,
}) {
  return showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    constraints: const BoxConstraints(maxWidth: 520),
    builder: (_) => _AvatarSheet(currentAvatarUrl: currentAvatarUrl),
  );
}

class _AvatarSheet extends StatefulWidget {
  const _AvatarSheet({this.currentAvatarUrl});

  final String? currentAvatarUrl;

  @override
  State<_AvatarSheet> createState() => _AvatarSheetState();
}

class _AvatarSheetState extends State<_AvatarSheet> {
  late int? _selected;
  late List<String> _avatars = [
    for (final path in kAvatarPaths) avatarUrlFor(path, BaseService.baseUrl),
  ];

  String _urlAt(int i) =>
      i >= 0 && i < _avatars.length ? _avatars[i] : '';

  @override
  void initState() {
    super.initState();
    // Pre-select the avatar already in use, so the sheet opens on it.
    final current = widget.currentAvatarUrl;
    if (current != null && current.isNotEmpty) {
      for (var i = 0; i < _avatars.length; i++) {
        if (_urlAt(i) == current) {
          _selected = i;
          break;
        }
      }
    }
    unawaited(_discoverAvatars());
  }

  Future<void> _discoverAvatars() async {
    final live = await fetchAvailableAvatars();
    if (!mounted || live.isEmpty) return;
    final current = widget.currentAvatarUrl;
    setState(() {
      _avatars = live;
      _selected = null;
      if (current != null && current.isNotEmpty) {
        for (var i = 0; i < _avatars.length; i++) {
          if (_urlAt(i) == current) {
            _selected = i;
            break;
          }
        }
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).padding.bottom;
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Container(
        decoration: const BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadius.lg)),
        ),
        padding: EdgeInsets.fromLTRB(20, 12, 20, 20 + bottomInset),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Grab handle.
            Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: Colors.white24,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                const Text(
                  'اختر الصورة الشخصية',
                  style: TextStyle(
                    color: AppColors.textPrimary,
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const Spacer(),
                CupertinoButton(
                  padding: EdgeInsets.zero,
                  minimumSize: Size.zero,
                  onPressed: () => Navigator.pop(context),
                  child: const Icon(
                    CupertinoIcons.xmark_circle_fill,
                    color: Colors.white38,
                    size: 20,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Flexible(
              child: GridView.builder(
                shrinkWrap: true,
                padding: EdgeInsets.zero,
                itemCount: _avatars.length,
                gridDelegate:
                    const SliverGridDelegateWithMaxCrossAxisExtent(
                      maxCrossAxisExtent: 84,
                      mainAxisSpacing: 12,
                      crossAxisSpacing: 12,
                    ),
                itemBuilder: (context, i) {
                  final selected = i == _selected;
                  return GestureDetector(
                    onTap: () {
                      // Choose and close in one tap: no confirm button needed
                      // for a single-value pick.
                      Navigator.pop(context, _urlAt(i));
                    },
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
            ),
          ],
        ),
      ),
    );
  }
}
