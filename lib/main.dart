import 'dart:async';
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/material.dart';
import 'package:fasel_plus/core/navigation/route_observer.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:device_preview/device_preview.dart';

import 'package:shared_preferences/shared_preferences.dart';

// Conditional imports for non-web platforms
import 'package:fasel_plus/core/platform/platform_init.dart'
    if (dart.library.html) 'package:fasel_plus/core/platform/platform_init_web.dart';

import 'package:fasel_plus/features/profile/splash_page.dart';
import 'package:fasel_plus/core/utils/app_cache_manager.dart';
import 'package:fasel_plus/core/utils/writable_preferences_store.dart';
import 'package:fasel_plus/core/utils/writable_windows_path_provider.dart';
import 'package:fasel_plus/core/utils/connectivity_wrapper.dart';
import 'package:fasel_plus/services/hidden_webview/hidden_webview_bridge.dart';
import 'package:fasel_plus/services/services.dart';
import 'package:fasel_plus/services/account_data_scope.dart';
import 'package:fasel_plus/services/cloud_account.dart';
import 'package:fasel_plus/core/theme/design_system.dart';

import 'package:fasel_plus/core/config/dev_flags.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // flutter_secure_storage normally writes beneath %APPDATA%. Redirect its
  // support directory to a writable Windows fallback before any store is read.
  WritableWindowsPathProvider.install();
  CloudAccount.configureAuthThreadingWorkaround();

  // Preferences must go through a store that tolerates a non-writable
  // %APPDATA% folder (sandboxed tokens / locked profiles), before anything
  // reads SharedPreferences.
  WritablePreferencesStore.install();

  // Determine if the device is a tablet with safety check
  bool isTablet = false;
  try {
    final views = ui.PlatformDispatcher.instance.views;
    if (views.isNotEmpty) {
      final double shortestSide =
          views.first.physicalSize.shortestSide / views.first.devicePixelRatio;
      isTablet = shortestSide > 600;
    }
  } catch (e) {
    debugPrint('Error determining device type: $e');
  }

  // On desktop platforms (Windows, macOS, Linux) allow all orientations unconditionally.
  final isDesktopPlatform =
      defaultTargetPlatform == TargetPlatform.windows ||
      defaultTargetPlatform == TargetPlatform.macOS ||
      defaultTargetPlatform == TargetPlatform.linux;

  if (isDesktopPlatform || isTablet) {
    // Allow all orientations on desktop and tablets
    SystemChrome.setPreferredOrientations([
      DeviceOrientation.portraitUp,
      DeviceOrientation.portraitDown,
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]);
  } else {
    // Phones default to portrait only
    SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
  }

  // Platform-specific initialization
  initPlatform();

  // Initialize shared session state and persistent cookie jar
  await BaseService.init();

  // Recheck the final playback-source origins in the background on every
  // launch. Their persisted verified origins remain available immediately, and
  // the first source request shares any destination check still in progress.
  unawaited(FaselService().initializeSourceOrigins());

  // Use an image cache that survives a non-writable app-data folder instead of
  // throwing PathAccessException from the default cache index.
  AppCacheManager.install();

  // Device preview is on by default during development, so the UI can be
  // checked inside an iPhone-shaped frame. There is no settings switch on
  // purpose; remove this block together with `dev_flags.dart` when development
  // ends. A stored value still wins, so a build can opt out without a code
  // change.
  final prefs = await SharedPreferences.getInstance();
  await AccountDataScope.initialize();
  useDevicePreviewNotifier.value = prefs.getBool('use_device_preview') ?? true;

  // Set Status Bar Style (only on mobile)
  if (!kIsWeb) {
    SystemChrome.setSystemUIOverlayStyle(
      const SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: Brightness.light,
        statusBarBrightness: Brightness.dark,
        systemNavigationBarColor: Colors.transparent,
        systemNavigationBarIconBrightness: Brightness.light,
      ),
    );
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  }

  runApp(
    ValueListenableBuilder<bool>(
      valueListenable: useDevicePreviewNotifier,
      builder: (context, enabled, _) {
        if (enabled) {
          return DevicePreview(
            enabled: !kReleaseMode,
            builder: (context) => const FaselplusApp(),
          );
        } else {
          return const FaselplusApp();
        }
      },
    ),
  );
}

class FaselplusApp extends StatelessWidget {
  const FaselplusApp({super.key});

  @override
  Widget build(BuildContext context) {
    final useDevicePreview = useDevicePreviewNotifier.value;
    return MaterialApp(
      locale: useDevicePreview ? DevicePreview.locale(context) : null,
      builder: (context, child) {
        // First wrap with DevicePreview builder if enabled
        Widget wrappedChild = child!;
        if (useDevicePreview) {
          wrappedChild = DevicePreview.appBuilder(context, child);
        }
        // Text scale, clamped, plus a tablet boost.
        //
        // The clamp stops OS accessibility sizes from breaking the layout. The
        // boost exists because the same 14 px label reads small on a 13" screen:
        // a tablet renders every screen at the phone's physical font size while
        // the display is several times larger. Phones are untouched.
        final width = MediaQuery.of(context).size.width;
        final tabletBoost = width >= 600 ? 1.12 : 1.0;
        final scale =
            (MediaQuery.of(context).textScaler.scale(1.0) * tabletBoost).clamp(
              0.85,
              1.35,
            );
        wrappedChild = MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(scale)),
          child: wrappedChild,
        );
        // ThmanyahSans everywhere, including text that is not under a Material
        // ancestor (dialogs, overlays, bare Text in custom stacks).
        //
        // `merge`, not a plain DefaultTextStyle: a replacement style carries no
        // size or colour, so any Text outside Material would inherit an empty
        // style. Merging adds only the family and keeps everything else.
        wrappedChild = DefaultTextStyle.merge(
          style: const TextStyle(fontFamily: 'ThmanyahSans'),
          child: wrappedChild,
        );
        // Mounts the invisible WebView used to solve Cloudflare challenges for
        // the mirror stream source (no visible UI: zero-size + IgnorePointer).
        wrappedChild = Stack(
          alignment: Alignment.topLeft,
          children: [wrappedChild, HiddenWebViewBridge.instance.buildHost()],
        );
        // Then wrap with our Connectivity listener
        return ConnectivityWrapper(child: wrappedChild);
      },

      supportedLocales: const [Locale('ar', 'SA'), Locale('en', 'US')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],

      title: 'MJTV',
      debugShowCheckedModeBanner: false,

      // iOS-style scroll behavior
      scrollBehavior: const CupertinoScrollBehavior().copyWith(
        physics: const BouncingScrollPhysics(
          parent: AlwaysScrollableScrollPhysics(),
        ),
        scrollbars: false,
      ),

      theme: ThemeData(
        brightness: Brightness.dark,
        fontFamily: 'ThmanyahSans',
        cupertinoOverrideTheme: const CupertinoThemeData(
          brightness: Brightness.dark,
          primaryColor: AppColors.primary,
          textTheme: CupertinoTextThemeData(
            textStyle: TextStyle(fontFamily: 'ThmanyahSans'),
            actionTextStyle: TextStyle(fontFamily: 'ThmanyahSans'),
            navTitleTextStyle: TextStyle(
              fontFamily: 'ThmanyahSans',
              fontWeight: FontWeight.w600,
            ),
            navLargeTitleTextStyle: TextStyle(
              fontFamily: 'ThmanyahSans',
              fontWeight: FontWeight.bold,
            ),
            tabLabelTextStyle: TextStyle(fontFamily: 'ThmanyahSans'),
            pickerTextStyle: TextStyle(fontFamily: 'ThmanyahSans'),
          ),
        ),
        scaffoldBackgroundColor: AppColors.background,
        textTheme: Typography.material2021(
          platform: TargetPlatform.iOS,
        ).white.apply(fontFamily: 'ThmanyahSans'),
        primaryTextTheme: Typography.material2021(
          platform: TargetPlatform.iOS,
        ).white.apply(fontFamily: 'ThmanyahSans'),
        appBarTheme: const AppBarTheme(
          backgroundColor: Colors.transparent,
          elevation: 0,
          toolbarHeight: 42, // تعديل الارتفاع إلى 42 للموازنة مع الأيقونات
          titleTextStyle: TextStyle(
            fontFamily: 'ThmanyahSans',
            fontSize: 22, // تكبير النصوص داخل الهيدر
            fontWeight: FontWeight.bold,
            color: Colors.white,
          ),
          systemOverlayStyle: SystemUiOverlayStyle.light,
        ),
        colorScheme: const ColorScheme.dark(
          primary: AppColors.primary,
          surface: AppColors.surface,
        ),
        switchTheme: SwitchThemeData(
          thumbColor: const WidgetStatePropertyAll<Color>(Colors.white),
          trackColor: WidgetStateProperty.resolveWith((states) {
            return states.contains(WidgetState.selected)
                ? const Color(0xFF71757E)
                : const Color(0xFF34373E);
          }),
          trackOutlineColor: WidgetStateProperty.resolveWith((states) {
            return states.contains(WidgetState.selected)
                ? Colors.white54
                : Colors.white24;
          }),
        ),

        // Disable Splash/Ripple but keep Focus for TV
        splashColor: Colors.transparent,
        highlightColor: Colors.transparent,
        hoverColor: Colors.transparent,
        focusColor: Colors.white24,
        splashFactory: NoSplash.splashFactory,

        elevatedButtonTheme: ElevatedButtonThemeData(
          style: ButtonStyle(
            splashFactory: NoSplash.splashFactory,
            overlayColor: WidgetStateProperty.resolveWith<Color>((states) {
              if (states.contains(WidgetState.focused)) return Colors.white24;
              return Colors.transparent;
            }),
          ),
        ),
        textButtonTheme: TextButtonThemeData(
          style: ButtonStyle(
            splashFactory: NoSplash.splashFactory,
            overlayColor: WidgetStateProperty.resolveWith<Color>((states) {
              if (states.contains(WidgetState.focused)) return Colors.white24;
              return Colors.transparent;
            }),
          ),
        ),
        outlinedButtonTheme: OutlinedButtonThemeData(
          style: ButtonStyle(
            splashFactory: NoSplash.splashFactory,
            overlayColor: WidgetStateProperty.resolveWith<Color>((states) {
              if (states.contains(WidgetState.focused)) return Colors.white24;
              return Colors.transparent;
            }),
          ),
        ),
        iconButtonTheme: IconButtonThemeData(
          style: ButtonStyle(
            splashFactory: NoSplash.splashFactory,
            overlayColor: WidgetStateProperty.resolveWith<Color>((states) {
              if (states.contains(WidgetState.focused)) return Colors.white24;
              return Colors.transparent;
            }),
          ),
        ),

        // Smooth page transitions
        pageTransitionsTheme: const PageTransitionsTheme(
          builders: {
            TargetPlatform.android: CupertinoPageTransitionsBuilder(),
            TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
            TargetPlatform.windows: CupertinoPageTransitionsBuilder(),
            TargetPlatform.macOS: CupertinoPageTransitionsBuilder(),
            TargetPlatform.linux: CupertinoPageTransitionsBuilder(),
            TargetPlatform.fuchsia: CupertinoPageTransitionsBuilder(),
          },
        ),
      ),
      navigatorObservers: [routeObserver],
      home: const SplashPage(),
      shortcuts: {
        ...WidgetsApp.defaultShortcuts,
        LogicalKeySet(LogicalKeyboardKey.select): const ActivateIntent(),
        LogicalKeySet(LogicalKeyboardKey.enter): const ActivateIntent(),
        LogicalKeySet(LogicalKeyboardKey.space): const ActivateIntent(),
        LogicalKeySet(LogicalKeyboardKey.numpadEnter): const ActivateIntent(),
      },
    );
  }
}
