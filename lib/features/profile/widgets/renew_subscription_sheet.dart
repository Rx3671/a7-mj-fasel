import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import 'package:fasel_plus/core/theme/design_system.dart';
import 'package:fasel_plus/services/subscription_access.dart';
import 'package:fasel_plus/services/subscription_status_service.dart';

/// Opens the code entry as a bottom sheet, not an alert dialog.
///
/// A centred alert on a dark player read as a foreign popup (grey Material box
/// over the video). The sheet matches the rest of the app: dark surface,
/// neutral white action, drag handle, and it rises with the keyboard.
Future<bool?> showRenewSubscriptionSheet(
  BuildContext context, {
  required Future<SubscriptionSnapshot> Function(String code) onSubmit,
}) {
  return showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    barrierColor: const Color(0x99000000),
    constraints: const BoxConstraints(maxWidth: 560),
    builder: (sheetContext) {
      // Recompute against the usable viewport after the keyboard animates in.
      // A height computed before opening the sheet leaves a large, clipped
      // surface behind the keyboard on phones using a tall software keyboard.
      final media = MediaQuery.of(sheetContext);
      final usableHeight = (media.size.height - media.viewInsets.bottom).clamp(
        0.0,
        media.size.height,
      );
      final maxHeight = (usableHeight * 0.72).clamp(240.0, 460.0);
      return ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: RenewSubscriptionSheet(onSubmit: onSubmit),
      );
    },
  );
}

/// Code entry for activating or renewing the subscription.
///
/// Pops `true` once the server reports an active subscription; failures stay in
/// the sheet with a specific message.
class RenewSubscriptionSheet extends StatefulWidget {
  const RenewSubscriptionSheet({super.key, required this.onSubmit});

  final Future<SubscriptionSnapshot> Function(String code) onSubmit;

  @override
  State<RenewSubscriptionSheet> createState() => _RenewSubscriptionSheetState();
}

class _RenewSubscriptionSheetState extends State<RenewSubscriptionSheet> {
  final _controller = TextEditingController();
  bool _checking = false;
  String? _error;

  /// A rejected attempt waits briefly before the next server request, so rapid
  /// taps cannot drain the server's per-email rate limit.
  DateTime? _nextAttemptAt;
  static const Duration _retryDelay = Duration(seconds: 2);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_checking) return;
    final next = _nextAttemptAt;
    if (next != null && DateTime.now().isBefore(next)) {
      setState(() => _error = 'انتظر ثانيتين قبل المحاولة مرة ثانية.');
      return;
    }
    final code = _controller.text.trim().toUpperCase();
    if (!SubscriptionAccess.validCodeFormat(code)) {
      setState(() => _error = 'الرمز غير صحيح. راجع كتابته وجرّب مرة ثانية.');
      return;
    }
    setState(() {
      _checking = true;
      _error = null;
    });
    try {
      final snapshot = await widget.onSubmit(code);
      if (!mounted) return;
      if (snapshot.status == SubscriptionStatus.active) {
        Navigator.of(context).pop(true);
        return;
      }
      _nextAttemptAt = DateTime.now().add(_retryDelay);
      setState(() {
        _checking = false;
        _error = switch (snapshot.status) {
          SubscriptionStatus.invalidCode => 'الرمز غير صالح أو استُخدم من قبل.',
          SubscriptionStatus.otherDevice => 'الحساب مفعّل على جهاز ثاني.',
          SubscriptionStatus.required => 'ما لقينا اشتراكًا لهذا الحساب.',
          _ => 'ما قدرنا نتحقق من الرمز. تأكد من اتصالك وجرّب مرة ثانية.',
        };
      });
    } catch (_) {
      if (!mounted) return;
      _nextAttemptAt = DateTime.now().add(_retryDelay);
      setState(() {
        _checking = false;
        _error =
            'ما قدرنا نتصل بخدمة الاشتراك. تأكد من اتصالك وجرّب مرة ثانية.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Padding(
        padding: EdgeInsets.only(bottom: bottomInset),
        child: Container(
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: const BorderRadius.vertical(
              top: Radius.circular(AppRadius.xl),
            ),
            border: Border.all(color: AppColors.border),
          ),
          child: SafeArea(
            top: false,
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 14),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Center(
                    child: Container(
                      width: 36,
                      height: 4,
                      decoration: BoxDecoration(
                        color: Colors.white24,
                        borderRadius: BorderRadius.circular(99),
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      const Expanded(
                        child: Text(
                          'تجديد الاشتراك',
                          style: TextStyle(
                            color: AppColors.textPrimary,
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                            fontFamily: 'ThmanyahSans',
                          ),
                        ),
                      ),
                      IconButton(
                        onPressed: _checking
                            ? null
                            : () => Navigator.of(context).pop(false),
                        icon: const Icon(
                          CupertinoIcons.xmark,
                          color: AppColors.textSecondary,
                          size: 17,
                        ),
                        visualDensity: VisualDensity.compact,
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(
                          minWidth: 36,
                          minHeight: 36,
                        ),
                        tooltip: 'إغلاق',
                      ),
                    ],
                  ),
                  const SizedBox(height: 2),
                  const Text(
                    'أدخل رمز اشتراكك عشان تواصل المشاهدة.',
                    style: TextStyle(
                      color: AppColors.textSecondary,
                      fontSize: 12.5,
                      height: 1.5,
                      fontFamily: 'ThmanyahSans',
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _controller,
                    enabled: !_checking,
                    autofocus: true,
                    textDirection: TextDirection.ltr,
                    textAlignVertical: TextAlignVertical.center,
                    autocorrect: false,
                    enableSuggestions: false,
                    // Maximum length of a new MJTV trial code.
                    maxLength: 21,
                    textCapitalization: TextCapitalization.characters,
                    style: const TextStyle(
                      color: AppColors.textPrimary,
                      fontSize: 15,
                      letterSpacing: 1.2,
                      fontFamily: 'ThmanyahSans',
                    ),
                    decoration: InputDecoration(
                      hintText: 'أدخل رمز اشتراكك',
                      hintStyle: const TextStyle(
                        color: AppColors.textMuted,
                        letterSpacing: 0,
                        fontFamily: 'ThmanyahSans',
                      ),
                      counterText: '',
                      isDense: true,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 14,
                      ),
                      filled: true,
                      fillColor: AppColors.background,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(AppRadius.md),
                        borderSide: const BorderSide(color: AppColors.border),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(AppRadius.md),
                        borderSide: const BorderSide(color: AppColors.border),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(AppRadius.md),
                        borderSide: const BorderSide(color: AppColors.primary),
                      ),
                    ),
                    onSubmitted: (_) => _submit(),
                  ),
                  if (_error != null) ...[
                    const SizedBox(height: 8),
                    Text(
                      _error!,
                      style: const TextStyle(
                        color: Color(0xFFFF6B6B),
                        fontSize: 12.5,
                        height: 1.5,
                        fontFamily: 'ThmanyahSans',
                      ),
                    ),
                  ],
                  const SizedBox(height: 14),
                  SizedBox(
                    height: 48,
                    child: ElevatedButton(
                      onPressed: _checking ? null : _submit,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppColors.primary,
                        foregroundColor: Colors.black,
                        disabledBackgroundColor: AppColors.surfaceElevated,
                        elevation: 0,
                        shape: const StadiumBorder(),
                      ),
                      child: _checking
                          ? const CupertinoActivityIndicator(
                              color: Colors.black,
                            )
                          : const Text(
                              'تجديد',
                              style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w700,
                                fontFamily: 'ThmanyahSans',
                              ),
                            ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
