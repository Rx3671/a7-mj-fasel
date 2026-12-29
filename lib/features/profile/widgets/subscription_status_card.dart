import 'package:fasel_plus/core/constants/app_constants.dart';
import 'package:fasel_plus/core/theme/design_system.dart';
import 'package:fasel_plus/core/widgets/app_loader.dart';
import 'package:fasel_plus/services/subscription_access.dart';
import 'package:fasel_plus/services/subscription_status_service.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

/// Subscription status, end date and the renew action for account settings.
///
/// Renew is disabled while the subscription is active and enabled once it
/// expires (or when there is none).
class SubscriptionStatusCard extends StatelessWidget {
  const SubscriptionStatusCard({
    super.key,
    required this.snapshot,
    required this.loading,
    required this.onRenew,
  });

  final SubscriptionSnapshot? snapshot;
  final bool loading;
  final VoidCallback onRenew;

  @override
  Widget build(BuildContext context) {
    final active = snapshot?.isActive ?? false;
    final canRenew = !loading && (snapshot?.canRenew ?? true);
    final statusColor = active
        ? Colors.green
        : snapshot?.status == SubscriptionStatus.expired
        ? Colors.orange
        : Colors.grey;
    return Container(
      padding: const EdgeInsets.all(AppSizes.paddingMedium),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(AppRadius.md),
        color: AppColors.surfaceElevated,
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(
                CupertinoIcons.creditcard,
                size: 18,
                color: AppColors.textPrimary,
              ),
              const SizedBox(width: 10),
              const Expanded(
                child: Text(
                  'الاشتراك',
                  style: TextStyle(
                    color: AppColors.textPrimary,
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    fontFamily: 'ThmanyahSans',
                  ),
                ),
              ),
              if (loading)
                const AppLoader(size: AppLoader.tiny, centered: false)
              else
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: statusColor.withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(
                      color: statusColor.withValues(alpha: 0.5),
                    ),
                  ),
                  child: Text(
                    snapshot?.statusLabel ?? 'غير معروف',
                    style: TextStyle(
                      color: statusColor,
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      fontFamily: 'ThmanyahSans',
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              const Icon(
                CupertinoIcons.time,
                size: 15,
                color: AppColors.textSecondary,
              ),
              const SizedBox(width: 8),
              const Text(
                'تاريخ الانتهاء',
                style: TextStyle(
                  color: AppColors.textSecondary,
                  fontSize: 13,
                  fontFamily: 'ThmanyahSans',
                ),
              ),
              const Spacer(),
              Text(
                loading ? '…' : snapshot?.expiresLabel ?? '—',
                textDirection: TextDirection.ltr,
                style: const TextStyle(
                  color: AppColors.textPrimary,
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  fontFamily: 'ThmanyahSans',
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          SizedBox(
            height: 40,
            child: FilledButton.icon(
              onPressed: canRenew ? onRenew : null,
              icon: const Icon(CupertinoIcons.refresh, size: 16),
              label: const Text(
                'تجديد الاشتراك',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  fontFamily: 'ThmanyahSans',
                ),
              ),
              style: FilledButton.styleFrom(
                backgroundColor: AppColors.primary,
                foregroundColor: Colors.black,
                disabledBackgroundColor: Colors.white.withValues(alpha: 0.08),
                disabledForegroundColor: AppColors.textSecondary.withValues(
                  alpha: 0.6,
                ),
                shape: const StadiumBorder(),
              ),
            ),
          ),
          if (active) ...[
            const SizedBox(height: 8),
            Text(
              'تقدر تجدّد اشتراكك بعد ما ينتهي.',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: AppColors.textSecondary,
                fontSize: 11.5,
                fontFamily: 'ThmanyahSans',
              ),
            ),
          ],
        ],
      ),
    );
  }
}
