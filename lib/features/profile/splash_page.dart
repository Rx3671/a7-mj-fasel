import 'dart:async';
import 'package:flutter/material.dart';
import 'package:fasel_plus/features/home/home_page.dart';
import 'package:fasel_plus/core/models/domain_models.dart';
import 'package:fasel_plus/services/cloud_account.dart';
import 'package:fasel_plus/services/local_backup_service.dart';
import 'package:fasel_plus/services/services.dart';

class SplashPage extends StatefulWidget {
  const SplashPage({super.key});

  @override
  State<SplashPage> createState() => _SplashPageState();
}

class _SplashPageState extends State<SplashPage>
    with SingleTickerProviderStateMixin {
  late AnimationController _controller;
  late Animation<double> _opacityAnimation;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 2),
    );

    _opacityAnimation = Tween<double>(
      begin: 0.0,
      end: 1.0,
    ).animate(CurvedAnimation(parent: _controller, curve: Curves.easeIn));

    _controller.forward();

    _start();
  }

  Future<void> _start() async {
    // The transport bridge runs under the splash, in the background.
    final bridge = SilentSessionService.instance.run();

    await Future.delayed(const Duration(milliseconds: 2000));
    if (!mounted) return;

    // Browsing is available without an account. Authentication and activation
    // are requested only when the viewer starts a network stream.
    final signedIn = await LocalAccountStore.isSignedIn();
    final account = signedIn ? await LocalAccountStore.current() : null;
    if (account == null || !account.activated) {
      await LocalAccountStore.enterGuestScope();
    }
    if (!mounted) return;

    // Restore local history only after selecting the correct account namespace.
    unawaited(LocalBackupService.instance.restoreIfEmpty());

    // The content APIs share the bridge transport session. Wait for bounded
    // initialization rather than opening Home while metadata requests race it.
    await bridge;
    if (!mounted) return;
    // An unavailable content provider is not a failed local login. Existing
    // viewers still need their saved lists and downloads while offline; Home's
    // content service retries the bridge before issuing metadata requests.

    // Cloud device registration is only meaningful for an activated account.
    if (account != null && account.activated) {
      unawaited(
        CloudAccount.instance.publishDevice(
          email: account.email,
          name: account.name,
        ),
      );
    }

    final service = FaselService();
    final profile = UserProfile(
      uuid: account != null && account.activated ? 'local' : 'guest',
      name: account != null && account.activated ? account.name : 'زائر',
      avatarUrl: account != null && account.activated ? account.avatarUrl : '',
    );
    service.auth.setCurrentProfile(
      account != null && account.activated ? profile : null,
    );

    Navigator.of(context).pushReplacement(
      MaterialPageRoute(
        builder: (context) => HomePage(service: service, profile: profile),
      ),
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: Center(
        child: FadeTransition(
          opacity: _opacityAnimation,
          child: Image.asset(
            'assets/images/icon.png',
            width: 184,
            height: 184,
            fit: BoxFit.contain,
            filterQuality: FilterQuality.high,
            semanticLabel: 'MJ TV',
          ),
        ),
      ),
    );
  }
}
