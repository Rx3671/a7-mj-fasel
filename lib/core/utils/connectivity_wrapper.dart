import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:fasel_plus/core/utils/offline_page.dart';

class ConnectivityWrapper extends StatefulWidget {
  final Widget child;

  const ConnectivityWrapper({super.key, required this.child});

  @override
  State<ConnectivityWrapper> createState() => _ConnectivityWrapperState();
}

class _ConnectivityWrapperState extends State<ConnectivityWrapper>
    with WidgetsBindingObserver {
  // null = لم يتم الفحص بعد (نعرض المحتوى افتراضياً)
  bool? _isOffline;
  Timer? _retryTimer;
  bool _isChecking = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // فحص تأخير قصير لإعطاء التطبيق وقتاً للتهيئة
    Future.delayed(const Duration(milliseconds: 800), _checkConnection);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _retryTimer?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // إعادة الفحص عند العودة للتطبيق
    if (state == AppLifecycleState.resumed) {
      _checkConnection();
    }
  }

  Future<void> _checkConnection() async {
    if (_isChecking) return;
    _isChecking = true;

    bool offline = false;
    try {
      // فحص حقيقي عبر DNS — أكثر موثوقية من connectivity_plus على Windows
      final result = await InternetAddress.lookup('google.com')
          .timeout(const Duration(seconds: 5));
      offline = result.isEmpty || result.first.rawAddress.isEmpty;
    } on SocketException {
      offline = true;
    } on TimeoutException {
      offline = true;
    } catch (_) {
      // في حالة أي خطأ غير متوقع، نفترض وجود اتصال
      offline = false;
    } finally {
      _isChecking = false;
    }

    if (mounted) {
      setState(() => _isOffline = offline);

      if (offline) {
        // إعادة المحاولة كل 5 ثوانٍ إذا كان غير متصل
        _retryTimer?.cancel();
        _retryTimer = Timer(const Duration(seconds: 5), _checkConnection);
      } else {
        _retryTimer?.cancel();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    // null = جاري التحميل الأول — نعرض المحتوى افتراضياً لتجنب الوميض
    final isOffline = _isOffline ?? false;

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Stack(
        children: [
          widget.child,
          if (isOffline)
            Positioned.fill(
              child: OfflinePage(onRetry: _checkConnection),
            ),
        ],
      ),
    );
  }
}
