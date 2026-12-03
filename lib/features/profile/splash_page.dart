import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:fasel_plus/features/profile/login_page.dart';
import 'package:fasel_plus/features/profile/subscription_activation_page.dart';
import 'package:fasel_plus/features/profile/welcome_page.dart';
import 'package:fasel_plus/features/home/home_page.dart';
import 'package:fasel_plus/core/models/domain_models.dart';
import 'package:fasel_plus/services/local_account_store.dart';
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

    // Drop list entries past their retention window (finished 20 days,
    // continue-watching 35) so local and cloud storage stay small.
    unawaited(ResumeStore.purgeExpired());
    // Protected local fallback when Firebase cannot be read/written at all.
    unawaited(LocalBackupService.instance.restoreIfEmpty());

    await Future.delayed(const Duration(milliseconds: 2000));
    if (!mounted) return;

    // First run: explain what the app does and that storage is local today.
    // Shown before the auth gate so a new install sees it before signing in.
    if (!await WelcomePage.hasBeenSeen()) {
      if (!mounted) return;
      await Navigator.of(
        context,
      ).push(MaterialPageRoute(builder: (context) => const WelcomePage()));
      if (!mounted) return;
    }

    // Local account is the gate. No account or a closed session → local login.
    final canEnter = await LocalAuthPath.canEnter();
    if (!mounted) return;

    if (!canEnter) {
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(builder: (context) => const LoginPage()),
      );
      return;
    }

    final account = await LocalAccountStore.current();
    if (!mounted) return;
    if (account == null) {
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(builder: (context) => const LoginPage()),
      );
      return;
    }

    // A sign-up that was abandoned before the code was redeemed must finish the
    // activation step; the account never opens the content without it.
    if (!account.activated) {
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(
          builder: (context) => const SubscriptionActivationPage(),
        ),
      );
      return;
    }

    // The bridge is not needed to open the app; its profile only fills the
    // header after it settles.
    await Future.any([bridge, Future.delayed(const Duration(seconds: 4))]);
    if (!mounted) return;

    // Keep the admin page's device list current on every launch.
    unawaited(
      CloudAccount.instance.publishDevice(
        email: account.email,
        name: account.name,
      ),
    );

    final service = FaselService();
    final profile = UserProfile(
      uuid: 'local',
      name: account.name,
      avatarUrl: account.avatarUrl,
    );
    service.auth.setCurrentProfile(profile);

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
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SvgPicture.asset('assets/images/intro_logo.svg', width: 200),
            ],
          ),
        ),
      ),
    );
  }
}
