import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import 'package:fasel_plus/core/theme/design_system.dart';
import 'package:fasel_plus/features/profile/widgets/renew_subscription_dialog.dart';
import 'package:fasel_plus/services/streaming_access.dart';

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

  ({IconData icon, String title, String body}) get _content => switch (widget
      .kind) {
    StreamingAccessKind.expired => (
      icon: CupertinoIcons.time,
      title: 'اشتراكك منتهي',
      body:
          'تشغيل هذا المحتوى يحتاج اشتراكًا ساريًا. جدّد بكود، أو شاهد ما نزّلته على جهازك.',
    ),
    StreamingAccessKind.trialExpired => (
      icon: CupertinoIcons.time,
      title: 'انتهت فترة التجربة',
      body:
          'انتهت أيام التجربة. أدخل كود اشتراك للمتابعة، أو شاهد ما نزّلته على جهازك.',
    ),
    StreamingAccessKind.missing => (
      icon: CupertinoIcons.lock_shield,
      title: 'تفعيل الاشتراك',
      body:
          'هذا الحساب بلا اشتراك. أدخل كود التفعيل لبدء المشاهدة، أو شاهد ما نزّلته على جهازك.',
    ),
    StreamingAccessKind.otherDevice => (
      icon: CupertinoIcons.device_phone_portrait,
      title: 'الحساب مفعّل على جهاز آخر',
      body: 'سجّل الخروج من الجهاز الآخر، ثم أعد المحاولة من هنا.',
    ),
    StreamingAccessKind.unavailable => (
      icon: CupertinoIcons.wifi_slash,
      title: 'تعذّر التحقق من اشتراكك',
      body:
          'لم يستجب خادم الاشتراك. تحقق من الاتصال ثم أعد المحاولة، أو أدخل كودًا جديدًا.',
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
      builder: (_) => RenewSubscriptionDialog(
        onSubmit: (code) => _access.redeemSnapshot(code),
      ),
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
                              _canRenew ? 'تجديد الاشتراك' : 'إعادة المحاولة',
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
                          'التصفح ومشاهدة الملفات المنزَّلة تعمل بدون اشتراك.',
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
