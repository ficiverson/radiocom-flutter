import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'package:hive_flutter/hive_flutter.dart';

import 'package:flutter/foundation.dart' as Foundation;
import 'package:animations/animations.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:cuacfm/domain/repository/radiocom_repository_contract.dart';
import 'package:cuacfm/injector/dependency_injector.dart';
import 'package:cuacfm/models/episode.dart';
import 'package:cuacfm/ui/wrapped/wrapped_view.dart';
import 'package:cuacfm/ui/wrapped/wrapped_banner.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:cuacfm/models/new.dart';
import 'package:cuacfm/models/now.dart';
import 'package:cuacfm/models/outstanding.dart';
import 'package:cuacfm/models/program.dart';
import 'package:cuacfm/models/radiostation.dart';
import 'package:cuacfm/models/time_table.dart';
import 'package:cuacfm/translations/localizations.dart';
import 'package:cuacfm/ui/home/home_presenter.dart';
import 'package:cuacfm/utils/bottom_bar.dart';
import 'package:cuacfm/utils/custom_image.dart';
import 'package:cuacfm/utils/player_view.dart';
import 'package:cuacfm/utils/radiocom_colors.dart';
import 'package:cuacfm/utils/safe_map.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:injector/injector.dart';
import 'package:intl/intl.dart';
import 'package:cuacfm/ui/episode-detail/episode_detail_view.dart';
import 'package:html/parser.dart' as html_parser;
import 'dart:convert';
import 'package:cuacfm/main.dart' show appThemeModeNotifier, appLocaleNotifier, pendingNotificationRssUrl, pendingNotificationEpisodeId, pendingManualNotification;
import 'package:cuacfm/ui/notification-detail/notification_detail_view.dart';
import 'package:firebase_analytics/firebase_analytics.dart';

class MyHomePage extends StatefulWidget {
  final String title;

  MyHomePage({Key? key, required this.title}) : super(key: key);

  @override
  MyHomePageState createState() => new MyHomePageState();
}

class MyHomePageState extends State<MyHomePage>
    with WidgetsBindingObserver, TickerProviderStateMixin
    implements HomeView {
  late HomePresenter _presenter;
  late MediaQueryData queryData;
  late BuildContext context;
  final GlobalKey<ScaffoldState> scaffoldKey = new GlobalKey<ScaffoldState>();
  BottomBarOption bottomBarOption = BottomBarOption.HOME;
  bool shouldShowPlayer = false;
  String _userName = '';
  bool _wrappedBannerClosed = false;
  final ScrollController _homeScrollController = ScrollController();
  double _homeScrollOffset = 0.0;
  final PageController _newsPageController = PageController();
  int _currentNewsPage = 0;
  Now _nowProgram = Now.mock();
  Outstanding? _outstanding;
  Outstanding? _outstanding2;
  final PageController _outstandingPageController = PageController(viewportFraction: 0.92);
  int _currentOutstandingPage = 0;
  List<Program> _podcast = [];
  List<Program> _favorites = [];
  final Map<String, bool> _podcastHasEpisodes = {};
  bool _episodesChecked = false;
  String? _loadingRssUrl;
  Program? _noticiasProgram;
  List<Episode> _noticiasEpisodes = [];
  bool _noticiasLoading = false;
  List<New> _lastNews = [];
  List<TimeTable> _timeTable = [];
  List<TimeTable> _recentPodcast = [];
  List<TimeTable> _weeklyPodcast = [];
  final Map<String, String> _episodeTitleByCard = {};
  final Set<String> _resolvingCard = {};
  List categories = [];
  Map<int, List<Program>> _podcastByCategory = {};
  RadiocomColorsConract _colors =
      Injector.appInstance.get<RadiocomColorsConract>();
  bool isLoadingHome = true;
  bool isLoadingPodcast = true;
  bool _navigatingFromNotification = false;
  bool isLoadingNews = true;
  bool isEmptyHome = false;
  bool isEmptyPodcast = false;
  bool isEmptyNews = false;
  bool isTimeTableEmpty = false;
  bool isLoadingPlay = false;
  SnackBar? snackBarConnection;
  var connectionSubscription;
  bool isContentUpdated = true;
  bool isDarkModeEnabled = false;
  bool _isPodcastPaused = false;
  Timer? _liveRefreshTimer;
  CuacLocalization _localization = Injector.appInstance.get<CuacLocalization>();
  double _playButtonScale = 1.0;

  MyHomePageState() {
    DependencyInjector().injectByView(this);
  }

  @override
  Widget build(BuildContext context) {
    this.context = context;
    queryData = MediaQuery.of(context);
    _colors = Injector.appInstance.get<RadiocomColorsConract>();
    _localization = Injector.appInstance.get<CuacLocalization>();
    if (_presenter.currentPlayer.isPodcast && !_isPodcastPaused) {
      shouldShowPlayer = _presenter.currentPlayer.isPlaying() || _presenter.currentPlayer.isPaused();
    }
    final themeMode = appThemeModeNotifier.value;
    final isDark = themeMode == ThemeMode.dark ||
        (themeMode == ThemeMode.system && queryData.platformBrightness == Brightness.dark);
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        systemStatusBarContrastEnforced: false,
        statusBarBrightness: isDark ? Brightness.dark : Brightness.light,
        statusBarIconBrightness: isDark ? Brightness.light : Brightness.dark,
        systemNavigationBarColor: Colors.transparent,
        systemNavigationBarContrastEnforced: false,
        systemNavigationBarIconBrightness: isDark ? Brightness.light : Brightness.dark,
      ),
      child: Stack(
        children: [
          Scaffold(
      key: scaffoldKey,
      backgroundColor: _colors.palidwhite,
      appBar: PreferredSize(
        preferredSize: Size.fromHeight(60),
        child: Container(
          width: double.infinity,
          padding: EdgeInsets.fromLTRB(0.0, queryData.padding.top + 12.0, 0.0, 12.0),
          decoration: BoxDecoration(
            color: _colors.palidwhite,
          ),
          child: Center(
            child: SizedBox(
              height: 36,
              child: CustomImage(
                resPath: "assets/graphics/cuac-logo-v2.png",
                radius: 0.0,
                background: false,
              ),
            ),
          ),
        ),
      ),
      body: PageTransitionSwitcher(
        transitionBuilder: (
          Widget child,
          Animation<double> animation,
          Animation<double> secondaryAnimation,
        ) {
          return FadeThroughTransition(
            animation: animation,
            secondaryAnimation: secondaryAnimation,
            child: child,
          );
        },
        child: _getBodyLayout(),
      ),
      bottomNavigationBar: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          PlayerView(
            shouldShow: shouldShowPlayer,
            isPlayingAudio: _presenter.currentPlayer.isPlaying(),
            title: _presenter.currentPlayer.isPodcast
                ? _presenter.currentPlayer.currentSong
                : "On Air: ${_getCurrentTimeTable()?.name ?? (_timeTable.isNotEmpty ? 'Continuidade CUAC FM' : _nowProgram.name)}",
            subtitle: _presenter.currentPlayer.isPodcast
                ? (_presenter.currentPlayer.episode?.title ?? "")
                : _getLiveSubtitle(),
            onDetailClicked: () {
              _presenter.onPodcastControlsClicked(
                _presenter.currentPlayer.episode,
                liveProgram: _presenter.currentPlayer.isPodcast
                    ? null
                    : _getCurrentTimeTable(),
              );
            },
            onCloseClicked: () {
              _presenter.onStopPlayer();
            },
            onMultimediaClicked: (isPlaying) {
              if (isPlaying) {
                _presenter.onPausePlayer();
              } else {
                if (_presenter.currentPlayer.isPodcast) {
                  _presenter.onSelectedEpisode();
                } else {
                  _presenter.onLiveSelected(_nowProgram);
                }
              }
            },
          ),
          BottomBar(
            selectedOption: bottomBarOption,
            onOptionSelected: (option, isMenu) {
              if (isMenu) {
                _presenter.onMenuClicked();
              } else {
                if (!mounted) return;
                if (bottomBarOption == BottomBarOption.HOME && _homeScrollController.hasClients) {
                  _homeScrollOffset = _homeScrollController.offset;
                }
                setState(() {
                  bottomBarOption = option;
                });
                _logTabScreen(option);
                if (option == BottomBarOption.FAVOURITES) {
                  _presenter.loadFavorites();
                }
                if (option == BottomBarOption.HOME) {
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    if (_homeScrollController.hasClients) {
                      _homeScrollController.jumpTo(_homeScrollOffset);
                    }
                  });
                }
              }
            },
          ),
        ],
      ),
    ),
          if (_navigatingFromNotification)
            Container(
              color: _colors.palidwhite.withValues(alpha: 0.85),
              child: Center(
                child: CircularProgressIndicator(
                  color: const Color(0xFF1A1A1A),
                  strokeWidth: 2.5,
                ),
              ),
            ),
        ],
      ),
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.resumed:
        _loadUserName();
        if (!isContentUpdated) {
          isContentUpdated = true;
          _presenter.onHomeResumed();
        }
        break;
      case AppLifecycleState.paused:
        isContentUpdated = false;
        break;
      default:
        break;
    }
  }

  @override
  void dispose() {
    _liveRefreshTimer?.cancel();
    connectionSubscription.cancel();
    _presenter.currentPlayer.onUpdate = null;
    _outstandingPageController.dispose();
    _homeScrollController.dispose();
    Injector.appInstance.removeByKey<HomeView>();
    WidgetsBinding.instance.removeObserver(this);
    appThemeModeNotifier.removeListener(_onAppSettingsChanged);
    appLocaleNotifier.removeListener(_onAppSettingsChanged);
    pendingNotificationRssUrl.removeListener(_onPendingNotification);
    pendingManualNotification.removeListener(_onPendingManualNotification);
    super.dispose();
  }

  void _onAppSettingsChanged() {
    if (mounted) setState(() {});
  }

  String stripHtml(String html) {
    final doc = html_parser.parse(html);
    return doc.body?.text.trim() ?? '';
  }

  Program? findPodcastByName(String url) {
    final matches = _podcast.where((element) => url == element.rssUrl);
    return matches.isEmpty ? null : matches.first;
  }

  generatePodcast() {
    _podcastByCategory = {};
    int index = 0;
    categories.forEach((category) {
      List<Program> categoryPodcast = _podcast
          .where((e) => e.categoryType == category)
          .toList();
      if (categoryPodcast.isNotEmpty) {
        categoryPodcast.shuffle(Random(DateTime.now().day));
      }
      _podcastByCategory[index] = categoryPodcast;
      index++;
    });
  }

  Widget getLoadingState() {
    return _SkeletonLoading(colors: _colors);
  }

  @override
  void initState() {
    super.initState();
   if (!Foundation.kIsWeb && Platform.isAndroid) {
  MethodChannel(
    'cuacfm.flutter.io/changeScreen',
  ).invokeMethod('changeScreen', {"currentScreen": "main", "close": false}).catchError((_) => null);
}
    _presenter = Injector.appInstance.get<HomePresenter>();
    _loadUserName();
    _loadCachedPrograms();
    _presenter.init();
    _presenter.onSetScreen();
    _nowProgram = new Now.mock();

    categories.addAll(ProgramCategories.values);
    categories.shuffle(Random(DateTime.now().day));

    _presenter.onGetToken();
    final brightness = WidgetsBinding.instance.platformDispatcher.platformBrightness;
    final isDark = brightness == Brightness.dark;
    SystemChrome.setSystemUIOverlayStyle(SystemUiOverlayStyle(
      systemStatusBarContrastEnforced: false,
      statusBarColor: Colors.transparent,
      statusBarBrightness: isDark ? Brightness.dark : Brightness.light,
      statusBarIconBrightness: isDark ? Brightness.light : Brightness.dark,
      systemNavigationBarColor: Colors.transparent,
      systemNavigationBarContrastEnforced: false,
      systemNavigationBarDividerColor: Colors.transparent,
      systemNavigationBarIconBrightness: isDark ? Brightness.light : Brightness.dark,
    ));

    connectionSubscription = Connectivity().onConnectivityChanged.listen((
      List<ConnectivityResult> connections,
    ) {
      final connection = connections.isNotEmpty ? connections.first : ConnectivityResult.none;
      if (connections.isEmpty || connections.contains(ConnectivityResult.none) && connections.length == 1) {
        new Timer(new Duration(milliseconds: 1200), () {
          Connectivity().checkConnectivity().then((List<ConnectivityResult> results) {
            final currentValue = results.isNotEmpty ? results.first : ConnectivityResult.none;
            if (results.isEmpty || (results.contains(ConnectivityResult.none) && results.length == 1)) {
              _presenter.currentPlayer.restorePlayer(currentValue);
              if (!mounted) return;
              setState(() {});
              onConnectionError();
            } else {
              _presenter.currentPlayer.restorePlayer(currentValue);
              onConnectionSuccess();
            }
          });
        });
      } else {
        _presenter.currentPlayer.restorePlayer(connection);
        onConnectionSuccess();
      }
    });

    _presenter.currentTimer.timerCallback = (finnish) {
      _presenter.currentPlayer.stop();
      if (mounted) {
        if (finnish) {
          setState(() {});
        }
      }
    };

    _liveRefreshTimer = Timer.periodic(const Duration(seconds: 60), (_) {
      if (mounted) _presenter.onHomeResumed();
    });

    _registerPlayerUpdates();

    WidgetsBinding.instance.addObserver(this);
    appThemeModeNotifier.addListener(_onAppSettingsChanged);
    appLocaleNotifier.addListener(_onAppSettingsChanged);
    pendingNotificationRssUrl.addListener(_onPendingNotification);
    if (pendingNotificationRssUrl.value != null) {
      setState(() => _navigatingFromNotification = true);
    }
    pendingManualNotification.addListener(_onPendingManualNotification);
    if (pendingManualNotification.value != null) {
      WidgetsBinding.instance.addPostFrameCallback(
          (_) => _onPendingManualNotification());
    }
  }

  void _onPendingManualNotification() {
    final data = pendingManualNotification.value;
    if (data == null || !mounted) return;
    pendingManualNotification.value = null;
    Navigator.of(context).push(PageRouteBuilder(
      settings: const RouteSettings(name: "notificationdetail"),
      pageBuilder: (_, __, ___) => NotificationDetailPage(
        title: data['title'] ?? '',
        body: data['body'] ?? '',
        imageUrl: data['image'] ?? '',
      ),
      transitionsBuilder: (_, animation, __, child) =>
          FadeTransition(opacity: animation, child: child),
      transitionDuration: const Duration(milliseconds: 200),
    ));
  }

  void _onPendingNotification() {
    if (pendingNotificationRssUrl.value != null && mounted) {
      setState(() => _navigatingFromNotification = true);
      _tryNavigateToNotificationProgram();
    }
  }

  void _tryNavigateToNotificationProgram() {
    final rssUrl = pendingNotificationRssUrl.value;
    if (rssUrl == null || isLoadingPodcast || _podcast.isEmpty) return;
    Program? program;
    try {
      program = _podcast.firstWhere((p) => p.rssUrl == rssUrl);
    } catch (_) {
      try {
        final sanitized = rssUrl.replaceAll(RegExp(r'[^a-zA-Z0-9_]'), '_');
        program = _podcast.firstWhere((p) =>
            p.rssUrl.replaceAll(RegExp(r'[^a-zA-Z0-9_]'), '_').startsWith(sanitized) ||
            sanitized.startsWith(p.rssUrl.replaceAll(RegExp(r'[^a-zA-Z0-9_]'), '_')));
      } catch (_) {}
    }
    if (program == null) {
      pendingNotificationRssUrl.value = null;
      pendingNotificationEpisodeId.value = null;
      if (mounted) setState(() => _navigatingFromNotification = false);
      return;
    }
    final episodeId = pendingNotificationEpisodeId.value;
    pendingNotificationRssUrl.value = null;
    pendingNotificationEpisodeId.value = null;
    _navigateToEpisode(program, episodeId);
  }

  Future<void> _navigateToEpisode(Program program, String? episodeId) async {
    try {
      final repo = Injector.appInstance.get<CuacRepositoryContract>();
      final result = await repo.getEpisodes(program.rssUrl);
      final episodes = result.data ?? [];
      if (episodes.isEmpty) {
        if (mounted) {
          setState(() => _navigatingFromNotification = false);
          _presenter.onPodcastClicked(program);
        }
        return;
      }
      Episode episode = episodes.first;
      if (episodeId != null) {
        try {
          episode = episodes.firstWhere((e) => e.link.contains(episodeId));
        } catch (_) {}
      }
      if (mounted) {
        setState(() => _navigatingFromNotification = false);
        _presenter.router.goToEpisodeDetail(episode, program);
      }
    } catch (_) {
      if (mounted) {
        setState(() => _navigatingFromNotification = false);
        _presenter.onPodcastClicked(program);
      }
    }
  }

  @override
  void onConnectionError() {
    if (snackBarConnection == null) {
      ScaffoldMessenger.of(context).removeCurrentSnackBar();
      snackBarConnection = SnackBar(
        key: Key("connection_snackbar"),
        duration: Duration(seconds: 3),
        content: Text(
          SafeMap.safe(_localization.translateMap("error"), ["internet_error"]),
        ),
      );
      ScaffoldMessenger.of(context).showSnackBar(snackBarConnection!);
    }
  }

  void _loadCachedPrograms() {
    try {
      final box = Hive.box('episodes_cache');
      final cached = box.get('programmes_list') as String?;
      if (cached != null) {
        final list = (jsonDecode(cached) as List)
            .map((m) => Program.fromFavorite(m as Map))
            .toList();
        if (list.isNotEmpty && mounted) {
          setState(() {
            _podcast = list;
            isLoadingPodcast = false;
          });
          generatePodcast();
          _tryNavigateToNotificationProgram();
        }
      }
    } catch (_) {}
  }

  @override
  void onConnectionSuccess() {
    ScaffoldMessenger.of(context).removeCurrentSnackBar();
    snackBarConnection = null;
  }

  @override
  void onDarkModeStatus(bool status) {
    setState(() {
      isDarkModeEnabled = status;
      setBrightness();
    });
  }

  void _logTabScreen(BottomBarOption option) {
    const names = {
      BottomBarOption.HOME: 'home',
      BottomBarOption.SEARCH: 'podcasts',
      BottomBarOption.NEWS: 'news',
      BottomBarOption.FAVOURITES: 'favourites',
    };
    final name = names[option];
    if (name != null) {
      FirebaseAnalytics.instance.logScreenView(screenName: name);
    }
  }

  @override
  void onMenuReturn(BottomBarOption option) {
    if (!mounted) return;
    setState(() {
      bottomBarOption = option;
    });
    _logTabScreen(option);
  }

  @override
  void onLiveDataError(error) {
    _nowProgram = Now.mock();
  }

  @override
  void onLoadLiveData(Now now) {
    if (!mounted) return;
    setState(() {
      _nowProgram = now;
      _syncLivePlayerInfo();
    });
  }

  @override
  void onLoadNews(List<New> news) {
    isLoadingNews = false;
    isEmptyNews = news.isEmpty;
    if (bottomBarOption == BottomBarOption.NEWS) {
      if (!mounted) return;
      setState(() {
        _lastNews = news;
      });
    } else {
      _lastNews = news;
    }
  }

  @override
  @override
  void onLoadFavorites(List<Program> favorites) {
    if (!mounted) return;
    setState(() => _favorites = favorites);
  }

  String _freshLogo(Program program) {
    try {
      final match = _podcast.firstWhere((p) => p.rssUrl == program.rssUrl);
      if (match.logoUrl.isNotEmpty) return match.logoUrl;
    } catch (_) {}
    return program.logoUrl;
  }

  void onLoadPodcasts(List<Program> podcasts) {
    isLoadingPodcast = false;
    isEmptyPodcast = podcasts.isEmpty;
    _tryNavigateToNotificationProgram();
    try {
      final box = Hive.box('episodes_cache');
      box.put('programmes_list', jsonEncode(podcasts.map((p) => p.toMap()).toList()));
    } catch (_) {}
    if (bottomBarOption == BottomBarOption.SEARCH) {
      if (!mounted) return;
      setState(() {
        _podcast = podcasts;
        generatePodcast();
      });
    } else {
      _podcast = podcasts;
      generatePodcast();
    }
    _checkPodcastEpisodes(podcasts);
    _loadNoticiasCoruna(podcasts);
  }

  void _loadNoticiasCoruna(List<Program> podcasts) async {
    if (_noticiasLoading) return;
    Program? program;
    for (final p in podcasts) {
      final url = p.rssUrl.toLowerCase();
      final name = p.name.toLowerCase();
      if (url.contains('noticias-de-coruna') ||
          (name.contains('noticias') && name.contains('coru'))) {
        program = p;
        break;
      }
    }
    if (program == null || program.rssUrl.isEmpty) return;
    _noticiasLoading = true;
    _noticiasProgram = program;
    try {
      final result = await Injector.appInstance
          .get<CuacRepositoryContract>()
          .getEpisodes(program.rssUrl);
      final episodes = List<Episode>.from(result.data ?? []);
      episodes.sort((a, b) => b.pubDate.compareTo(a.pubDate));
      if (mounted) {
        setState(() => _noticiasEpisodes = episodes.take(4).toList());
      }
    } catch (_) {}
    _noticiasLoading = false;
  }

  int _currentIsoWeek() {
    final now = DateTime.now();
    final jan4 = DateTime(now.year, 1, 4);
    final firstMonday = jan4.subtract(Duration(days: jan4.weekday - 1));
    return now.year * 53 + now.difference(firstMonday).inDays ~/ 7;
  }

  void _checkPodcastEpisodes(List<Program> podcasts) async {
    final box = Hive.box('episodes_cache');
    final cachedWeek = box.get('week') as int?;
    final currentWeek = _currentIsoWeek();

    if (cachedWeek == currentWeek) {
      // Caché válida: cargar directamente sen peticións
      for (final p in podcasts) {
        if (p.rssUrl.isEmpty) continue;
        final cached = box.get(p.rssUrl);
        if (cached != null) _podcastHasEpisodes[p.rssUrl] = cached as bool;
      }
      if (mounted) setState(() => _episodesChecked = true);
      return;
    }

    // Caché expirada ou inexistente: facer peticións e gardar
    final repo = Injector.appInstance.get<CuacRepositoryContract>();
    for (final p in podcasts) {
      if (!mounted) return;
      if (p.rssUrl.isEmpty) continue;
      try {
        final result = await repo.getEpisodes(p.rssUrl);
        final hasEpisodes = (result.data ?? []).isNotEmpty;
        _podcastHasEpisodes[p.rssUrl] = hasEpisodes;
        await box.put(p.rssUrl, hasEpisodes);
      } catch (_) {
        _podcastHasEpisodes[p.rssUrl] = false;
        await box.put(p.rssUrl, false);
      }
    }
    await box.put('week', currentWeek);
    if (mounted) setState(() => _episodesChecked = true);
  }

  @override
  void onLoadRadioStation(RadioStation station) {
    Injector.appInstance.registerSingleton<RadioStation>(
      () => station,
      override: true,
    );
  }

  @override
  void onLoadRecents(List<TimeTable> programsTimeTable) {
    isLoadingHome = false;
    isEmptyHome = programsTimeTable.isEmpty;
    if (bottomBarOption == BottomBarOption.HOME) {
      if (!mounted) return;
      setState(() {
        _updateRecentPodcasts(programsTimeTable);
      });
    } else {
      _updateRecentPodcasts(programsTimeTable);
    }
  }

  @override
  void onLoadRecentsError(error) {
    isLoadingHome = false;
    isEmptyHome = true;
    if (bottomBarOption == BottomBarOption.HOME) {
      if (!mounted) return;
      setState(() {});
    }
  }

  @override
  void onLoadTimetable(List<TimeTable> programsTimeTable) {
    if (!mounted) return;
    final now = DateTime.now();
    final monday = DateTime(now.year, now.month, now.day).subtract(Duration(days: now.weekday - 1));
    final nextMonday = monday.add(const Duration(days: 7));
    setState(() {
      isTimeTableEmpty = programsTimeTable.isEmpty;
      _timeTable = programsTimeTable
          .where((t) => !t.start.isBefore(monday) && t.start.isBefore(nextMonday))
          .toList()
          ..sort((a, b) => a.start.compareTo(b.start));
      _syncLivePlayerInfo();
    });
  }

  void _syncLivePlayerInfo() {
    if (!_presenter.currentPlayer.isPlaying() || _presenter.currentPlayer.isPodcast) return;
    final current = _getCurrentTimeTable();
    const continuityName = "Continuidade CUAC FM";
    final name = current?.name ?? (_timeTable.isNotEmpty ? continuityName : _nowProgram.name);
    final rawImage = current?.logoUrl ?? _nowProgram.logoUrl;
    final image = (rawImage.startsWith('assets/') || rawImage.contains('default-programme-photo'))
        ? "https://cuacfm.org/wp-content/uploads/2026/04/cuac_music_cover.png"
        : rawImage;
    _presenter.currentPlayer.currentSong = name;
    _presenter.currentPlayer.currentImage = image;
  }

  @override
  void onLoadOutstanding(Outstanding outstanding) {
    if (!mounted) return;
    setState(() {
      _outstanding = outstanding;
    });
  }

  @override
  void onLoadOutstandingError(error) {
    _outstanding = null;
  }

  @override
  void onLoadOutstanding2(Outstanding outstanding) {
    if (!mounted) return;
    setState(() {
      _outstanding2 = outstanding;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_outstandingPageController.hasClients) {
        _outstandingPageController.jumpToPage(0);
      }
    });
  }

  @override
  void onNewsError(error) {
    isLoadingNews = false;
    isEmptyNews = true;
    if (bottomBarOption == BottomBarOption.NEWS) {
      if (!mounted) return;
      setState(() {});
    }
  }

  @override
  void onNotifyUser(StatusPlayer status) {
    if (!mounted) return;
    setState(() {
      isLoadingPlay = false;
      if (status == StatusPlayer.PLAYING) {
        _isPodcastPaused = false;
        shouldShowPlayer = true;
      } else if (status == StatusPlayer.PAUSED) {
        _isPodcastPaused = true;
        shouldShowPlayer = true;
      } else if (status == StatusPlayer.FAILED) {
        _isPodcastPaused = false;
        shouldShowPlayer = false;
      } else if (status == StatusPlayer.STOP) {
        _isPodcastPaused = false;
        shouldShowPlayer = false;
      }
    });
  }

  @override
  void onPodcastError(error) {
    isLoadingPodcast = false;
    isEmptyPodcast = true;
    if (bottomBarOption == BottomBarOption.SEARCH) {
      if (!mounted) return;
      setState(() {});
    }
  }

  @override
  void onRadioStationError(error) {
    if (snackBarConnection == null) {
      ScaffoldMessenger.of(context).removeCurrentSnackBar();
      final snackBar = SnackBar(
        content: Text(
          SafeMap.safe(_localization.translateMap("error"), [
            "connection_error",
          ]),
        ),
        action: SnackBarAction(
          label: SafeMap.safe(_localization.translateMap("actions"), ["close"]),
          onPressed: () {
            ScaffoldMessenger.of(context).hideCurrentSnackBar();
          },
        ),
      );
      ScaffoldMessenger.of(context).showSnackBar(snackBar);
    }
  }

  //view generation

  @override
  void onTimetableError(error) {
    isTimeTableEmpty = true;
  }

  List<Program> podcastByCategory(int index) {
    return _podcastByCategory[index] ?? [];
  }

  void setBrightness() {
    final themeMode = appThemeModeNotifier.value;
    final systemBrightness = WidgetsBinding.instance.platformDispatcher.platformBrightness;
    final isDark = themeMode == ThemeMode.dark ||
        (themeMode == ThemeMode.system && systemBrightness == Brightness.dark);
    if (!isDark) {
      Injector.appInstance.registerSingleton<RadiocomColorsConract>(
        () => RadiocomColorsLight(),
        override: true,
      );
      SystemChrome.setSystemUIOverlayStyle(SystemUiOverlayStyle(
          systemStatusBarContrastEnforced: false,
          statusBarColor: Colors.transparent,
          statusBarBrightness: Brightness.light,
          statusBarIconBrightness: Brightness.dark,
          systemNavigationBarColor: Colors.transparent,
          systemNavigationBarContrastEnforced: false,
          systemNavigationBarDividerColor: Colors.transparent,
          systemNavigationBarIconBrightness: Brightness.dark));
    } else {
      Injector.appInstance.registerSingleton<RadiocomColorsConract>(
        () => RadiocomColorsDark(),
        override: true,
      );
      SystemChrome.setSystemUIOverlayStyle(SystemUiOverlayStyle(
          systemStatusBarContrastEnforced: false,
          statusBarColor: Colors.transparent,
          statusBarBrightness: Brightness.dark,
          statusBarIconBrightness: Brightness.light,
          systemNavigationBarColor: Colors.transparent,
          systemNavigationBarContrastEnforced: false,
          systemNavigationBarDividerColor: Colors.transparent,
          systemNavigationBarIconBrightness: Brightness.light));
    }
  }

  showTimeTableEmptySnackbar() {
    if (snackBarConnection == null) {
      ScaffoldMessenger.of(context).removeCurrentSnackBar();
      final snackBar = SnackBar(
        content: Text(
          SafeMap.safe(_localization.translateMap("error"), [
            "connection_error",
          ]),
        ),
        action: SnackBarAction(
          label: SafeMap.safe(_localization.translateMap("actions"), ["close"]),
          onPressed: () {
            ScaffoldMessenger.of(context).hideCurrentSnackBar();
          },
        ),
      );
      ScaffoldMessenger.of(context).showSnackBar(snackBar);
    }
  }

  Widget _getBodyLayout() {
    Widget content;
    switch (bottomBarOption) {
      case BottomBarOption.HOME:
        content = _getHomeLayout();
        break;
      case BottomBarOption.SEARCH:
        content = isLoadingPodcast ? getLoadingState() : _getSearchLayout();
        break;
      case BottomBarOption.NEWS:
        content = isLoadingNews ? getLoadingState() : _getNewsLayout();
        break;
      case BottomBarOption.FAVOURITES:
        content = _getFavouritesLayout();
        break;
      default:
        content = _getHomeLayout();
        break;
    }
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 200),
      switchInCurve: Curves.easeOut,
      switchOutCurve: Curves.easeIn,
      transitionBuilder: (child, animation) =>
          FadeTransition(opacity: animation, child: child),
      child: KeyedSubtree(
        key: ValueKey(bottomBarOption),
        child: content,
      ),
    );
  }

  Widget _getCategoriesLayout() {
    return Container(
      color: _colors.palidwhite,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(15.0, 28.0, 15.0, 16.0),
            child: Text(
              SafeMap.safe(_localization.translateMap("home"), ["categories"]),
              textAlign: TextAlign.left,
              style: TextStyle(
                letterSpacing: 0,
                color: _colors.font,
                fontSize: 23,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(15.0, 0.0, 15.0, 12.0),
            child: GridView.builder(
              key: PageStorageKey<String>("search_categories_all"),
              physics: NeverScrollableScrollPhysics(),
              shrinkWrap: true,
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 2,
                crossAxisSpacing: 12.0,
                mainAxisSpacing: 12.0,
                childAspectRatio: 1.6,
              ),
              itemCount: categories.length,
              itemBuilder: (_, int index) {
                final List<Color> categoryColors = [
                  Color(0xFFFF1744), // TV — vermello vivo
                  Color(0xFF2979FF), // News — azul eléctrico
                  Color(0xFF00E676), // Sports — verde neón
                  Color(0xFFD500F9), // Society — magenta
                  Color(0xFFFF9100), // Education — laranxa intenso
                  Color(0xFFFF4081), // Comedy — rosa chicle
                  Color(0xFF1DE9B6), // Music — turquesa
                  Color(0xFF3D5AFE), // Science — azul índigo vivo
                  Color(0xFFFF6D00), // Arts — laranxa lume
                  Color(0xFF76FF03), // Government — verde lima
                  Color(0xFF00B0FF), // Health — azul ceo
                  Color(0xFFFFEA00), // Tech — amarelo
                ];
                final color = categoryColors[index % categoryColors.length];
                return GestureDetector(
                  onTap: () {
                    _presenter.onSeeCategory(
                      podcastByCategory(index),
                      Program.getCategory(categories[index]),
                    );
                  },
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        Image.asset(
                          Program.getImages(categories[index]),
                          fit: BoxFit.cover,
                          errorBuilder: (_, __, ___) => Container(color: color),
                        ),
                        Container(
                          decoration: BoxDecoration(
                            color: color.withValues(alpha: 0.55),
                          ),
                        ),
                        Center(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                            child: Text(
                              Program.getCategory(categories[index]),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 18,
                                fontWeight: FontWeight.w700,
                                letterSpacing: 0,
                                height: 1.2,
                                shadows: [
                                  Shadow(
                                    color: Colors.black.withValues(alpha: 0.4),
                                    blurRadius: 4,
                                    offset: Offset(0, 1),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _getHomeLayout() {
    return Container(
      key: Key("welcome_container"),
      color: _colors.palidwhite,
      width: queryData.size.width,
      height: queryData.size.height,
      child: SingleChildScrollView(
        key: PageStorageKey<String>(BottomBarOption.HOME.toString()),
        controller: _homeScrollController,
        physics: BouncingScrollPhysics(),
        child: Container(
          color: _colors.palidwhite,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Padding(
                key: Key("welcome_message_home"),
                padding: EdgeInsets.fromLTRB(20.0, 10.0, 20.0, 16.0),
                child: Text(
                  _getWelcomeText(),
                  style: TextStyle(
                    letterSpacing: 0,
                    color: _colors.fontH1,
                    fontSize: 24,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),


              // CUAC WRAPPED
              if (WrappedView.isAvailable() && !_wrappedBannerClosed)
                Padding(
                  padding: const EdgeInsets.fromLTRB(20.0, 6.0, 20.0, 0.0),
                  child: WrappedBanner(
                    height: 108,
                    showRibbons: true,
                    onClose: _closeWrappedBanner,
                    onTap: () {
                      Navigator.of(context).push(MaterialPageRoute(
                        builder: (_) => const WrappedView(),
                      ));
                    },
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          Text('CUAC Wrapped ${DateTime.now().year}',
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.w800,
                                  fontSize: 20)),
                          const SizedBox(height: 6),
                          Text(
                            'O teu ano na radio comunitaria. Toca para descubrilo.',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                                color: Colors.white.withValues(alpha: 0.7),
                                fontSize: 13,
                                fontWeight: FontWeight.w500),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),

              // 1. EN DIRECTO

Builder(builder: (context) {
            // Calcular o programa actual desde _timeTable
            final current = _getCurrentTimeTable();
            const continuityName = "Continuidade CUAC FM";
            final displayName = current?.name ?? (_timeTable.isNotEmpty ? continuityName : _nowProgram.name);
            final displayLogoUrl = current?.logoUrl ?? _nowProgram.logoUrl;
            Now liveNow;
            if (current != null) {
              liveNow = Now.mock();
              liveNow.name = current.name;
              liveNow.logoUrl = current.logoUrl;
              liveNow.rssUrl = current.rssUrl;
            } else {
              liveNow = Now.mock();
              liveNow.name = _timeTable.isNotEmpty ? continuityName : _nowProgram.name;
              liveNow.logoUrl = _nowProgram.logoUrl;
              liveNow.rssUrl = _nowProgram.rssUrl;
            }

            return Padding(
              padding: EdgeInsets.fromLTRB(20.0, 12.0, 20.0, 0.0),
              child: Container(
                  width: queryData.size.width,
                  height: 200,
                  decoration: BoxDecoration(
                    color: Color(0xFFFCD444),
                    borderRadius: BorderRadius.circular(16),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.12),
                        offset: Offset(0, 6),
                        blurRadius: 16,
                      ),
                    ],
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(16),
                    child: Stack(
                      children: [
                        Positioned.fill(
                          child: Opacity(
                            opacity: 0.12,
                            child: displayLogoUrl.contains('default-programme-photo')
                              ? Image.asset('assets/graphics/default_programme_cover.png', fit: BoxFit.cover)
                              : displayLogoUrl.contains('http')
                                ? Image.network(
                                    displayLogoUrl,
                                    fit: BoxFit.cover,
                                    errorBuilder: (_, __, ___) => SizedBox.shrink(),
                                  )
                                : Image.asset(
                                    displayLogoUrl,
                                    fit: BoxFit.cover,
                                  ),
                          ),
                        ),
                        Padding(
                          padding: EdgeInsets.all(20.0),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.center,
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Container(
                                      padding: EdgeInsets.symmetric(
                                        horizontal: 10,
                                        vertical: 5,
                                      ),
                                      decoration: BoxDecoration(
                                        color: Color(0xFF1F1E23),
                                        borderRadius: BorderRadius.circular(100),
                                      ),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          _LiveDot(),
                                          SizedBox(width: 5),
                                          Text(
                                            "En directo",
                                            style: TextStyle(
                                              color: Color(0xFF00C853),
                                              fontSize: 11,
                                              fontWeight: FontWeight.w600,
                                              letterSpacing: 0,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    SizedBox(height: 12),
                                    Text(
                                      displayName,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        color: Color(0xFF1A1A1A),
                                        fontSize: 22,
                                        fontWeight: FontWeight.w700,
                                        letterSpacing: 0,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              SizedBox(width: 16),
                              GestureDetector(
                                onTapDown: (_) {
                                  setState(() => _playButtonScale = 0.85);
                                },
                                onTapUp: (_) {
                                  setState(() => _playButtonScale = 1.0);
                                  final isPlayingLive = _presenter.currentPlayer.isPlaying() &&
                                      !_presenter.currentPlayer.isPodcast;
                                  if (isPlayingLive) {
                                    _presenter.onPausePlayer();
                                  } else {
                                    if (!mounted) return;
                                    setState(() {
                                      isLoadingPlay = true;
                                      _presenter.onLiveSelected(liveNow);
                                    });
                                  }
                                },
                                onTapCancel: () {
                                  setState(() => _playButtonScale = 1.0);
                                },
                                child: AnimatedScale(
                                  scale: _playButtonScale,
                                  duration: const Duration(milliseconds: 120),
                                  curve: Curves.easeOut,
                                  child: Container(
                                    width: 52,
                                    height: 52,
                                    decoration: BoxDecoration(
                                      color: Color(0xFF1F1E23),
                                      shape: BoxShape.circle,
                                    ),
                                    child: isLoadingPlay
                                        ? Padding(
                                            padding: const EdgeInsets.all(14),
                                            child: CircularProgressIndicator(
                                              color: Colors.white,
                                              strokeWidth: 2,
                                            ),
                                          )
                                        : Icon(
                                            _presenter.currentPlayer.isPlaying() &&
                                                    !_presenter.currentPlayer.isPodcast
                                                ? Icons.pause
                                                : Icons.play_arrow,
                                            color: Colors.white,
                                            size: 28,
                                          ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            );
          }),


              // 2. PROGRAMACIÓN
              Padding(
                padding: EdgeInsets.fromLTRB(20.0, 20.0, 20.0, 0.0),
                child: GestureDetector(
                  onTap: () {
                    if (isTimeTableEmpty) {
                      showTimeTableEmptySnackbar();
                    } else {
                      _presenter.nowPlayingClicked(_timeTable);
                    }
                  },
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        SafeMap.safe(_localization.translateMap("home"), ["now_msg"]),
                        style: TextStyle(
                          letterSpacing: 0,
                          color: _colors.font,
                          fontSize: 23,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      SizedBox(width: 8),
                      FaIcon(
                        FontAwesomeIcons.angleRight,
                        color: _colors.font,
                        size: 18,
                      ),
                    ],
                  ),
                ),
              ),
              Padding(
                padding: EdgeInsets.fromLTRB(20.0, 16.0, 20.0, 0.0),
                child: Builder(builder: (context) {
                  final nowDate = DateTime.now();
                  if (_timeTable.isEmpty) {
                    return _buildScheduleCardSkeleton();
                  }
                  final next = _timeTable.firstWhere(
                      (t) => t.start.isAfter(nowDate),
                      orElse: () => _timeTable.last,
                    );
                  Program? nextProgram;
                  nextProgram = findPodcastByName(next.rssUrl);
                  final nextLabel = SafeMap.safe(_localization.translateMap("home"), ["schedule_next"]).isNotEmpty
                      ? SafeMap.safe(_localization.translateMap("home"), ["schedule_next"])
                      : "Next";
                  return GestureDetector(
                    onTap: nextProgram != null ? () => _presenter.onPodcastClicked(nextProgram!) : null,
                    child: _buildScheduleCard(
                      label: nextLabel,
                      logoUrl: next.logoUrl,
                      name: next.name,
                      start: next.start,
                      end: next.end,
                    ),
                  );
                }),
              ),
              


              // 3. NOVAS
              _outstanding == null
                  ? Container()
                  : Padding(
                      padding: const EdgeInsets.fromLTRB(20.0, 20.0, 20.0, 0.0),
                      child: GestureDetector(
                        onTap: () {
                          if (!mounted) return;
                          setState(() { bottomBarOption = BottomBarOption.NEWS; });
                          _logTabScreen(BottomBarOption.NEWS);
                        },
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              SafeMap.safe(_localization.translateMap("home"), ["outstanding_msg"]),
                              style: TextStyle(letterSpacing: 0, color: _colors.font, fontSize: 23, fontWeight: FontWeight.w700),
                            ),
                            SizedBox(width: 8),
                            FaIcon(FontAwesomeIcons.angleRight, color: _colors.font, size: 18),
                          ],
                        ),
                      ),
                    ),
              if (_outstanding != null) ...[
                Builder(builder: (context) {
                  final items = [
                    _outstanding!,
                    if (_outstanding2 != null) _outstanding2!,
                  ]..sort((a, b) => b.modified.compareTo(a.modified));
                  if (items.length == 1) {
                    return Container(
                      color: _colors.palidwhite,
                      child: _getHomeOutstandingInfo(items[0]),
                    );
                  }
                  return Column(
                    children: [
                      SizedBox(
                        height: 290,
                        child: PageView.builder(
                          controller: _outstandingPageController,
                          onPageChanged: (i) => setState(() => _currentOutstandingPage = i),
                          itemCount: items.length,
                          padEnds: false,
                          clipBehavior: Clip.none,
                          itemBuilder: (_, i) => Padding(
                            padding: EdgeInsets.only(left: i == 0 ? 20 : 8, right: i == items.length - 1 ? 20 : 8),
                            child: _getHomeOutstandingInfoRaw(items[i]),
                          ),
                        ),
                      ),
                      SizedBox(height: 4),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: List.generate(items.length, (i) {
                          final active = i == _currentOutstandingPage;
                          return AnimatedContainer(
                            duration: Duration(milliseconds: 250),
                            margin: const EdgeInsets.symmetric(horizontal: 3),
                            width: active ? 16 : 6,
                            height: 6,
                            decoration: BoxDecoration(
                              color: active ? _colors.yellow : _colors.fontGrey.withValues(alpha: 0.3),
                              borderRadius: BorderRadius.circular(3),
                            ),
                          );
                        }),
                      ),
                      SizedBox(height: 4),
                    ],
                  );
                }),
              ],

              // 4. PODCASTS RECENTES

              Padding(
                padding: const EdgeInsets.fromLTRB(20.0, 20.0, 20.0, 0.0),
                child: GestureDetector(
                  onTap: () {
                    if (!mounted) return;
                    setState(() { bottomBarOption = BottomBarOption.SEARCH; });
                    _logTabScreen(BottomBarOption.SEARCH);
                  },
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        SafeMap.safe(_localization.translateMap("home"), ["podcast_recent_msg"]),
                        style: TextStyle(letterSpacing: 0, color: _colors.font, fontSize: 23, fontWeight: FontWeight.w700),
                      ),
                      SizedBox(width: 8),
                      FaIcon(FontAwesomeIcons.angleRight, color: _colors.font, size: 18),
                    ],
                  ),
                ),
              ),
                            isEmptyHome
                  ? SizedBox(
                      height: 280.0,
                      width: double.infinity,
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          FaIcon(FontAwesomeIcons.heartCrack, color: _colors.fontGrey, size: 56),
                          SizedBox(height: 16),
                          Text(
                            SafeMap.safe(_localization.translateMap("home"), ["empty_podcast"]),
                            textAlign: TextAlign.center,
                            style: TextStyle(color: _colors.fontGrey, fontSize: 16, fontWeight: FontWeight.w400, letterSpacing: 0),
                          ),
                        ],
                      ),
                    )
                  : SizedBox(
                      height: 280.0,
                      child: isLoadingHome
                          ? getLoadingState()
                          : ListView.builder(
                              key: PageStorageKey<String>("home_last_episodes"),
                              physics: BouncingScrollPhysics(),
                              scrollDirection: Axis.horizontal,
                              padding: EdgeInsets.fromLTRB(20.0, 0.0, 8.0, 8.0),
                              itemCount: (_recentPodcast.length / 2).ceil(),
                              itemBuilder: (_, int colIndex) {
                                final int i1 = colIndex * 2;
                                final int i2 = i1 + 1;
                                final bool hasPair = i2 < _recentPodcast.length;
                                return Container(
                                  width: queryData.size.width * 0.78,
                                  margin: EdgeInsets.only(right: 16.0),
                                  child: Column(
                                    mainAxisAlignment: MainAxisAlignment.start,
                                    children: [
                                      _buildRecentRow(_recentPodcast[i1]),
                                      if (hasPair) ...[
                                        Container(height: 1, color: _colors.fontGrey.withValues(alpha: 0.2)),
                                        _buildRecentRow(_recentPodcast[i2]),
                                      ] else
                                        Spacer(),
                                    ],
                                  ),
                                );
                              },
                            ),
                    ),







              SizedBox(height: 20.0),
            ],
          ),
        ),
      ),
    );
  }

  Widget _getNewsLayout() {
    final featuredCount = _lastNews.length >= 3 ? 3 : _lastNews.length;
    final restNews = _lastNews.length > 3 ? _lastNews.sublist(3) : <New>[];

    Widget _featuredCard(New news) {
      return GestureDetector(
        onTap: () => _presenter.onNewClicked(news),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: Stack(
              children: [
                AspectRatio(
                  aspectRatio: 16 / 9,
                  child: CustomImage(
                    resPath: news.image,
                    fit: BoxFit.cover,
                    radius: 10,
                  ),
                ),
                Positioned.fill(
                  child: Container(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(8),
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          Colors.transparent,
                          Colors.black.withValues(alpha: 0.75),
                        ],
                        stops: [0.4, 1.0],
                      ),
                    ),
                  ),
                ),
                Positioned(
                  left: 16,
                  right: 16,
                  bottom: 16,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        news.timeAgo(),
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.7),
                          fontSize: 11,
                          fontWeight: FontWeight.w500,
                          letterSpacing: 0,
                        ),
                      ),
                      SizedBox(height: 4),
                      Text(
                        news.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0,
                          height: 1.3,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    Widget _carouselSection() {
      return Column(
        children: [
          SizedBox(
            height: (queryData.size.width - 40) * 9 / 16,
            child: PageView.builder(
              controller: _newsPageController,
              itemCount: featuredCount,
              onPageChanged: (i) {
                setState(() => _currentNewsPage = i);
              },
              itemBuilder: (_, i) => _featuredCard(_lastNews[i]),
            ),
          ),
          SizedBox(height: 12),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: List.generate(featuredCount, (i) {
              final active = i == _currentNewsPage;
              return AnimatedContainer(
                duration: Duration(milliseconds: 250),
                margin: EdgeInsets.symmetric(horizontal: 3),
                width: active ? 16 : 6,
                height: 6,
                decoration: BoxDecoration(
                  color: active ? _colors.yellow : _colors.fontGrey.withValues(alpha: 0.4),
                  borderRadius: BorderRadius.circular(3),
                ),
              );
            }),
          ),
        ],
      );
    }

    return Container(
      key: Key("news_container"),
      color: _colors.palidwhite,
      width: queryData.size.width,
      height: queryData.size.height,
      child: ListView.builder(
        key: PageStorageKey<String>(BottomBarOption.NEWS.toString()),
        physics: BouncingScrollPhysics(),
        itemCount: restNews.length + 3,
        itemBuilder: (_, int index) {
          if (index == 0) {
            return Padding(
              padding: const EdgeInsets.fromLTRB(20.0, 10.0, 20.0, 16.0),
              child: Text(
                SafeMap.safe(_localization.translateMap("home"), ["news"]),
                style: TextStyle(
                  letterSpacing: 0,
                  color: _colors.font,
                  fontSize: 30,
                  fontWeight: FontWeight.w700,
                ),
              ),
            );
          }
          if (index == 1) {
            return _lastNews.isEmpty
                ? SizedBox.shrink()
                : _carouselSection();
          }
          if (index == 2) {
            return SizedBox(height: restNews.isEmpty ? (shouldShowPlayer ? 60.0 : 10.0) : 12.0);
          }
          final news = restNews[index - 3];
          final isLast = index == restNews.length + 2;
          return Column(
            children: [
              Material(
                color: _colors.transparent,
                child: InkWell(
                  onTap: () => _presenter.onNewClicked(news),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(10),
                          child: CustomImage(
                            resPath: news.image,
                            fit: BoxFit.cover,
                            width: 108,
                            height: 80,
                            radius: 10,
                          ),
                        ),
                        SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                news.timeAgo(),
                                style: TextStyle(
                                  color: _colors.fontGrey,
                                  fontSize: 11,
                                  fontWeight: FontWeight.w500,
                                  letterSpacing: 0,
                                ),
                              ),
                              SizedBox(height: 4),
                              Text(
                                news.title,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: _colors.font,
                                  fontWeight: FontWeight.w600,
                                  fontSize: 16,
                                  letterSpacing: 0,
                                  height: 1.3,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              if (!isLast)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: Container(height: 1, color: _colors.fontGrey.withValues(alpha: 0.15)),
                ),
              if (isLast)
                SizedBox(height: shouldShowPlayer ? 60.0 : 10.0),
            ],
          );
        },
      ),
    );
  }

  Widget _buildScheduleCardSkeleton() {
    return Container(
      height: 90,
      decoration: BoxDecoration(
        color: _colors.palidwhitedark,
        borderRadius: BorderRadius.circular(12),
      ),
      padding: const EdgeInsets.all(12.0),
      child: Row(
        children: [
          Container(
            width: 60, height: 60,
            decoration: BoxDecoration(
              color: _colors.fontGrey.withValues(alpha: 0.15),
              borderRadius: BorderRadius.circular(10),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Container(height: 10, width: 60, decoration: BoxDecoration(color: _colors.fontGrey.withValues(alpha: 0.15), borderRadius: BorderRadius.circular(5))),
                const SizedBox(height: 8),
                Container(height: 14, width: 140, decoration: BoxDecoration(color: _colors.fontGrey.withValues(alpha: 0.15), borderRadius: BorderRadius.circular(5))),
                const SizedBox(height: 6),
                Container(height: 10, width: 80, decoration: BoxDecoration(color: _colors.fontGrey.withValues(alpha: 0.15), borderRadius: BorderRadius.circular(5))),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildScheduleCard({
    required String label,
    required String logoUrl,
    required String name,
    DateTime? start,
    DateTime? end,
  }) {
    final timeStr = (start != null && end != null)
        ? '${start.hour.toString().padLeft(2, '0')}:${start.minute.toString().padLeft(2, '0')} – ${end.hour.toString().padLeft(2, '0')}:${end.minute.toString().padLeft(2, '0')}'
        : null;

    return Container(
      height: 90,
      decoration: BoxDecoration(
        color: _colors.palidwhitedark,
        borderRadius: BorderRadius.circular(12),
      ),
      padding: const EdgeInsets.all(12.0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: SizedBox(
              width: 60,
              height: 60,
              child: CustomImage(
                radius: 0,
                background: false,
                backgroundColor: Colors.white,
                fit: BoxFit.cover,
                resPath: logoUrl,
              ),
            ),
          ),
          SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  label,
                  style: TextStyle(
                    color: _colors.fontGrey,
                    fontSize: 11,
                    fontWeight: FontWeight.w500,
                    letterSpacing: 0,
                  ),
                ),
                SizedBox(height: 2),
                Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: _colors.font,
                    fontSize: 18,
                    fontWeight: FontWeight.w600,
                    height: 1.2,
                    letterSpacing: 0,
                  ),
                ),
                if (timeStr != null) ...[
                  SizedBox(height: 2),
                  Text(
                    timeStr,
                    style: TextStyle(
                      color: _colors.fontGrey,
                      fontSize: 11,
                      fontWeight: FontWeight.w500,
                      letterSpacing: 0,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _getHomeOutstandingInfo(Outstanding outstanding) {
    return GestureDetector(
      onTap: () {
        _presenter.onOutstandingClicked(outstanding);
      },
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20.0, 0.0, 20.0, 5.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            SizedBox(height: 16),
            _outstandingCardBody(outstanding),
            SizedBox(height: 5),
          ],
        ),
      ),
    );
  }

  Widget _outstandingCardBody(Outstanding outstanding) {
    final isDark = appThemeModeNotifier.value == ThemeMode.dark ||
        (appThemeModeNotifier.value == ThemeMode.system &&
            MediaQuery.of(context).platformBrightness == Brightness.dark);
    final cardColor = isDark ? Color(0xFF6C5A13) : Color(0xFFF3E29C);
    final textColor = isDark ? Colors.white : Color(0xFF1A1A1A);
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: cardColor,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ClipRRect(
            borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
            child: SizedBox(
              width: double.infinity,
              height: 182.0,
              child: CustomImage(
                radius: 0,
                background: false,
                fit: BoxFit.cover,
                resPath: outstanding.logoUrl,
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16.0, 12.0, 12.0, 12.0),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    outstanding.title,
                    textAlign: TextAlign.left,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      letterSpacing: 0,
                      height: 1.2,
                      color: textColor,
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                SizedBox(width: 10),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                  decoration: BoxDecoration(
                    color: textColor,
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        SafeMap.safe(
                            _localization.translateMap("home"), ["read"]),
                        style: TextStyle(
                          letterSpacing: 0,
                          color: cardColor,
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      SizedBox(width: 5),
                      FaIcon(FontAwesomeIcons.angleRight,
                          color: cardColor, size: 12),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _getHomeOutstandingInfoRaw(Outstanding outstanding) {
    return GestureDetector(
      onTap: () => _presenter.onOutstandingClicked(outstanding),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(height: 20),
          _outstandingCardBody(outstanding),
        ],
      ),
    );
  }

  String _cardKey(TimeTable item) =>
      '${item.rssUrl}|${item.start.millisecondsSinceEpoch}';

  void _resolveEpisodeTitle(TimeTable item) {
    if (item.rssUrl.isEmpty) return;
    final key = _cardKey(item);
    if (_episodeTitleByCard.containsKey(key) || _resolvingCard.contains(key)) {
      return;
    }
    _resolvingCard.add(key);
    Injector.appInstance
        .get<CuacRepositoryContract>()
        .getEpisodes(item.rssUrl)
        .then((result) {
      _resolvingCard.remove(key);
      final episodes = result.data ?? [];
      if (episodes.isEmpty) return;
      episodes.sort((a, b) => (a.pubDate.difference(item.start).inSeconds.abs())
          .compareTo(b.pubDate.difference(item.start).inSeconds.abs()));
      final title = episodes.first.title;
      if (title.isEmpty) return;
      _episodeTitleByCard[key] = title;
      if (mounted) setState(() {});
    }).catchError((_) {
      _resolvingCard.remove(key);
    });
  }

  Widget _buildRecentRow(TimeTable item, {bool expand = true}) {
    final monthKeys = ["jan","feb","mar","apr","may","jun","jul","ago","sep","oct","nov","dec"];
    final monthKey = monthKeys[item.start.month - 1];
    final monthStr = SafeMap.safe(_localization.translateMap("months"), [monthKey]).toUpperCase();
    final String dateLabel = "${item.start.day} $monthStr · ${DateFormat('HH:mm').format(item.start)}";
    _resolveEpisodeTitle(item);
    final String episodeTitle = _episodeTitleByCard[_cardKey(item)] ?? item.name;
    final Widget row = GestureDetector(
        onTap: () async {
          if (_loadingRssUrl != null) return;
          if (item.rssUrl.isEmpty) {
            final podcast = findPodcastByName(item.rssUrl);
            if (podcast != null) {
              _presenter.onPodcastClicked(podcast);
            } else {
              ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                content: Text(SafeMap.safe(_localization.translateMap("error"), ["podcast_not_ready"])),
              ));
            }
            return;
          }
          if (mounted) setState(() => _loadingRssUrl = item.rssUrl);
          final result = await Injector.appInstance
              .get<CuacRepositoryContract>()
              .getEpisodes(item.rssUrl);
          if (mounted) setState(() => _loadingRssUrl = null);
          final episodes = result.data ?? [];
          if (episodes.isEmpty) {
            final podcast = findPodcastByName(item.rssUrl);
            if (podcast != null) {
              _presenter.onPodcastClicked(podcast);
            } else {
              ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                content: Text(SafeMap.safe(_localization.translateMap("error"), ["podcast_not_ready"])),
              ));
            }
            return;
          }
          episodes.sort((a, b) =>
              (a.pubDate.difference(item.start).inSeconds.abs())
                  .compareTo(b.pubDate.difference(item.start).inSeconds.abs()));
          await Navigator.of(context).push(PageRouteBuilder(
            settings: RouteSettings(name: "episodedetail"),
            pageBuilder: (_, __, ___) => EpisodeDetail(
              episode: episodes.first,
              programName: item.name,
              logoUrl: item.logoUrl,
            ),
            transitionsBuilder: (_, animation, __, child) =>
                FadeTransition(opacity: animation, child: child),
            transitionDuration: const Duration(milliseconds: 200),
          ));
          _registerPlayerUpdates();
          if (mounted) {
            setState(() {
              shouldShowPlayer = _presenter.currentPlayer.isPlaying() ||
                  _presenter.currentPlayer.isPaused() ||
                  _presenter.currentPlayer.isLiveReconnecting();
            });
          }
        },
        child: Padding(
          padding: const EdgeInsets.only(top: 0, bottom: 6.0),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: Stack(
                  children: [
                    CustomImage(
                      radius: 10,
                      background: true,
                      backgroundColor: Colors.white,
                      fit: BoxFit.cover,
                      resPath: item.logoUrl,
                      width: 80,
                      height: 80,
                    ),
                    if (_loadingRssUrl == item.rssUrl)
                      Container(
                        width: 80,
                        height: 80,
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.45),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: const Center(
                          child: SizedBox(
                            width: 24,
                            height: 24,
                            child: CircularProgressIndicator(
                              color: Colors.white,
                              strokeWidth: 2.5,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      "$dateLabel · ${item.name}".toUpperCase(),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        letterSpacing: 0,
                        color: _colors.fontGrey,
                        fontSize: 11,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    SizedBox(height: 4),
                    Text(
                      episodeTitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        letterSpacing: 0,
                        color: _colors.font,
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    SizedBox(height: 3),
                    Text(
                      stripHtml(item.description).isNotEmpty
                          ? stripHtml(item.description)
                          : SafeMap.safe(_localization.translateMap("podcast_detail"), ["no_description"]),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        letterSpacing: 0,
                        color: _colors.fontGrey,
                        fontSize: 13,
                        fontWeight: FontWeight.w400,
                        height: 1.3,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
    );
    return expand ? Expanded(child: row) : row;
  }

  Widget _getWeeklyEpisodesSection() {
    if (_weeklyPodcast.isEmpty) return SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20.0, 28.0, 20.0, 16.0),
          child: Text(
            SafeMap.safe(_localization.translateMap("home"), ["recent_msg"]),
            style: TextStyle(
              letterSpacing: 0,
              color: _colors.font,
              fontSize: 23,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        SizedBox(
          height: 350.0,
          child: ListView.builder(
            key: PageStorageKey<String>("weekly_episodes"),
            physics: BouncingScrollPhysics(),
            scrollDirection: Axis.horizontal,
            padding: EdgeInsets.fromLTRB(20.0, 0.0, 8.0, 0.0),
            itemCount: (_weeklyPodcast.length / 3).ceil(),
            itemBuilder: (_, int colIndex) {
              final int i1 = colIndex * 3;
              final int i2 = i1 + 1;
              final int i3 = i1 + 2;
              final bool has2 = i2 < _weeklyPodcast.length;
              final bool has3 = i3 < _weeklyPodcast.length;
              return Container(
                width: queryData.size.width * 0.78,
                margin: EdgeInsets.only(right: 16.0),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.start,
                  children: [
                    _buildRecentRow(_weeklyPodcast[i1], expand: false),
                    if (has2) ...[
                      Container(height: 1, margin: const EdgeInsets.symmetric(vertical: 20), color: _colors.fontGrey.withValues(alpha: 0.2)),
                      _buildRecentRow(_weeklyPodcast[i2], expand: false),
                    ],
                    if (has3) ...[
                      Container(height: 1, margin: const EdgeInsets.symmetric(vertical: 20), color: _colors.fontGrey.withValues(alpha: 0.2)),
                      _buildRecentRow(_weeklyPodcast[i3], expand: false),
                    ],
                  ],
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  void _registerPlayerUpdates() {
    _presenter.currentPlayer.onUpdate = () {
      if (mounted) {
        setState(() {
          shouldShowPlayer = _presenter.currentPlayer.isPlaying() ||
              _presenter.currentPlayer.isPaused() ||
              _presenter.currentPlayer.isLiveReconnecting();
        });
      }
    };
  }

  Widget _getNoticiasCorunaSection() {
    final program = _noticiasProgram;
    if (program == null || _noticiasEpisodes.isEmpty) return SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20.0, 28.0, 20.0, 16.0),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => _presenter.onPodcastClicked(program),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(
                      child: Text(
                        program.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          letterSpacing: 0,
                          color: _colors.font,
                          fontSize: 23,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    SizedBox(width: 8),
                    FaIcon(FontAwesomeIcons.angleRight,
                        color: _colors.font, size: 18),
                  ],
                ),
                SizedBox(height: 3),
                Text(
                  SafeMap.safe(
                      _localization.translateMap("home"), ["latest_bulletins"]),
                  style: TextStyle(
                    letterSpacing: 0,
                    color: _colors.fontGrey,
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
        ),
        SizedBox(
          height: 214,
          child: ListView.builder(
            key: PageStorageKey<String>("noticias_coruna"),
            physics: BouncingScrollPhysics(),
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.fromLTRB(20, 0, 8, 0),
            itemCount: _noticiasEpisodes.length,
            itemBuilder: (_, int i) => Padding(
              padding: const EdgeInsets.only(right: 12),
              child: _buildBulletinCard(_noticiasEpisodes[i], program),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildBulletinCard(Episode ep, Program program) {
    final monthKeys = ["jan","feb","mar","apr","may","jun","jul","ago","sep","oct","nov","dec"];
    final monthStr = SafeMap.safe(
            _localization.translateMap("months"), [monthKeys[ep.pubDate.month - 1]])
        .toUpperCase();
    final dateLabel = "${ep.pubDate.day} $monthStr ${ep.pubDate.year}";
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () async {
        await Navigator.of(context).push(PageRouteBuilder(
          settings: RouteSettings(name: "episodedetail"),
          pageBuilder: (_, __, ___) => EpisodeDetail(
            episode: ep,
            programName: program.name,
            logoUrl: program.logoUrl,
          ),
          transitionsBuilder: (_, animation, __, child) =>
              FadeTransition(opacity: animation, child: child),
          transitionDuration: const Duration(milliseconds: 200),
        ));
        _registerPlayerUpdates();
        if (mounted) {
          setState(() {
            shouldShowPlayer = _presenter.currentPlayer.isPlaying() ||
                _presenter.currentPlayer.isPaused() ||
                _presenter.currentPlayer.isLiveReconnecting();
          });
        }
      },
      child: SizedBox(
        width: 150,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: AspectRatio(
                aspectRatio: 1,
                child: CustomImage(
                  radius: 0,
                  background: true,
                  backgroundColor: Colors.white,
                  fit: BoxFit.cover,
                  resPath: program.logoUrl,
                ),
              ),
            ),
            SizedBox(height: 8),
            Text(
              ep.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: _colors.font,
                fontWeight: FontWeight.w600,
                fontSize: 14,
                letterSpacing: 0,
                height: 1.25,
              ),
            ),
            SizedBox(height: 3),
            Text(
              dateLabel,
              style: TextStyle(
                color: _colors.fontGrey,
                fontSize: 11,
                fontWeight: FontWeight.w500,
                letterSpacing: 0,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _getWeeklyDiscovery() {
    if (_podcast.isEmpty) return SizedBox.shrink();
    if (!_episodesChecked) return _DiscoverSkeletonLoading(colors: _colors);
    final now = DateTime.now();

    // Lista base: só programas con episodios confirmados
    final withRss = _podcast.where((p) =>
        p.rssUrl.isNotEmpty && _podcastHasEpisodes[p.rssUrl] == true).toList();

    // Barallar unha soa vez co seed do ano — orde fixa durante todo o ano
    final yearOrdered = List<Program>.from(withRss)..shuffle(Random(now.year));

    // Semana ISO para saber o grupo de 3 que toca esta semana
    final jan4 = DateTime(now.year, 1, 4);
    final firstMonday = jan4.subtract(Duration(days: jan4.weekday - 1));
    final isoWeek = now.difference(firstMonday).inDays ~/ 7;

    // Índice de inicio do grupo, cíclico por se hai menos programas que semanas
    final totalPrograms = yearOrdered.length;
    final startIndex = (isoWeek * 3) % totalPrograms;
    final picks = <Program>[];
    for (int i = 0; i < 3; i++) {
      picks.add(yearOrdered[(startIndex + i) % totalPrograms]);
    }

    final cardWidth = queryData.size.width * 0.58;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20.0, 28.0, 20.0, 16.0),
          child: GestureDetector(
            onTap: () => _presenter.onSeeAllPodcast(_podcast),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  SafeMap.safe(_localization.translateMap("home"), ["podcast_of_day_msg"]),
                  style: TextStyle(
                    letterSpacing: 0,
                    color: _colors.font,
                    fontSize: 23,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                SizedBox(width: 8),
                FaIcon(FontAwesomeIcons.angleRight, color: _colors.font, size: 18),
              ],
            ),
          ),
        ),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          physics: BouncingScrollPhysics(),
          padding: EdgeInsets.fromLTRB(20, 0, 20, 0),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: picks.asMap().entries.map((entry) {
              final podcast = entry.value;
              final isLast = entry.key == picks.length - 1;
              return Padding(
                padding: EdgeInsets.only(right: isLast ? 0 : 14),
                child: GestureDetector(
                  onTap: () => _presenter.onPodcastClicked(podcast),
                  child: SizedBox(
                    width: cardWidth,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        AspectRatio(
                          aspectRatio: 2 / 3,
                          child: CustomImage(
                            radius: 0,
                            background: true,
                            backgroundColor: Colors.white,
                            fit: BoxFit.cover,
                            resPath: podcast.logoUrl,
                          ),
                        ),
                        SizedBox(height: 8),
                        Text(
                          podcast.name,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            letterSpacing: 0,
                            color: _colors.font,
                            fontSize: 18,
                            fontWeight: FontWeight.w700,
                            height: 1.3,
                          ),
                        ),
                        if (stripHtml(podcast.description).isNotEmpty) ...[
                          SizedBox(height: 4),
                          Text(
                            stripHtml(podcast.description),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              letterSpacing: 0,
                              color: _colors.fontGrey,
                              fontSize: 12,
                              fontWeight: FontWeight.w400,
                              height: 1.4,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              );
            }).toList(),
          ),
        ),
      ],
    );
  }

  Widget _getSearchLayout() {
    return Container(
      key: Key("search_container"),
      color: _colors.palidwhite,
      width: queryData.size.width,
      height: queryData.size.height,
      padding: EdgeInsets.fromLTRB(0.0, 0.0, 0.0, 0.0),
      child: SingleChildScrollView(
        key: PageStorageKey<String>(BottomBarOption.SEARCH.toString()),
        physics: BouncingScrollPhysics(),
        child: isEmptyPodcast
            ? Column(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  SizedBox(height: 45.0),
                  Padding(
                    padding: EdgeInsets.all(20.0),
                    child: Text(
                      SafeMap.safe(_localization.translateMap("home"), [
                        "podcast",
                      ]),
                      style: TextStyle(
                        letterSpacing: 0,
                        color: _colors.font,
                        fontSize: 30,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  SizedBox(
                    height: 280.0,
                    width: double.infinity,
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        FaIcon(FontAwesomeIcons.heartCrack, color: _colors.fontGrey, size: 56),
                        SizedBox(height: 16),
                        Text(
                          SafeMap.safe(_localization.translateMap("home"), ["podcast_error"]),
                          textAlign: TextAlign.center,
                          style: TextStyle(color: _colors.fontGrey, fontSize: 16, fontWeight: FontWeight.w400, letterSpacing: 0),
                        ),
                        SizedBox(height: 6),
                        Padding(
                          padding: EdgeInsets.symmetric(horizontal: 32),
                          child: Text(
                            SafeMap.safe(_localization.translateMap("home"), ["podcast_retry"]),
                            textAlign: TextAlign.center,
                            style: TextStyle(color: _colors.fontGrey.withValues(alpha: 0.7), fontSize: 13, fontWeight: FontWeight.w400, letterSpacing: 0),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              )
            : Column(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Padding(
                    padding: EdgeInsets.fromLTRB(20.0, 10.0, 20.0, 0.0),
                    child: Text(
                      SafeMap.safe(_localization.translateMap("home"), [
                        "podcast",
                      ]),
                      style: TextStyle(
                        letterSpacing: 0,
                        color: _colors.font,
                        fontSize: 30,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  Padding(
                    padding: EdgeInsets.fromLTRB(20.0, 20.0, 20.0, 0.0),
                    child: GestureDetector(
                      onTap: () {
                        _presenter.onSeeAllPodcast(_podcast);
                      },
                      child: Container(
                        height: 46,
                        decoration: BoxDecoration(
                          color: _colors.palidwhitedark,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        padding: EdgeInsets.symmetric(horizontal: 14.0),
                        child: Row(
                          children: [
                            Icon(Icons.search, color: _colors.fontGrey, size: 20),
                            SizedBox(width: 10),
                            Text(
                              SafeMap.safe(_localization.translateMap("all_podcast"), ["search"]),
                              style: TextStyle(
                                color: _colors.fontGrey,
                                fontSize: 16,
                                fontWeight: FontWeight.w400,
                                letterSpacing: 0,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  _getWeeklyDiscovery(),
                  _getWeeklyEpisodesSection(),
                  _getNoticiasCorunaSection(),
                  _getCategoriesLayout(),
                  SizedBox(height: shouldShowPlayer ? 60.0 : 10.0),
                ],
              ),
      ),
    );
  }

  String _getLiveSubtitle() {
    if (_presenter.currentPlayer.isLiveReconnecting()) {
      return SafeMap.safe(_localization.translateMap("general"), ["reconnecting"]);
    }
    final current = _getCurrentTimeTable();
    final subtitle = current == null
        ? "CUAC FM 103.4"
        : "${DateFormat('HH:mm').format(current.start)} - ${DateFormat('HH:mm').format(current.end)}";
    _presenter.currentPlayer.currentSubtitle = subtitle;
    return subtitle;
  }

  TimeTable? _getCurrentTimeTable() {
    final now = DateTime.now();
    try {
      return _timeTable.firstWhere(
        (t) => t.start.isBefore(now) && t.end.isAfter(now),
      );
    } catch (_) {
      return null;
    }
  }

  Future<void> _loadUserName() async {
    final prefs = await SharedPreferences.getInstance();
    final name = prefs.getString('user_name') ?? '';
    if (mounted && name != _userName) setState(() => _userName = name);
    final closed =
        prefs.getBool('wrapped_banner_closed_${DateTime.now().year}') ?? false;
    if (mounted && closed != _wrappedBannerClosed) {
      setState(() => _wrappedBannerClosed = closed);
    }
  }

  Future<void> _closeWrappedBanner() async {
    setState(() => _wrappedBannerClosed = true);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('wrapped_banner_closed_${DateTime.now().year}', true);
  }

  String _getWelcomeText() {
    String welcomeText = SafeMap.safe(_localization.translateMap('home'), [
      "welcome_msg_1",
    ]);
    TimeOfDay now = TimeOfDay.now();
    if (now.hour >= 7 && DateTime.now().hour <= 12) {
      welcomeText = SafeMap.safe(_localization.translateMap('home'), [
        "welcome_msg_1",
      ]);
    } else if (now.hour > 12 && DateTime.now().hour <= 20) {
      welcomeText = SafeMap.safe(_localization.translateMap('home'), [
        "welcome_msg_2",
      ]);
    } else {
      welcomeText = SafeMap.safe(_localization.translateMap('home'), [
        "welcome_msg_3",
      ]);
    }
    if (_userName.isNotEmpty) return '$welcomeText, $_userName';
    return welcomeText;
  }

  _updateRecentPodcasts(List<TimeTable> programsTimeTable) {
    final List<TimeTable> filtered = programsTimeTable
        .where((e) => e.type != "S")
        .toList();

    final now = DateTime.now();

    // Inicio da semana natural (luns 00:00:00)
    final weekStart = DateTime(now.year, now.month, now.day)
        .subtract(Duration(days: now.weekday - 1));

    final allFinished = filtered
        .where((e) => e.end.isBefore(now))
        .toList()
      ..sort((a, b) => b.start.compareTo(a.start));

    _recentPodcast = _deduplicateByName(allFinished
        .where((e) => e.start.isAfter(now.subtract(Duration(days: 2))))
        .toList());
    isEmptyHome = _recentPodcast.isEmpty;

    // Semana natural: desde o luns 00:00
    List<TimeTable> thisWeek = _deduplicateByName(allFinished
        .where((e) => e.start.isAfter(weekStart))
        .toList());

    // Fallback: se hai menos de 5, completar cos máis recentes ata ter 5
    if (thisWeek.length < 5) {
      final extra = _deduplicateByName(allFinished)
          .where((e) => !thisWeek.any((w) => w.name == e.name))
          .take(5 - thisWeek.length)
          .toList();
      thisWeek = [...thisWeek, ...extra];
    }

    _weeklyPodcast = thisWeek;
  }

  List<TimeTable> _deduplicateByName(List<TimeTable> items) {
    final seen = <String>{};
    final unique = (List<TimeTable>.from(items)..sort((a, b) => a.start.compareTo(b.start)))
        .where((e) => seen.add(e.name))
        .toList();
    unique.sort((a, b) => b.start.compareTo(a.start));
    return unique;
  }

  Widget _getFavouritesLayout() {
    final favourites = _favorites;
    final isEmpty = favourites.isEmpty;

    return Container(
      key: Key("favourites_container"),
      color: _colors.palidwhite,
      width: queryData.size.width,
      height: queryData.size.height,
      child: SingleChildScrollView(
        key: PageStorageKey<String>(BottomBarOption.FAVOURITES.toString()),
        physics: BouncingScrollPhysics(),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20.0, 10.0, 20.0, 16.0),
              child: Text(
                SafeMap.safe(_localization.translateMap("home"), ["tab_favourites"]),
                style: TextStyle(
                  letterSpacing: 0,
                  color: _colors.font,
                  fontSize: 30,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            isEmpty
                ? SizedBox(
                    height: queryData.size.height * 0.5,
                    child: Center(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          FaIcon(
                            FontAwesomeIcons.heartCrack,
                            color: _colors.fontGrey,
                            size: 56,
                          ),
                          SizedBox(height: 16),
                          Text(
                            SafeMap.safe(_localization.translateMap("home"), ["favourites_empty"]),
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color: _colors.fontGrey,
                              fontSize: 16,
                              fontWeight: FontWeight.w400,
                              letterSpacing: 0,
                            ),
                          ),
                        ],
                      ),
                    ),
                  )
                : ListView.separated(
                    shrinkWrap: true,
                    physics: NeverScrollableScrollPhysics(),
                    padding: const EdgeInsets.fromLTRB(16.0, 0.0, 16.0, 30.0),
                    itemCount: favourites.length,
                    separatorBuilder: (_, __) => Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4.0),
                      child: Container(height: 1, color: _colors.fontGrey.withValues(alpha: 0.12)),
                    ),
                    itemBuilder: (context, index) {
                      final program = favourites[index];
                      return Dismissible(
                        key: Key(program.rssUrl),
                        direction: DismissDirection.endToStart,
                        background: Container(
                          color: Colors.red,
                          alignment: Alignment.centerRight,
                          padding: const EdgeInsets.only(right: 20.0),
                          child: Icon(Icons.delete, color: Colors.white, size: 24),
                        ),
                        onDismissed: (_) {
                          _presenter.removeFavorite(program.rssUrl);
                        },
                        child: GestureDetector(
                          onTap: () => _presenter.onPodcastClicked(program),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 12.0),
                            child: Row(
                              children: [
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(10),
                                  child: CustomImage(
                                    resPath: _freshLogo(program),
                                    fit: BoxFit.cover,
                                    radius: 10,
                                    width: 60,
                                    height: 60,
                                  ),
                                ),
                                SizedBox(width: 14),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        program.name,
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          color: _colors.font,
                                          fontWeight: FontWeight.w600,
                                          fontSize: 15,
                                          letterSpacing: 0,
                                          height: 1.3,
                                        ),
                                      ),
                                      SizedBox(height: 3),
                                      Text(
                                        program.language.isNotEmpty && program.category.isNotEmpty
                                            ? "${program.language} • ${program.category}"
                                            : program.language.isNotEmpty
                                                ? program.language
                                                : program.category,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          color: _colors.fontGrey,
                                          fontWeight: FontWeight.w400,
                                          fontSize: 13,
                                          letterSpacing: 0,
                                        ),
                                      ),
                                      SizedBox(height: 3),
                                      FutureBuilder<List<Episode>>(
                                        future: Injector.appInstance
                                            .get<CuacRepositoryContract>()
                                            .getEpisodes(program.rssUrl)
                                            .then((result) => result.data ?? <Episode>[]),
                                        builder: (context, snapshot) {
                                          final episodes = snapshot.data ?? [];
                                          final hasData = snapshot.connectionState != ConnectionState.waiting && episodes.isNotEmpty;
                                          if (!hasData && episodes.isEmpty && snapshot.connectionState != ConnectionState.waiting) {
                                            return SizedBox.shrink();
                                          }
                                          return AnimatedSwitcher(
                                            duration: Duration(milliseconds: 350),
                                            child: hasData
                                                ? Row(
                                                    key: ValueKey(episodes.first.title),
                                                    crossAxisAlignment: CrossAxisAlignment.start,
                                                    children: [
                                                      Text(
                                                        SafeMap.safe(_localization.translateMap("actions"), ["last_episode"]) + " ",
                                                        style: TextStyle(
                                                          color: _colors.fontGrey,
                                                          fontWeight: FontWeight.w600,
                                                          fontSize: 12,
                                                          letterSpacing: 0,
                                                        ),
                                                      ),
                                                      Expanded(
                                                        child: Text(
                                                          episodes.first.title,
                                                          maxLines: 1,
                                                          overflow: TextOverflow.ellipsis,
                                                          style: TextStyle(
                                                            color: _colors.fontGrey,
                                                            fontWeight: FontWeight.w400,
                                                            fontSize: 12,
                                                            letterSpacing: 0,
                                                          ),
                                                        ),
                                                      ),
                                                    ],
                                                  )
                                                : SizedBox(
                                                    key: ValueKey('loading'),
                                                    height: 14,
                                                  ),
                                          );
                                        },
                                      ),
                                    ],
                                  ),
                                ),
                                SizedBox(width: 8),
                                Icon(Icons.chevron_right, color: _colors.fontGrey, size: 20),
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  ),
          ],
        ),
      ),
    );
  }

}

class _DiscoverSkeletonLoading extends StatefulWidget {
  final RadiocomColorsConract colors;
  const _DiscoverSkeletonLoading({required this.colors});

  @override
  State<_DiscoverSkeletonLoading> createState() => _DiscoverSkeletonLoadingState();
}

class _DiscoverSkeletonLoadingState extends State<_DiscoverSkeletonLoading>
    with SingleTickerProviderStateMixin {
  late AnimationController _controller;
  late Animation<double> _animation;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1200),
    )..repeat(reverse: true);
    _animation = Tween<double>(begin: 0.3, end: 0.7).animate(
      CurvedAnimation(parent: _controller, curve: Curves.easeInOut),
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Widget _bone({double width = double.infinity, double height = 14, double radius = 6}) {
    return FadeTransition(
      opacity: _animation,
      child: Container(
        width: width,
        height: height,
        decoration: BoxDecoration(
          color: widget.colors.fontGrey.withValues(alpha: 0.18),
          borderRadius: BorderRadius.circular(radius),
        ),
      ),
    );
  }

  Widget _card(double cardWidth) {
    final imageHeight = cardWidth * 3 / 2; // aspect ratio 2/3
    return SizedBox(
      width: cardWidth,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _bone(width: cardWidth, height: imageHeight, radius: 10),
          const SizedBox(height: 10),
          _bone(width: cardWidth * 0.85, height: 13),
          const SizedBox(height: 6),
          _bone(width: cardWidth * 0.55, height: 11),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cardWidth = MediaQuery.of(context).size.width * 0.58;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 24, 20, 16),
          child: _bone(width: 180, height: 22, radius: 8),
        ),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          physics: const NeverScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 0),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _card(cardWidth),
              const SizedBox(width: 14),
              _card(cardWidth),
              const SizedBox(width: 14),
              _card(cardWidth),
            ],
          ),
        ),
      ],
    );
  }
}

class _SkeletonLoading extends StatefulWidget {
  final RadiocomColorsConract colors;
  const _SkeletonLoading({required this.colors});

  @override
  State<_SkeletonLoading> createState() => _SkeletonLoadingState();
}

class _SkeletonLoadingState extends State<_SkeletonLoading>
    with SingleTickerProviderStateMixin {
  late AnimationController _controller;
  late Animation<double> _animation;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1200),
    )..repeat(reverse: true);
    _animation = Tween<double>(begin: 0.3, end: 0.7).animate(
      CurvedAnimation(parent: _controller, curve: Curves.easeInOut),
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Widget _bone({double width = double.infinity, double height = 14, double radius = 6}) {
    return FadeTransition(
      opacity: _animation,
      child: Container(
        width: width,
        height: height,
        decoration: BoxDecoration(
          color: widget.colors.fontGrey.withValues(alpha: 0.18),
          borderRadius: BorderRadius.circular(radius),
        ),
      ),
    );
  }

  Widget _skeletonRow() {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 20),
      child: Row(
        children: [
          _bone(width: 72, height: 72, radius: 10),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _bone(width: 80, height: 10),
                const SizedBox(height: 8),
                _bone(height: 14),
                const SizedBox(height: 8),
                _bone(width: 140, height: 10),
              ],
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      physics: const NeverScrollableScrollPhysics(),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const SizedBox(height: 20),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Align(
              alignment: Alignment.centerLeft,
              child: _bone(width: 160, height: 22, radius: 8),
            ),
          ),
          const SizedBox(height: 16),
          _skeletonRow(),
          _skeletonRow(),
          _skeletonRow(),
          _skeletonRow(),
        ],
      ),
    );
  }
}

class _LiveDot extends StatefulWidget {
  @override
  State<_LiveDot> createState() => _LiveDotState();
}

class _LiveDotState extends State<_LiveDot>
    with SingleTickerProviderStateMixin {
  late AnimationController _controller;
  late Animation<double> _animation;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: Duration(milliseconds: 1000),
    )..repeat(reverse: true);
    _animation = Tween<double>(begin: 0.4, end: 1.0).animate(_controller);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: _animation,
      child: Container(
        width: 7,
        height: 7,
        decoration: BoxDecoration(
          color: Color(0xFF00C853),
          shape: BoxShape.circle,
        ),
      ),
    );
  }
}
