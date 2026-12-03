import 'package:fasel_plus/services/subscription_access.dart';
import 'package:fasel_plus/services/subscription_status_service.dart';
import 'package:flutter/material.dart';

/// Code-entry dialog used by the settings renew action.
///
/// Owns its [TextEditingController] so it lives exactly as long as the dialog
/// route (including its exit animation). Pops `true` once the server reports an
/// active subscription; failures stay in the dialog with a specific message.
class RenewSubscriptionDialog extends StatefulWidget {
  const RenewSubscriptionDialog({super.key, required this.onSubmit});

  final Future<SubscriptionSnapshot> Function(String code) onSubmit;

  static final RegExp codePattern = RegExp(
    r'^MJ-(?:TRAIL-[A-Z0-9]{5}|[A-Z0-9]{5}-[A-Z0-9]{5})$',
  );

  @override
  State<RenewSubscriptionDialog> createState() =>
      _RenewSubscriptionDialogState();
}

class _RenewSubscriptionDialogState extends State<RenewSubscriptionDialog> {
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
      setState(() => _error = 'انتظر لحظات قبل إعادة المحاولة.');
      return;
    }
    final code = _controller.text.trim().toUpperCase();
    if (!RenewSubscriptionDialog.codePattern.hasMatch(code)) {
      setState(() => _error = 'صيغة الكود غير صحيحة. تأكد من كتابته كما وصلك.');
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
        SubscriptionStatus.invalidCode => 'الكود غير صالح أو سبق استخدامه.',
        SubscriptionStatus.otherDevice => 'الحساب مفعّل على جهاز آخر.',
        SubscriptionStatus.required => 'لم يُعثر على اشتراك لهذا الحساب.',
        _ => 'تعذّر التحقق من الكود. تحقق من الاتصال وحاول مرة أخرى.',
      };
    });
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: AlertDialog(
        scrollable: true,
        title: const Text('تجديد الاشتراك'),
        content: SizedBox(
          width: 300,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                'أدخل كود التجديد للمتابعة.',
                style: TextStyle(fontSize: 13),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _controller,
                enabled: !_checking,
                autofocus: true,
                textDirection: TextDirection.ltr,
                autocorrect: false,
                enableSuggestions: false,
                maxLength: 15,
                decoration: InputDecoration(
                  hintText: 'أدخل كود الاشتراك',
                  labelText: 'كود التجديد',
                  counterText: '',
                  errorText: _error,
                ),
                onSubmitted: (_) => _submit(),
              ),
              if (_checking) const LinearProgressIndicator(),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: _checking
                ? null
                : () => Navigator.of(context).pop(false),
            child: const Text('إلغاء'),
          ),
          FilledButton(
            onPressed: _checking ? null : _submit,
            child: const Text('تجديد'),
          ),
        ],
      ),
    );
  }
}
