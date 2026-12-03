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

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_checking) return;
    final code = _controller.text.trim().toUpperCase();
    if (!RenewSubscriptionDialog.codePattern.hasMatch(code)) {
      setState(
        () => _error = 'صيغة الكود غير صحيحة. المثال: MJ-ABCDE-12345.',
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
                  helperText: 'مثال: MJ-ABCDE-12345 أو MJ-TRAIL-ABCDE',
                  helperMaxLines: 1,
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
            onPressed: _checking ? null : () => Navigator.of(context).pop(false),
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
