import 'package:fasel_plus/core/theme/design_system.dart';
import 'package:fasel_plus/core/utils/top_notification.dart';
import 'package:fasel_plus/features/profile/widgets/renew_subscription_sheet.dart';
import 'package:fasel_plus/features/profile/widgets/subscription_status_card.dart';
import 'package:fasel_plus/services/subscription_access.dart';
import 'package:fasel_plus/services/subscription_status_service.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

/// Focused page for reading and renewing the cloud subscription.
class SubscriptionManagementPage extends StatefulWidget {
  const SubscriptionManagementPage({super.key, this.subscriptionService});

  final SubscriptionStatusService? subscriptionService;

  @override
  State<SubscriptionManagementPage> createState() =>
      _SubscriptionManagementPageState();
}

class _SubscriptionManagementPageState
    extends State<SubscriptionManagementPage> {
  late final SubscriptionStatusService _service =
      widget.subscriptionService ?? SubscriptionStatusService();
  SubscriptionSnapshot? _snapshot;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (mounted) setState(() => _loading = true);
    final snapshot = await _service.load();
    if (!mounted) return;
    setState(() {
      _snapshot = snapshot;
      _loading = false;
    });
  }

  Future<void> _renew() async {
    final user = await _service.user();
    if (!mounted) return;
    if (user == null) {
      _notify('سجّل الدخول أولًا لإدارة الاشتراك.', false);
      return;
    }
    final renewed = await showRenewSubscriptionSheet(
      context,
      onSubmit: (code) => _service.redeem(user, code),
    );
    if (!mounted || renewed != true) return;
    await _load();
    if (mounted) _notify('تم تجديد الاشتراك بنجاح.', true);
  }

  void _notify(String message, bool success) {
    TopNotification.show(
      context,
      title: success ? 'تم' : 'تنبيه',
      message: message,
      type: success ? NotificationType.success : NotificationType.error,
    );
  }

  @override
  void dispose() {
    _service.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Directionality(
    textDirection: TextDirection.rtl,
    child: Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        backgroundColor: AppColors.background,
        centerTitle: true,
        title: const Text(
          'إدارة الاشتراك',
          style: TextStyle(fontFamily: 'ThmanyahSans', fontSize: 18),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 18, 20, 36),
        children: [
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 620),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const _SubscriptionIntro(),
                  const SizedBox(height: 22),
                  SubscriptionStatusCard(
                    snapshot: _snapshot,
                    loading: _loading,
                    onRenew: _renew,
                  ),
                  if (!_loading &&
                      _snapshot?.status == SubscriptionStatus.unavailable) ...[
                    const SizedBox(height: 14),
                    OutlinedButton.icon(
                      key: const ValueKey('subscription-retry'),
                      onPressed: _load,
                      icon: const Icon(CupertinoIcons.refresh, size: 16),
                      label: const Text('إعادة تحميل حالة الاشتراك'),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: AppColors.textPrimary,
                        side: const BorderSide(color: AppColors.border),
                      ),
                    ),
                  ],
                  const SizedBox(height: 16),
                  const Text(
                    'لا يتغير تاريخ الاشتراك الحالي عند إدخال رمز قبل انتهاء مدته.',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: AppColors.textSecondary,
                      fontFamily: 'ThmanyahSans',
                      fontSize: 12,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

class _SubscriptionIntro extends StatelessWidget {
  const _SubscriptionIntro();

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(18),
    decoration: BoxDecoration(
      color: AppColors.surface,
      borderRadius: BorderRadius.circular(AppRadius.md),
      border: Border.all(color: AppColors.border),
    ),
    child: const Row(
      children: [
        Icon(CupertinoIcons.creditcard, color: AppColors.primary, size: 22),
        SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'اشتراكك في فاصل+',
                style: TextStyle(
                  color: AppColors.textPrimary,
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  fontFamily: 'ThmanyahSans',
                ),
              ),
              SizedBox(height: 4),
              Text(
                'تابع الحالة وتاريخ الانتهاء أو أدخل رمز التجديد.',
                style: TextStyle(
                  color: AppColors.textSecondary,
                  fontSize: 12,
                  fontFamily: 'ThmanyahSans',
                ),
              ),
            ],
          ),
        ),
      ],
    ),
  );
}
