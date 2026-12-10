import 'package:cuacfm/domain/repository/alerts_repository_contract.dart';
import 'package:cuacfm/injector/dependency_injector.dart';
import 'package:cuacfm/local-data-source/alerts_local_datasource.dart';
import 'package:cuacfm/local-data-source/wrapped_local_datasource.dart';
import 'package:cuacfm/translations/localizations.dart';
import 'package:cuacfm/translations/localizations_delegate.dart';
import 'package:cuacfm/ui/home/home_view.dart';
import 'package:cuacfm/ui/onboarding/onboarding_view.dart';
import 'package:cuacfm/utils/notification_subscription_contract.dart';
import 'package:cuacfm/utils/radiocom_colors.dart';
import 'package:cuacfm/utils/safe_map.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:firebase_analytics/firebase_analytics.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_crashlytics/firebase_crashlytics.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' as Foundation;
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:injector/injector.dart';
import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:cuacfm/ui/player/cuac_audio_handler.dart';
import 'package:just_audio/just_audio.dart';

@pragma('vm:entry-point')
Future<void> _firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  if (message.data['type'] == 'new_episode') {
    await AlertsLocalDataSource.saveFromBackground({
      'programName': message.notification?.title ?? '',
      'programLogoUrl': message.notification?.android?.imageUrl ?? message.data['logo_url'] ?? '',
      'rssUrl': message.data['rss_url'] ?? '',
      'episodeTitle': message.notification?.body ?? '',
      'episodeId': message.data['episode_id'] ?? '',
      'receivedAt': DateTime.now().toIso8601String(),
    });
  }
}

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Hive.initFlutter();
  await Hive.openBox('playlist');
  await Hive.openBox('favourites');
  await Hive.openBox('episodes_cache');
  await Hive.openBox('alerts');
  await Hive.openBox('episode_progress');
  await Hive.openBox('wrapped_${DateTime.now().year}');
  try {
    // Caché de Android Auto: opcional, nunca debe impedir o arranque.
    await Hive.openBox('aa_cache');
  } catch (_) {}
  if (DateTime.now().month == 2) await WrappedLocalDataSource.cleanOldData();

  ErrorWidget.builder =
      (FlutterErrorDetails details) => errorScreen(details.exception);
  DependencyInjector().loadModules();
  await Firebase.initializeApp();
  FlutterError.onError = FirebaseCrashlytics.instance.recordFlutterFatalError;
  WidgetsBinding.instance.platformDispatcher.onError = (error, stack) {
    FirebaseCrashlytics.instance.recordError(error, stack, fatal: true);
    return true;
  };

  final audioHandler = await AudioService.init(
    builder: () => CuacAudioHandler(Injector.appInstance.get<AudioPlayer>()),
    config: const AudioServiceConfig(
      androidNotificationChannelId: 'com.ryanheise.bg_demo.channel.audio',
      androidNotificationChannelName: 'CUAC FM',
      androidNotificationIcon: 'drawable/ic_notification',
      androidNotificationOngoing: true,
      androidStopForegroundOnPause: true,
      preloadArtwork: true,
      fastForwardInterval: Duration(seconds: 30),
      rewindInterval: Duration(seconds: 30),
    ),
  );
  Injector.appInstance.registerSingleton<CuacAudioHandler>(() => audioHandler);

  final audioSession = await AudioSession.instance;
  await audioSession.configure(const AudioSessionConfiguration.music());

  FirebaseMessaging.onBackgroundMessage(_firebaseMessagingBackgroundHandler);
  // Sen Activity (arranque en segundo plano desde Android Auto) estas chamadas
  // poden lanzar: non deben abortar main().
  try {
    await FirebaseMessaging.instance.requestPermission();
  } catch (e, st) {
    FirebaseCrashlytics.instance.recordError(e, st,
        reason: 'startup requestPermission', fatal: false);
  }
  try {
    await Injector.appInstance.get<AlertsRepositoryContract>().migratePending();
    Injector.appInstance.get<AlertsRepositoryContract>().cleanOldAlerts();
  } catch (e, st) {
    FirebaseCrashlytics.instance.recordError(e, st,
        reason: 'startup alerts migrate', fatal: false);
  }

  // Notificación cando a app estaba pechada
  try {
    final initialMessage = await FirebaseMessaging.instance.getInitialMessage();
    if (initialMessage != null) {
      _handleNotificationTap(initialMessage);
    }
  } catch (e, st) {
    FirebaseCrashlytics.instance.recordError(e, st,
        reason: 'startup getInitialMessage', fatal: false);
  }

  // Notificación en primeiro plano — gardar no historial
  FirebaseMessaging.onMessage.listen((message) {
    if (message.data['type'] == 'new_episode') {
      Injector.appInstance.get<AlertsRepositoryContract>().saveFromForeground({
        'programName': message.notification?.title ?? '',
        'programLogoUrl': message.notification?.android?.imageUrl ?? message.data['logo_url'] ?? '',
        'rssUrl': message.data['rss_url'] ?? '',
        'episodeTitle': message.notification?.body ?? '',
        'episodeId': message.data['episode_id'] ?? '',
        'receivedAt': DateTime.now().toIso8601String(),
      });
    }
  });

  // Notificación cando a app estaba en segundo plano
  FirebaseMessaging.onMessageOpenedApp.listen(_handleNotificationTap);

  final notificationSubscription =
      Injector.appInstance.get<NotificationSubscriptionContract>();
  notificationSubscription.resyncSubscriptions();
  FirebaseMessaging.instance.onTokenRefresh
      .listen((_) => notificationSubscription.resyncSubscriptions());
  //Setting SystmeUIMode
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge,
      overlays: [SystemUiOverlay.top, SystemUiOverlay.bottom]);

  runApp(MyApp());
}

// Notifiers globais para tema e locale — as pantallas subscribense a estes
final ValueNotifier<ThemeMode> appThemeModeNotifier = ValueNotifier(ThemeMode.system);
final ValueNotifier<Locale?> appLocaleNotifier = ValueNotifier(null);
final ValueNotifier<String?> pendingNotificationRssUrl = ValueNotifier(null);
final ValueNotifier<String?> pendingNotificationEpisodeId = ValueNotifier(null);
final ValueNotifier<Map<String, String>?> pendingManualNotification =
    ValueNotifier(null);

void _handleNotificationTap(RemoteMessage message) {
  final rssUrl = message.data['rss_url'] as String?;
  if (message.data['type'] == 'new_episode' ||
      (rssUrl != null && rssUrl.isNotEmpty)) {
    final episodeId = message.data['episode_id'] as String?;
    if (rssUrl != null) pendingNotificationRssUrl.value = rssUrl;
    if (episodeId != null) pendingNotificationEpisodeId.value = episodeId;
    return;
  }
  final title =
      message.notification?.title ?? (message.data['title'] as String?) ?? '';
  final body = message.notification?.body ??
      (message.data['body'] as String?) ??
      (message.data['message'] as String?) ??
      '';
  final image = message.notification?.android?.imageUrl ??
      (message.data['image'] as String?) ??
      (message.data['logo_url'] as String?) ??
      '';
  if (title.isNotEmpty || body.isNotEmpty) {
    pendingManualNotification.value = {
      'title': title,
      'body': body,
      'image': image,
    };
  }
}

void _applyThemeModeToApp(ThemeMode mode) {
  final isDark = mode == ThemeMode.dark ||
      (mode == ThemeMode.system &&
          WidgetsBinding.instance.platformDispatcher.platformBrightness == Brightness.dark);
  Injector.appInstance.registerSingleton<RadiocomColorsConract>(
    () => isDark ? RadiocomColorsDark() : RadiocomColorsLight(),
    override: true,
  );
  SystemChrome.setSystemUIOverlayStyle(SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    systemStatusBarContrastEnforced: false,
    systemNavigationBarColor: Colors.transparent,
    systemNavigationBarContrastEnforced: false,
    systemNavigationBarDividerColor: Colors.transparent,
    systemNavigationBarIconBrightness: isDark ? Brightness.light : Brightness.dark,
    statusBarIconBrightness: isDark ? Brightness.light : Brightness.dark,
  ));
}

class MyApp extends StatefulWidget {
  @override
  State<MyApp> createState() => _MyAppState();

  static void setThemeMode(ThemeMode mode) {
    _applyThemeModeToApp(mode);
    appThemeModeNotifier.value = mode;
  }

  static void setLocale(Locale? locale) {
    appLocaleNotifier.value = locale;
  }

  static Locale? parseLocale(String? value) {
    return _MyAppState._parseLocale(value);
  }
}

class _MyAppState extends State<MyApp> with WidgetsBindingObserver {
  late Brightness _brightness;
  bool _showOnboarding = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _brightness = WidgetsBinding.instance.platformDispatcher.platformBrightness;
    _applySystemChrome(_brightness);
    _loadThemeMode();
    _loadLocale();
    _loadOnboarding();
  }

  Future<void> _loadOnboarding() async {
    final prefs = await SharedPreferences.getInstance();
    final completed = prefs.getBool('onboarding_completed') ?? false;
    if (!completed) return;
    final lastVersion = prefs.getInt('onboarding_version') ?? 0;
    if (mounted && onboardingVersion <= lastVersion) setState(() => _showOnboarding = false);
  }

  Future<void> _loadLocale() async {
    final prefs = await SharedPreferences.getInstance();
    final value = prefs.getString('app_locale');
    appLocaleNotifier.value = _parseLocale(value);
  }

  static Locale? _parseLocale(String? value) {
    switch (value) {
      case 'gl': return const Locale('gl', 'ES');
      case 'es': return const Locale('es', 'ES');
      case 'en': return const Locale('en', 'US');
      case 'pt': return const Locale('pt', 'PT');
      default: return null; // sistema
    }
  }

  // ignore: unused_element
  void _setThemeMode(ThemeMode mode) {
    _applyThemeModeToApp(mode);
    appThemeModeNotifier.value = mode;
    if (mounted) setState(() {});
  }

  // ignore: unused_element
  void _setLocale(Locale? locale) {
    appLocaleNotifier.value = locale;
    if (mounted) setState(() {});
  }

  Future<void> _loadThemeMode() async {
    final prefs = await SharedPreferences.getInstance();
    final value = prefs.getString('theme_mode') ?? 'system';
    final mode = _parseThemeMode(value);
    _applyThemeModeToApp(mode);
    appThemeModeNotifier.value = mode;
  }

  static ThemeMode _parseThemeMode(String value) {
    switch (value) {
      case 'light': return ThemeMode.light;
      case 'dark': return ThemeMode.dark;
      default: return ThemeMode.system;
    }
  }

  @override
  void didChangePlatformBrightness() {
    final brightness = WidgetsBinding.instance.platformDispatcher.platformBrightness;
    if (brightness != _brightness) {
      setState(() { _brightness = brightness; });
      _applySystemChrome(brightness);
    }
  }

  void _applySystemChrome(Brightness brightness) {
    final isDark = brightness == Brightness.dark;
    SystemChrome.setSystemUIOverlayStyle(SystemUiOverlayStyle(
      systemStatusBarContrastEnforced: false,
      statusBarColor: Colors.transparent,
      systemNavigationBarColor: Colors.transparent,
      systemNavigationBarDividerColor: Colors.transparent,
      systemNavigationBarIconBrightness: isDark ? Brightness.light : Brightness.dark,
      statusBarIconBrightness: isDark ? Brightness.light : Brightness.dark,
    ));
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      Injector.appInstance.get<AlertsRepositoryContract>().migratePending();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<ThemeMode>(
      valueListenable: appThemeModeNotifier,
      builder: (context, themeMode, _) => ValueListenableBuilder<Locale?>(
        valueListenable: appLocaleNotifier,
        builder: (context, locale, __) => MaterialApp(
          debugShowCheckedModeBanner: false,
          showPerformanceOverlay: false,
          showSemanticsDebugger: false,
          checkerboardOffscreenLayers: false,
          themeMode: themeMode,
          locale: locale,
          supportedLocales: [
            const Locale('gl', 'ES'),
            const Locale('es', 'ES'),
            const Locale('en', 'US'),
            const Locale('pt', 'PT')
          ],
          localizationsDelegates: [
            LocalizationDelegate(),
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate
          ],
          localeResolutionCallback:
              (Locale? locale, Iterable<Locale> supportedLocales) {
            if (locale != null) {
              for (Locale supportedLocale in supportedLocales) {
                if (supportedLocale.languageCode == locale.languageCode) {
                  return supportedLocale;
                }
              }
            }
            return supportedLocales.first;
          },
          title: 'CUAC FM',
          navigatorObservers: [
            FirebaseAnalyticsObserver(analytics: FirebaseAnalytics.instance),
          ],
          theme: ThemeData(
            canvasColor: Colors.transparent,
            primarySwatch: Colors.grey,
            brightness: Brightness.light,
            fontFamily: 'PublicSans',
            typography: Typography.material2021(
              platform: TargetPlatform.android,
              englishLike:
                  Typography.englishLike2021.apply(fontFamily: 'PublicSans'),
              dense: Typography.dense2021.apply(fontFamily: 'PublicSans'),
              tall: Typography.tall2021.apply(fontFamily: 'PublicSans'),
            ),
          ),
          darkTheme: ThemeData(
            brightness: Brightness.dark,
            canvasColor: Colors.black,
            primarySwatch: Colors.blue,
            fontFamily: 'PublicSans',
            typography: Typography.material2021(
              platform: TargetPlatform.android,
              englishLike:
                  Typography.englishLike2021.apply(fontFamily: 'PublicSans'),
              dense: Typography.dense2021.apply(fontFamily: 'PublicSans'),
              tall: Typography.tall2021.apply(fontFamily: 'PublicSans'),
            ),
          ),
          builder: (context, child) => DefaultTextStyle(
            style: const TextStyle(
                fontFamily: 'PublicSans', decoration: TextDecoration.none),
            child: child!,
          ),
          home: _showOnboarding
              ? OnboardingView(onFinished: () {
                  setState(() => _showOnboarding = false);
                })
              : MyHomePage(title: 'Benvida a CUAC FM'),
        ),
      ),
    );
  }
}

Widget errorScreen(dynamic detailsException) {
  var _localization = Injector.appInstance.get<CuacLocalization>();
  return Scaffold(
      appBar: AppBar(
        backgroundColor:
            Injector.appInstance.get<RadiocomColorsConract>().white,
        title:
            Text(SafeMap.safe(_localization.translateMap('error'), ["title"])),
      ),
      body: Container(
          color: Injector.appInstance.get<RadiocomColorsConract>().white,
          child: Padding(
            padding: EdgeInsets.all(20.0),
            child: Foundation.kReleaseMode
                ? Center(
                    child: Text(
                        SafeMap.safe(
                            _localization.translateMap('error'), ["message"]),
                        style: TextStyle(fontSize: 24.0)))
                : SingleChildScrollView(
                    child: Text('Exception Details:\n\n$detailsException')),
          )));
}
