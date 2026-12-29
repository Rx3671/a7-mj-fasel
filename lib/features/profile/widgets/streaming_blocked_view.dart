import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import 'package:fasel_plus/core/theme/design_system.dart';
import 'package:fasel_plus/services/streaming_access.dart';
import 'package:fasel_plus/services/subscription_access.dart';
import 'package:fasel_plus/services/subscription_status_service.dart';

/// Shown inside the player when the account may not start a network stream.
///
/// Browsing and downloaded files stay open, so this screen only states the
/// streaming rule and gives one way back: renew with a code, retry the check,
/// or leave the player.
class StreamingBlockedView extends StatefulWidget {
  const StreamingBlockedView({
    super.key,
    required this.kind,
    required this.onRetry,
    required this.onBack,
    this.access,
  });

  final StreamingAccessKind kind;
  final VoidCallback onRetry;
  final VoidCallback onBack;

  /// Injectable boundary for tests; the page owns one otherwise.
  final StreamingAccess? access;

  @override
  State<StreamingBlockedView> createState() => _StreamingBlockedViewState();
}

class _StreamingBlockedViewState extends State<StreamingBlockedView> {
  bool _busy = false;

  late final StreamingAccess _access = widget.access ?? StreamingAccess();
  bool get _ownsAccess => widget.access == null;

  @override
  void dispose() {
    if (_ownsAccess) _access.close();
    super.dispose();
  }

  bool get _canRenew =>
      widget.kind != StreamingAccessKind.unavailable &&
      widget.kind != StreamingAccessKind.otherDevice;

  String get _primaryActionLabel => switch (widget.kind) {
    StreamingAccessKind.expired => 'تجديد الاشتراك',
    StreamingAccessKind.trialExpired ||
    StreamingAccessKind.missing => 'إدخال رمز الاشتراك',
    StreamingAccessKind.otherDevice ||
    StreamingAccessKind.unavailable => 'إعادة المحاولة',
    StreamingAccessKind.allowed => 'متابعة المشاهدة',
  };

  ({IconData icon, String title, String body}) get _content => switch (widget
      .kind) {
    StreamingAccessKind.expired => (
      icon: CupertinoIcons.time,
      title: 'انتهى الاشتراك',
      body:
          'يتطلب تشغيل هذا المحتوى اشتراكًا ساريًا. أدخل رمز التجديد أو شاهد المحتوى المنزّل على جهازك.',
    ),
    StreamingAccessKind.trialExpired => (
      icon: CupertinoIcons.time,
      title: 'انتهت فترة التجربة',
      body:
          'انتهت الفترة التجريبية. أدخل رمز اشتراك للمتابعة، أو شاهد المحتوى الذي نزّلته على جهازك.',
    ),
    StreamingAccessKind.missing => (
      icon: CupertinoIcons.lock_shield,
      title: 'تفعيل الاشتراك',
      body:
          'لا يوجد اشتراك فعّال لهذا الحساب. أدخل رمز الاشتراك لبدء المشاهدة، أو شاهد المحتوى الذي نزّلته على جهازك.',
    ),
    StreamingAccessKind.otherDevice => (
      icon: CupertinoIcons.device_phone_portrait,
      title: 'البث غير متاح على هذا الجهاز',
      body:
          'قد يكون البث يعمل على جهاز آخر، أو قد يكون جهاز آخر هو المسموح له بالبث. أوقف البث الآخر أو غيّر الجهاز المسموح من إعدادات الأجهزة ثم أعد المحاولة.',
    ),
    StreamingAccessKind.unavailable => (
      icon: CupertinoIcons.wifi_slash,
      title: 'تعذّر التحقق من اشتراكك',
      body: 'تعذّر التحقق من الاشتراك. تحقّق من اتصالك ثم أعد المحاولة.',
    ),
    StreamingAccessKind.allowed => (
      icon: CupertinoIcons.checkmark_shield,
      title: 'الاشتراك ساري',
      body: 'يمكنك بدء المشاهدة.',
    ),
  };

  Future<void> _openCodeDialog() async {
    if (_busy) return;
    setState(() => _busy = true);
    final renewed = await showDialog<bool>(
      context: context,
      barrierDismissible: true,
      builder: (dialogContext) =>
          _StreamingCodeCard(onSubmit: (code) => _access.redeemSnapshot(code)),
    );
    if (!mounted) return;
    setState(() => _busy = false);
    if (renewed == true) widget.onRetry();
  }

  @override
  Widget build(BuildContext context) {
    final content = _content;
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: AppColors.background,
        body: SafeArea(
          child: Stack(
            children: [
              Align(
                alignment: AlignmentDirectional.topStart,
                child: Padding(
                  padding: const EdgeInsets.all(8),
                  child: IconButton(
                    onPressed: widget.onBack,
                    icon: const Icon(
                      CupertinoIcons.chevron_back,
                      color: AppColors.textSecondary,
                    ),
                    tooltip: 'رجوع',
                  ),
                ),
              ),
              Center(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 28,
                    vertical: 40,
                  ),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 420),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Center(
                          child: Container(
                            width: 64,
                            height: 64,
                            decoration: BoxDecoration(
                              color: AppColors.surface,
                              shape: BoxShape.circle,
                              border: Border.all(color: AppColors.border),
                            ),
                            child: Icon(
                              content.icon,
                              color: AppColors.primary,
                              size: 28,
                            ),
                          ),
                        ),
                        const SizedBox(height: 18),
                        Text(
                          content.title,
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            color: AppColors.textPrimary,
                            fontSize: 21,
                            fontWeight: FontWeight.w700,
                            fontFamily: 'ThmanyahSans',
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          content.body,
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            color: AppColors.textSecondary,
                            fontSize: 13.5,
                            height: 1.7,
                            fontFamily: 'ThmanyahSans',
                          ),
                        ),
                        const SizedBox(height: 26),
                        SizedBox(
                          height: 50,
                          child: ElevatedButton(
                            onPressed: _busy
                                ? null
                                : _canRenew
                                ? _openCodeDialog
                                : widget.onRetry,
                            style: ElevatedButton.styleFrom(
                              backgroundColor: AppColors.primary,
                              foregroundColor: Colors.black,
                              disabledBackgroundColor: AppColors.surface,
                              elevation: 0,
                              shape: const StadiumBorder(),
                            ),
                            child: Text(
                              _primaryActionLabel,
                              style: const TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w700,
                                fontFamily: 'ThmanyahSans',
                              ),
                            ),
                          ),
                        ),
                        if (_canRenew ||
                            widget.kind == StreamingAccessKind.otherDevice)
                          const SizedBox(height: 4),
                        TextButton(
                          onPressed: _busy ? null : widget.onRetry,
                          child: const Text(
                            'أعد التحقق',
                            style: TextStyle(
                              color: AppColors.textSecondary,
                              fontSize: 13,
                              fontFamily: 'ThmanyahSans',
                            ),
                          ),
                        ),
                        const SizedBox(height: 10),
                        Text(
                          'يمكنك تصفح المحتوى ومشاهدة التنزيلات دون اشتراك.',
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            color: AppColors.textMuted,
                            fontSize: 11.5,
                            height: 1.6,
                            fontFamily: 'ThmanyahSans',
                          ),
                        ),
                      ],
                    ),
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

/// The code card shown before a blocked stream starts.
///
/// Layout follows the platform warning card the viewer asked for: rounded dark
/// card, close button on the left, a large centred title, one short line, a big
/// glyph, then a single full-width action.
class _StreamingCodeCard extends StatefulWidget {
  const _StreamingCodeCard({required this.onSubmit});

  final Future<SubscriptionSnapshot> Function(String code) onSubmit;

  @override
  State<_StreamingCodeCard> createState() => _StreamingCodeCardState();
}

class _StreamingCodeCardState extends State<_StreamingCodeCard> {
  final _code = TextEditingController();
  bool _checking = false;
  String? _error;
  DateTime? _nextAttemptAt;
  static const Duration _retryDelay = Duration(seconds: 2);

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_checking) return;
    final next = _nextAttemptAt;
    if (next != null && DateTime.now().isBefore(next)) {
      setState(() => _error = 'انتظر لحظات قبل إعادة المحاولة.');
      return;
    }
    final code = _code.text.trim().toUpperCase();
    if (!SubscriptionAccess.validCodeFormat(code)) {
      setState(
        () => _error = 'صيغة الرمز غير صحيحة. تحقّق من إدخاله وحاول مجددًا.',
      );
      return;
    }
    setState(() {
      _checking = true;
      _error = null;
    });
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
        SubscriptionStatus.invalidCode => 'الرمز غير صالح أو سبق استخدامه.',
        SubscriptionStatus.otherDevice => 'الحساب مفعّل على جهاز آخر.',
        SubscriptionStatus.required => 'لم يُعثر على اشتراك لهذا الحساب.',
        _ => 'تعذّر التحقق من الرمز. تحقّق من اتصالك وحاول مجددًا.',
      };
    });
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Dialog(
        backgroundColor: Colors.transparent,
        insetPadding: const EdgeInsets.symmetric(horizontal: 22, vertical: 24),
        child: Container(
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(30),
            border: Border.all(color: AppColors.border),
          ),
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Close sits on the left, exactly like the platform card.
                Row(
                  children: [
                    IconButton(
                      onPressed: _checking
                          ? null
                          : () => Navigator.of(context).pop(false),
                      icon: const Icon(
                        CupertinoIcons.xmark,
                        color: AppColors.textSecondary,
                        size: 18,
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
                const SizedBox(height: 4),
                const Text(
                  'تجديد الاشتراك',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: AppColors.textPrimary,
                    fontSize: 26,
                    fontWeight: FontWeight.w800,
                    height: 1.3,
                    fontFamily: 'ThmanyahSans',
                  ),
                ),
                const SizedBox(height: 6),
                const Text(
                  'أدخل رمز الاشتراك لمواصلة المشاهدة.',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: AppColors.textSecondary,
                    fontSize: 13.5,
                    height: 1.6,
                    fontFamily: 'ThmanyahSans',
                  ),
                ),
                const SizedBox(height: 18),
                const Center(
                  child: Icon(
                    CupertinoIcons.lock_shield_fill,
                    color: AppColors.primary,
                    size: 72,
                  ),
                ),
                const SizedBox(height: 18),
                TextField(
                  controller: _code,
                  enabled: !_checking,
                  autofocus: true,
                  textDirection: TextDirection.ltr,
                  textAlignVertical: TextAlignVertical.center,
                  autocorrect: false,
                  enableSuggestions: false,
                  // New MJTV trial codes are 21 characters; legacy MJ codes are shorter.
                  maxLength: 21,
                  textCapitalization: TextCapitalization.characters,
                  style: const TextStyle(
                    color: AppColors.textPrimary,
                    fontSize: 15,
                    letterSpacing: 1.2,
                    fontFamily: 'ThmanyahSans',
                  ),
                  decoration: InputDecoration(
                    hintText: 'أدخل رمز الاشتراك',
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
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: Color(0xFFFF6B6B),
                      fontSize: 12.5,
                      height: 1.5,
                      fontFamily: 'ThmanyahSans',
                    ),
                  ),
                ],
                const SizedBox(height: 16),
                SizedBox(
                  height: 52,
                  child: ElevatedButton(
                    onPressed: _checking ? null : _submit,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.surfaceElevated,
                      foregroundColor: AppColors.textPrimary,
                      disabledBackgroundColor: AppColors.surfaceElevated,
                      elevation: 0,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    child: _checking
                        ? const CupertinoActivityIndicator(
                            color: AppColors.textPrimary,
                          )
                        : const Text(
                            'تجديد',
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w600,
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
    );
  }
}
