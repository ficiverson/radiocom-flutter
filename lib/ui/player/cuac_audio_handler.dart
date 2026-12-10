import 'dart:math' as math;

import 'package:audio_service/audio_service.dart';
import 'package:firebase_crashlytics/firebase_crashlytics.dart';
import 'package:cuacfm/data/datasource/episode_progress_local_datasource_contract.dart';
import 'package:cuacfm/domain/invoker/invoker.dart';
import 'package:cuacfm/domain/repository/radiocom_repository_contract.dart';
import 'package:cuacfm/domain/result/result.dart';
import 'package:cuacfm/domain/usecase/get_favorites_use_case.dart';
import 'package:cuacfm/domain/usecase/get_playlist_use_case.dart';
import 'package:cuacfm/models/episode.dart';
import 'package:cuacfm/models/now.dart';
import 'package:cuacfm/models/program.dart';
import 'package:cuacfm/models/time_table.dart';
import 'package:cuacfm/ui/player/android_auto_disk_cache.dart';
import 'package:cuacfm/ui/player/current_player.dart';
import 'package:hive/hive.dart';
import 'package:injector/injector.dart';
import 'package:intl/intl.dart';
import 'package:just_audio/just_audio.dart';
import 'package:rxdart/rxdart.dart';

class CuacAudioHandler extends BaseAudioHandler {
  static const _seekStep = Duration(seconds: 30);
  static const _tabLive = 'tab_live';
  static const _tabRecent = 'tab_recent';
  static const _tabFavorites = 'tab_favorites';
  static const _tabPlaylist = 'tab_playlist';

  static const _csBrowsableHint =
      'androidx.media.utils.extras.CONTENT_STYLE_BROWSABLE_HINT';
  static const _csPlayableHint =
      'androidx.media.utils.extras.CONTENT_STYLE_PLAYABLE_HINT';
  static const _csGroupTitleHint =
      'androidx.media.utils.extras.CONTENT_STYLE_GROUP_TITLE_HINT';
  static const _csBrowsableHintLegacy =
      'android.media.browse.CONTENT_STYLE_BROWSABLE_HINT';
  static const _csPlayableHintLegacy =
      'android.media.browse.CONTENT_STYLE_PLAYABLE_HINT';
  static const _csGroupTitleHintLegacy =
      'android.media.browse.CONTENT_STYLE_GROUP_TITLE_HINT';
  static const _csGridItem = 2;
  static const _csListItem = 1;

  static const _completionStatus =
      'androidx.media.utils.extras.COMPLETION_STATUS';
  static const _completionPercentage =
      'androidx.media.utils.extras.COMPLETION_PERCENTAGE';
  static const _completionPartiallyPlayed = 1;
  static const _completionFullyPlayed = 2;

  static const _monthsGl = [
    'xan', 'feb', 'mar', 'abr', 'mai', 'xuñ',
    'xul', 'ago', 'set', 'out', 'nov', 'dec'
  ];
  static const _musicCoverArt =
      'https://cuacfm.org/wp-content/uploads/2026/04/cuac_music_cover.png';
  static const _defaultProgrammeArt =
      'https://cuacfm.org/wp-content/uploads/2026/06/default_programme_cover.png';

  static const _rewindControl = MediaControl(
    androidIcon: 'drawable/ic_replay_30',
    label: 'Retroceder 30 segundos',
    action: MediaAction.rewind,
  );
  static const _fastForwardControl = MediaControl(
    androidIcon: 'drawable/ic_forward_30',
    label: 'Avanzar 30 segundos',
    action: MediaAction.fastForward,
  );
  final AudioPlayer _player;
  bool _isLive = false;

  static const _episodeCacheMax = 30;
  static const _allProgramsCacheTtl = Duration(minutes: 30);

  final Map<String, List<Episode>> _episodesByRss = {};
  final Map<String, TimeTable> _recentByKey = {};
  final Map<String, Program> _favoriteByRss = {};
  final Map<String, Map<String, dynamic>> _continueByAudio = {};
  final Map<String, BehaviorSubject<Map<String, dynamic>>> _childrenSubjects =
      {};
  // ── Carga en cascada (Android Auto) ─────────────────────────────────────
  // getChildren responde siempre ao instante con caché/datos provisionais; a
  // rede execútase en fases en segundo plano e avísase á pestaña ao rematar.
  static const _tabTtl = Duration(minutes: 5);
  static const _phaseTimeout = Duration(seconds: 6);
  static const _bulletinsTimeout = Duration(seconds: 5);
  static const _placeholderPrefix = 'ph|';

  final Map<String, List<MediaItem>> _tabCache = {};
  final Map<String, DateTime> _tabLoadedAt = {};
  final Map<String, Future<void>> _tabRefreshing = {};
  List<MediaItem> _discoverItems = [];
  List<MediaItem> _recentItems = [];
  List<MediaItem> _bulletinItems = [];
  Future<void>? _programsWarm;
  bool _liveReal = false; // _liveNow vén da rede/disco (non é o mock)
  final Set<String> _tabsWaitingForPrograms = {};

  bool _wasPlaying = false;
  List<Map<String, dynamic>> _playlistItems = [];
  List<Program> _allProgramsCache = [];
  DateTime? _allProgramsCacheTime;
  Now? _liveNow;

  CuacRepositoryContract get _repository =>
      Injector.appInstance.get<CuacRepositoryContract>();

  Invoker get _invoker => Injector.appInstance.get<Invoker>();

  CuacAudioHandler(this._player) {
    _player.playbackEventStream.listen((_) => _broadcastState());
    _player.playingStream.listen((playing) {
      _broadcastState();
      if (_wasPlaying && !playing && !_isLive) {
        _notifyInicioChanged();
      }
      _wasPlaying = playing;
    });
    _player.durationStream.listen((duration) {
      final item = mediaItem.valueOrNull;
      if (!_isLive && item != null && duration != null) {
        mediaItem.add(item.copyWith(duration: duration));
      }
    });
    _restoreFromDisk();
  }

  void setNowPlaying(MediaItem item, {required bool isLive}) {
    _isLive = isLive;
    mediaItem.add(isLive ? item : item.copyWith(duration: _player.duration));
    _broadcastState();
  }

  void _broadcastState() {
    final playing = _player.playing;
    playbackState.add(playbackState.value.copyWith(
      controls: [
        if (!_isLive) _rewindControl,
        if (playing) MediaControl.pause else MediaControl.play,
        if (!_isLive) _fastForwardControl,
        MediaControl.stop,
      ],
      systemActions: {
        if (!_isLive) MediaAction.seek,
        if (!_isLive) MediaAction.seekForward,
        if (!_isLive) MediaAction.seekBackward,
        if (!_isLive) MediaAction.rewind,
        if (!_isLive) MediaAction.fastForward,
      },
      androidCompactActionIndices: _isLive ? const [0, 1] : const [0, 1, 2],
      processingState: const {
        ProcessingState.idle: AudioProcessingState.idle,
        ProcessingState.loading: AudioProcessingState.loading,
        ProcessingState.buffering: AudioProcessingState.buffering,
        ProcessingState.ready: AudioProcessingState.ready,
        ProcessingState.completed: AudioProcessingState.completed,
      }[_player.processingState]!,
      playing: playing,
      updatePosition: _player.position,
      bufferedPosition: _player.bufferedPosition,
      speed: _player.speed,
    ));
  }

  @override
  Future<void> play() async {
    try {
      final player = Injector.appInstance.get<CurrentPlayerContract>();
      if (player.playerState == AudioPlayerState.stop) {
        player.playbackSource = 'android_auto';
        try {
          await _playLive(player);
        } finally {
          player.playbackSource = 'app';
        }
        return;
      }
      if (player.playerState == AudioPlayerState.pause) {
        await player.resume();
        return;
      }
    } catch (e, st) {
      _report(e, st, 'AA play()');
    }
    await _player.play();
  }

  @override
  Future<void> pause() async {
    try {
      Injector.appInstance.get<CurrentPlayerContract>().pause();
    } catch (e, st) {
      _report(e, st, 'AA pause()');
    }
    await _player.pause();
  }

  @override
  Future<void> stop() async {
    try {
      Injector.appInstance.get<CurrentPlayerContract>().stop();
    } catch (e, st) {
      _report(e, st, 'AA stop()');
    }
    _allProgramsCacheTime = null; // invalidate on stop so next session fetches fresh
    _tabLoadedAt.clear(); // pestañas: refrescar na seguinte consulta
    await _player.stop();
    await super.stop();
  }

  @override
  Future<void> seek(Duration position) => _player.seek(position);

  @override
  Future<void> fastForward() => _seekBy(_seekStep);

  @override
  Future<void> rewind() => _seekBy(-_seekStep);

  @override
  Future<void> skipToNext() => _seekBy(_seekStep);

  @override
  Future<void> skipToPrevious() => _seekBy(-_seekStep);

  Future<void> _seekBy(Duration offset) async {
    if (_isLive) return;
    final duration = _player.duration ?? Duration.zero;
    var target = _player.position + offset;
    if (target < Duration.zero) target = Duration.zero;
    if (duration > Duration.zero && target > duration) target = duration;
    await _player.seek(target);
  }

  @override
  ValueStream<Map<String, dynamic>> subscribeToChildren(String parentMediaId) {
    return _childrenSubjects.putIfAbsent(
        parentMediaId, () => BehaviorSubject.seeded(<String, dynamic>{}));
  }

  void _notifyInicioChanged() {
    // Forzar refresco: o progreso de "Seguir escoitando" cambiou.
    _tabLoadedAt.remove(_tabLive);
    _notifyTabChanged(_tabLive);
  }

  void _notifyTabChanged(String tab) {
    // putIfAbsent: se a subscrición aínda non existe, o BehaviorSubject garda o
    // valor e emíteo ao subscribirse, polo que non se perde o aviso.
    _childrenSubjects
        .putIfAbsent(tab, () => BehaviorSubject.seeded(<String, dynamic>{}))
        .add(<String, dynamic>{});
  }

  /// Futuro do refresco en curso dunha pestaña (para tests e diagnóstico).
  Future<void> pendingRefresh(String tab) =>
      _tabRefreshing[tab] ?? Future<void>.value();

  @override
  Future<List<MediaItem>> getChildren(String parentMediaId,
      [Map<String, dynamic>? options]) async {
    try {
      FirebaseCrashlytics.instance
          .setCustomKey('aa_browse_parent', parentMediaId);
    } catch (_) {}
    // Nunca deixar que unha pestaña colgue ou lance: Android Auto mostraría
    // "non se pode cargar o contido". Ante fallo/timeout, devolvemos o mínimo.
    try {
      return await _childrenFor(parentMediaId)
          .timeout(const Duration(seconds: 12));
    } catch (e, st) {
      _report(e, st, 'AA getChildren $parentMediaId');
      if (parentMediaId == _tabLive) return _provisionalHome();
      return [];
    }
  }

  Future<List<MediaItem>> _childrenFor(String parentMediaId) async {
    switch (parentMediaId) {
      case AudioService.browsableRootId:
        return [
          MediaItem(
              id: _tabLive,
              title: 'Inicio',
              playable: false,
              extras: _homeStyle()),
          MediaItem(
              id: _tabRecent,
              title: 'Recentes',
              playable: false,
              extras: _gridStyle()),
          MediaItem(
              id: _tabFavorites,
              title: 'Favoritos',
              playable: false,
              extras: _gridStyle()),
          MediaItem(id: _tabPlaylist, title: 'Playlist', playable: false),
        ];
      case _tabLive:
        return _cascadeTab(_tabLive, _provisionalHome);
      case _tabRecent:
        return _cascadeTab(_tabRecent, _provisionalRecent);
      case _tabFavorites:
        return _favoriteChildren();
      case _tabPlaylist:
        return _playlistChildren();
      default:
        if (parentMediaId.startsWith('fav|')) {
          return _favoriteEpisodes(parentMediaId.substring(4));
        }
        return [];
    }
  }

  // ── Cascada: núcleo ───────────────────────────────────────────────────────

  /// Responde ao instante: caché se existe, senón datos provisionais. Se os
  /// datos non son frescos, lanza o refresco en segundo plano (sen esperalo).
  List<MediaItem> _cascadeTab(
      String tab, List<MediaItem> Function() provisional) {
    final items = _tabCache[tab] ??= provisional();
    final loadedAt = _tabLoadedAt[tab];
    final fresh =
        loadedAt != null && DateTime.now().difference(loadedAt) < _tabTtl;
    if (!fresh) _refreshTab(tab);
    return items;
  }

  /// Un único refresco en voo por pestaña. Nunca lanza.
  Future<void> _refreshTab(String tab) {
    return _tabRefreshing[tab] ??= _runRefresh(tab).whenComplete(() {
      _tabRefreshing.remove(tab);
    });
  }

  Future<void> _runRefresh(String tab) async {
    try {
      final ok = tab == _tabLive ? await _refreshHome() : await _refreshRecent();
      // Só se marca como fresco se a fase 1 (a básica) saíu ben; se non,
      // reintentarase na seguinte consulta.
      if (ok) _tabLoadedAt[tab] = DateTime.now();
    } catch (e, st) {
      _report(e, st, 'AA refresh $tab');
    }
  }

  /// Publica a lista da pestaña e avisa a Android Auto só se cambiou.
  void _publish(String tab, List<MediaItem> items) {
    final previous = _tabCache[tab];
    _tabCache[tab] = items;
    if (previous == null || !_sameItems(previous, items)) {
      _notifyTabChanged(tab);
    }
  }

  bool _sameItems(List<MediaItem> a, List<MediaItem> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i].id != b[i].id ||
          a[i].title != b[i].title ||
          a[i].artist != b[i].artist) {
        return false;
      }
    }
    return true;
  }

  /// Ítem non reproducible para que a lista nunca se vexa baleira.
  MediaItem _placeholder(String key, String title) => MediaItem(
        id: '$_placeholderPrefix$key',
        title: title,
        artist: 'CUAC FM 103.4',
        artUri: _artUri(''),
        playable: true,
      );

  // ── Cascada: Inicio ───────────────────────────────────────────────────────

  MediaItem _liveItem(Now now) => MediaItem(
        id: 'live',
        title: now.name,
        artist: 'CUAC FM 103.4',
        artUri: _artUri(now.logoUrl),
        extras: _group('Directo'),
      );

  /// Fase 0 (sen rede): "Directo" mock + "Seguir escoitando" local.
  List<MediaItem> _provisionalHome() {
    _liveNow ??= Now.mock();
    return [_liveItem(_liveNow!), ..._continueChildren(), ..._discoverItems];
  }

  /// Fase 1: programa en directo. Fase 2: "Descubre podcasts" (máis pesada).
  Future<bool> _refreshHome() async {
    var ok = false;
    try {
      final result =
          await _repository.getLiveBroadcast().timeout(_phaseTimeout);
      if (result is Success && result.data != null) {
        _liveNow = result.data;
        _liveReal = true;
        ok = true;
      }
    } catch (e, st) {
      _report(e, st, 'AA _refreshHome getLiveBroadcast');
    }
    _liveNow ??= Now.mock();
    _publish(_tabLive, _provisionalHome());
    if (ok) _persistHome();

    try {
      final programs = await _discoverPrograms().timeout(_phaseTimeout);
      if (programs.isNotEmpty) {
        _discoverItems = programs.map((p) {
          _favoriteByRss[p.rssUrl] = p;
          return MediaItem(
            id: 'fav|${p.rssUrl}',
            title: p.name,
            playable: false,
            artUri: _artUri(p.logoUrl),
            extras: _group('Descubre podcasts'),
          );
        }).toList();
        _publish(_tabLive, _provisionalHome());
        _persistHome();
      }
    } catch (e, st) {
      _report(e, st, 'AA _refreshHome discover');
    }
    return ok;
  }

  /// "Seguir escoitando": local (Hive). Nunca lanza: sen datos, lista baleira.
  List<MediaItem> _continueChildren() {
    try {
      return _buildContinueChildren();
    } catch (e, st) {
      _report(e, st, 'AA _continueChildren');
      return [];
    }
  }

  List<MediaItem> _buildContinueChildren() {
    EpisodeProgressLocalDataSourceContract? store;
    try {
      store =
          Injector.appInstance.get<EpisodeProgressLocalDataSourceContract>();
    } catch (e, st) {
      _report(e, st, 'AA _continueChildren store');
    }
    if (store == null) return [];
    final entries = store.getAll().entries.where((e) {
      final m = e.value;
      final pos = (m['position'] as num?)?.toInt() ?? 0;
      final dur = (m['duration'] as num?)?.toInt() ?? 0;
      return m['completed'] != true &&
          (m['title'] as String?)?.isNotEmpty == true &&
          dur > 0 &&
          pos > 5 &&
          pos < dur * 0.9;
    }).toList()
      ..sort((a, b) => ((b.value['updatedAt'] as num?)?.toInt() ?? 0)
          .compareTo((a.value['updatedAt'] as num?)?.toInt() ?? 0));
    _continueByAudio.clear();
    return entries.take(2).map((e) {
      _continueByAudio[e.key] = e.value;
      final m = e.value;
      final program = m['programName'] as String? ?? 'CUAC FM';
      return MediaItem(
        id: 'cont|${e.key}',
        title: m['title'] as String? ?? '',
        artist: _withLabel(program, _progressLabel(e.key)),
        artUri: _artUri(m['logoUrl'] as String? ?? ''),
        extras: _progressExtras(e.key, _group('Seguir escoitando')),
      );
    }).toList();
  }


  // ── Caché en disco ────────────────────────────────────────────────────────
  static const _diskHome = 'home';
  static const _diskRecent = 'recent';
  static const _groupDiscover = 'Descubre podcasts';
  static const _groupRecent = 'Últimos episodios';
  static const _groupNews = 'Noticias da Coruña';

  Map<String, dynamic> _itemToMap(MediaItem i, String group) => {
        'id': i.id,
        'title': i.title,
        'artist': i.artist,
        'art': i.artUri?.toString(),
        'group': group,
      };

  MediaItem _itemFromMap(Map<String, dynamic> m) {
    final id = m['id'] as String;
    final group = m['group'] as String?;
    var extras = group == null ? <String, dynamic>{} : _group(group);
    if (id.startsWith('ep|')) {
      final sep = id.indexOf('|', 3);
      if (sep > 0) extras = _progressExtras(id.substring(sep + 1), extras);
    }
    final art = m['art'] as String?;
    return MediaItem(
      id: id,
      title: m['title'] as String? ?? '',
      artist: m['artist'] as String?,
      artUri: art == null ? null : Uri.tryParse(art),
      playable: !id.startsWith('fav|'),
      extras: extras,
    );
  }

  String? _rssOf(String id) {
    if (id.startsWith('fav|')) return id.substring(4);
    if (id.startsWith('ep|')) {
      final sep = id.indexOf('|', 3);
      return sep > 0 ? id.substring(3, sep) : null;
    }
    return null;
  }

  /// Programas necesarios para reproducir os ítems restaurados.
  List<Map<String, dynamic>> _programMaps(Iterable<MediaItem> items) {
    final seen = <String>{};
    final out = <Map<String, dynamic>>[];
    for (final i in items) {
      final rss = _rssOf(i.id);
      if (rss == null) continue;
      final p = _favoriteByRss[rss];
      if (p != null && seen.add(rss)) out.add(p.toMap());
    }
    return out;
  }

  void _persistHome() {
    final now = _liveNow;
    if (now == null || !_liveReal) return;
    AndroidAutoDiskCache.write(_diskHome, {
      'live': {
        'name': now.name,
        'description': now.description,
        'programme_url': now.programmeUrl,
        'logo_url': now.logoUrl,
        'rss_url': now.rssUrl,
      },
      'discover': _discoverItems.map((i) => _itemToMap(i, _groupDiscover)).toList(),
      'programs': _programMaps(_discoverItems),
    });
  }

  void _persistRecent() {
    AndroidAutoDiskCache.write(_diskRecent, {
      'recent': _recentItems.map((i) => _itemToMap(i, _groupRecent)).toList(),
      'timetable': _recentByKey.values
          .map((t) => {
                'name': t.name,
                'rssUrl': t.rssUrl,
                'logoUrl': t.logoUrl,
                'start': t.start.millisecondsSinceEpoch,
                'end': t.end.millisecondsSinceEpoch,
              })
          .toList(),
      'bulletins': _bulletinItems.map((i) => _itemToMap(i, _groupNews)).toList(),
      'programs': _programMaps(_bulletinItems),
    });
  }

  List<MediaItem> _itemsFrom(dynamic raw) {
    if (raw is! List) return [];
    return raw
        .map((e) => _itemFromMap(Map<String, dynamic>.from(e as Map)))
        .toList();
  }

  void _restorePrograms(dynamic raw) {
    if (raw is! List) return;
    for (final e in raw) {
      final p = Program.fromFavorite(Map<String, dynamic>.from(e as Map));
      if (p.rssUrl.isNotEmpty) _favoriteByRss[p.rssUrl] = p;
    }
  }

  void _restoreTimetable(dynamic raw) {
    if (raw is! List) return;
    for (final e in raw) {
      final m = Map<String, dynamic>.from(e as Map);
      final start = DateTime.fromMillisecondsSinceEpoch(m['start'] as int);
      final end = DateTime.fromMillisecondsSinceEpoch(m['end'] as int);
      final t = TimeTable.fromInstance({
        'name': m['name'],
        'description': '',
        'start': start.toUtc().toIso8601String(),
        'end': end.toUtc().toIso8601String(),
        'type': 'B',
        'logo_url': m['logoUrl'],
        'rss_url': m['rssUrl'],
      });
      _recentByKey['recent|${t.rssUrl}|${t.start.millisecondsSinceEpoch}'] = t;
    }
  }

  /// Restaura o último contido bo para arrancar sen rede cun coche non baleiro.
  void _restoreFromDisk() {
    try {
      final home = AndroidAutoDiskCache.read(_diskHome);
      if (home != null) {
        final live = home['live'];
        if (live is Map) {
          _liveNow = Now.fromInstance(Map<String, dynamic>.from(live));
          _liveReal = true;
        }
        _restorePrograms(home['programs']);
        _discoverItems = _itemsFrom(home['discover']);
      }
      final recent = AndroidAutoDiskCache.read(_diskRecent);
      if (recent != null) {
        _recentItems = _itemsFrom(recent['recent']);
        _bulletinItems = _itemsFrom(recent['bulletins']);
        _restorePrograms(recent['programs']);
        _restoreTimetable(recent['timetable']);
      }
    } catch (e, st) {
      _report(e, st, 'AA _restoreFromDisk');
    }
  }

  // ── Cascada: Recentes ─────────────────────────────────────────────────────

  /// Fase 0 (sen rede): o que haxa en memoria ou un aviso de carga.
  List<MediaItem> _provisionalRecent() {
    final items = [..._bulletinItems, ..._recentItems];
    return items.isEmpty
        ? [_placeholder('recent_loading', 'Cargando episodios recentes…')]
        : items;
  }

  void _publishRecent({required bool loadFailed}) {
    final items = [..._bulletinItems, ..._recentItems];
    _publish(
      _tabRecent,
      items.isNotEmpty
          ? items
          : [
              _placeholder(
                  'recent_empty',
                  loadFailed
                      ? 'Non se puido cargar. Tenta de novo en breve.'
                      : 'Sen episodios recentes por agora')
            ],
    );
  }

  /// Fase 1: horario (lixeiro). Fase 2: boletíns de Noticias (programas + RSS).
  Future<bool> _refreshRecent() async {
    final formatter = DateFormat('dd/MM/yyyy');
    final nowDate = DateTime.now();
    var ok = false;
    try {
      final result = await _repository
          .getTimetableData(
              formatter.format(nowDate.subtract(const Duration(days: 7))),
              formatter.format(nowDate))
          .timeout(_phaseTimeout);
      if (result is Success) {
        ok = true;
        final timetable = List<TimeTable>.from(result.data ?? []);
        final finished = timetable
            .where((e) =>
                e.type != 'S' &&
                e.end.isBefore(nowDate) &&
                e.rssUrl.isNotEmpty)
            .toList()
          ..sort((a, b) => b.start.compareTo(a.start));
        final seen = <String>{};
        final recent =
            finished.where((e) => seen.add(e.name)).take(20).toList();
        _recentByKey.clear();
        _recentItems = recent.map((e) {
          final key = 'recent|${e.rssUrl}|${e.start.millisecondsSinceEpoch}';
          _recentByKey[key] = e;
          return MediaItem(
            id: key,
            title: e.name,
            artist: '${e.start.day} ${_monthsGl[e.start.month - 1]}',
            artUri: _artUri(e.logoUrl),
            extras: _group('Últimos episodios'),
          );
        }).toList();
      }
    } catch (e, st) {
      _report(e, st, 'AA _refreshRecent getTimetableData');
    }
    _publishRecent(loadFailed: !ok);
    if (ok) _persistRecent();

    // Fase 2 (opcional): se falla ou tarda, mantense o que xa había.
    try {
      final bulletins =
          await _noticiasBulletins().timeout(_bulletinsTimeout);
      if (bulletins.isNotEmpty) {
        _bulletinItems = bulletins;
        _publishRecent(loadFailed: !ok);
        if (ok) _persistRecent();
      }
    } catch (e, st) {
      _report(e, st, 'AA _refreshRecent noticiasBulletins');
    }
    return ok;
  }

  Future<List<MediaItem>> _noticiasBulletins() async {
    Program? found;
    for (final p in await _allPrograms()) {
      final url = p.rssUrl.toLowerCase();
      final name = p.name.toLowerCase();
      if (url.contains('noticias-de-coruna') ||
          (name.contains('noticias') && name.contains('coru'))) {
        found = p;
        break;
      }
    }
    if (found == null || found.rssUrl.isEmpty) return [];
    final program = found;
    _favoriteByRss[program.rssUrl] = program;
    final episodes = await _episodesFor(program.rssUrl);
    if (episodes.isEmpty) return [];
    final sorted = List<Episode>.from(episodes)
      ..sort((a, b) => b.pubDate.compareTo(a.pubDate));
    return sorted.take(4).map((ep) {
      return MediaItem(
        id: 'ep|${program.rssUrl}|${ep.audio}',
        title: ep.title,
        artist: '${ep.pubDate.day} ${_monthsGl[ep.pubDate.month - 1]}',
        artUri: _artUri(program.logoUrl),
        extras: _progressExtras(ep.audio, _group('Noticias da Coruña')),
      );
    }).toList();
  }

  Future<List<MediaItem>> _favoriteChildren() async {
    final favorites = <Program>[];
    await for (final result
        in _invoker.execute(Injector.appInstance.get<GetFavoritesUseCase>())) {
      if (result is Success) {
        favorites.addAll((result.data ?? [])
            .map((e) => Program.fromFavorite(e))
            .toList()
            .cast<Program>());
      }
    }
    // Logos frescos: só se usa a caché (sen esperar rede); quéntase en fondo.
    final logos = <String, String>{};
    for (final p in _allProgramsCache) {
      if (p.rssUrl.isNotEmpty && p.logoUrl.isNotEmpty) logos[p.rssUrl] = p.logoUrl;
    }
    _warmPrograms(_tabFavorites);
    _favoriteByRss.clear();
    final valid = favorites.where((p) => p.rssUrl.isNotEmpty).toList();
    if (valid.isEmpty) {
      return [_placeholder('favorites_empty', 'Aínda non tes favoritos')];
    }
    return valid.map((p) {
      final freshLogo = logos[p.rssUrl];
      if (freshLogo != null && freshLogo.isNotEmpty) p.logoUrl = freshLogo;
      _favoriteByRss[p.rssUrl] = p;
      return MediaItem(
        id: 'fav|${p.rssUrl}',
        title: p.name,
        playable: false,
        artUri: _artUri(p.logoUrl),
      );
    }).toList();
  }

  Future<List<MediaItem>> _favoriteEpisodes(String rssUrl) async {
    final episodes = await _episodesFor(rssUrl);
    final program = _favoriteByRss[rssUrl];
    return episodes.take(30).map((ep) {
      return MediaItem(
        id: 'ep|$rssUrl|${ep.audio}',
        title: ep.title,
        artist: _withLabel(program?.name ?? 'CUAC FM', _progressLabel(ep.audio)),
        artUri: _artUri(program?.logoUrl ?? ''),
        extras: _progressExtras(ep.audio),
      );
    }).toList();
  }

  Future<List<MediaItem>> _playlistChildren() async {
    await _loadPlaylistItems();
    if (_playlistItems.isEmpty) {
      return [_placeholder('playlist_empty', 'A túa playlist está baleira')];
    }
    final logosByName = <String, String>{};
    for (final p in _allProgramsCache) {
      if (p.name.isNotEmpty && p.logoUrl.isNotEmpty) logosByName[p.name] = p.logoUrl;
    }
    _warmPrograms(_tabPlaylist);
    return [
      MediaItem(
        id: 'pl_all',
        title: 'Reproducir todo',
        artist: _playlistItems.length == 1
            ? '1 episodio'
            : '${_playlistItems.length} episodios',
      ),
      ..._playlistItems.map((item) {
        final fresh = logosByName[item['programName']] ?? (item['logoUrl'] ?? '');
        return MediaItem(
          id: 'pl|${item['audio']}',
          title: item['title'] ?? '',
          artist: _withLabel(item['programName'] ?? 'CUAC FM',
              _progressLabel(item['audio'] as String? ?? '')),
          artUri: _artUri(fresh),
          extras: _progressExtras(item['audio'] as String? ?? ''),
        );
      }),
    ];
  }

  Future<String> _freshLogoForProgram(String? programName, String fallback) async {
    if (programName != null && programName.isNotEmpty) {
      for (final p in await _allPrograms()) {
        if (p.name == programName && p.logoUrl.isNotEmpty) return p.logoUrl;
      }
    }
    return fallback;
  }

  Future<void> _loadPlaylistItems() async {
    _playlistItems = [];
    await for (final result
        in _invoker.execute(Injector.appInstance.get<GetPlaylistUseCase>())) {
      if (result is Success) {
        _playlistItems = List<Map<String, dynamic>>.from(result.data ?? []);
      }
    }
  }

  Future<List<Episode>> _episodesFor(String rssUrl) async {
    final cached = _episodesByRss[rssUrl];
    if (cached != null && cached.isNotEmpty) return cached;
    List<Episode> episodes = [];
    try {
      final result = await _repository.getEpisodes(rssUrl);
      if (result is Success) {
        episodes = List<Episode>.from(result.data ?? []);
      }
    } catch (e, st) {
      _report(e, st, 'AA _episodesFor getEpisodes');
    }
    if (_episodesByRss.length >= _episodeCacheMax) {
      _episodesByRss.remove(_episodesByRss.keys.first);
    }
    _episodesByRss[rssUrl] = episodes;
    return episodes;
  }

  @override
  Future<void> playFromMediaId(String mediaId,
      [Map<String, dynamic>? extras]) async {
    playbackState.add(playbackState.value
        .copyWith(processingState: AudioProcessingState.loading));
    try {
      await _handlePlayFromMediaId(mediaId);
    } finally {
      _broadcastState();
    }
  }

  Future<void> _handlePlayFromMediaId(String mediaId) async {
    final player = Injector.appInstance.get<CurrentPlayerContract>();
    player.playbackSource = 'android_auto';
    try {
      await _dispatchPlayFromMediaId(mediaId, player);
    } finally {
      player.playbackSource = 'app';
    }
  }

  @override
  Future<void> playFromSearch(String query,
      [Map<String, dynamic>? extras]) async {
    playbackState.add(playbackState.value
        .copyWith(processingState: AudioProcessingState.loading));
    final player = Injector.appInstance.get<CurrentPlayerContract>();
    player.playbackSource = 'android_auto';
    try {
      await _handleSearch(query, player);
    } finally {
      player.playbackSource = 'app';
      _broadcastState();
    }
  }

  Future<void> _handleSearch(String query, CurrentPlayerContract player) async {
    final normQuery = _normalize(query);
    if (_cleanQuery(normQuery).isEmpty ||
        _liveAliases.any((a) => normQuery.contains(a))) {
      await _playLive(player);
      return;
    }
    final program = _matchProgram(normQuery, await _allPrograms());
    if (program == null) {
      await _playLive(player);
      return;
    }
    final episodes = await _episodesFor(program.rssUrl);
    if (episodes.isEmpty) {
      await _playLive(player);
      return;
    }
    final sorted = List<Episode>.from(episodes)
      ..sort((a, b) => b.pubDate.compareTo(a.pubDate));
    await _playEpisode(player, sorted.first, program.name, program.logoUrl);
  }

  static const _searchStopWords = {
    'pon', 'poner', 'reproduce', 'reproducir', 'escoita', 'escoitar', 'abre',
    'o', 'a', 'os', 'as', 'un', 'unha', 'una', 'de', 'do', 'da', 'dos', 'das',
    'en', 'el', 'la', 'los', 'las', 'e', 'y',
    'ultimo', 'ultima', 'novo', 'nova', 'episodio', 'programa', 'capitulo',
    'cuac', 'fm', 'radio',
  };

  static const _liveAliases = {
    'radio comunitaria', 'comunitaria', 'continuidade',
    'en directo', 'directo', 'a emisora', 'emisora',
    '103.4', '103 4', '1034',
  };

  Program? _matchProgram(String normQuery, List<Program> programs) {
    final cleaned = _cleanQuery(normQuery);
    final target = cleaned.isNotEmpty ? cleaned : normQuery;
    Program? bySubstring;
    int bySubstringLen = 0;
    Program? byFuzzy;
    double byFuzzyScore = 0;
    for (final p in programs) {
      if (p.rssUrl.isEmpty) continue;
      final name = _normalize(p.name);
      if (name.isEmpty) continue;
      if (normQuery.contains(name) ||
          name.contains(normQuery) ||
          (cleaned.isNotEmpty &&
              (cleaned.contains(name) || name.contains(cleaned)))) {
        if (name.length > bySubstringLen) {
          bySubstringLen = name.length;
          bySubstring = p;
        }
        continue;
      }
      if (target.length >= 4) {
        final cleanedName = _cleanQuery(name);
        final score = math.max(
          _similarity(target, name),
          cleanedName.isEmpty ? 0.0 : _similarity(target, cleanedName),
        );
        if (score > byFuzzyScore) {
          byFuzzyScore = score;
          byFuzzy = p;
        }
      }
    }
    if (bySubstring != null) return bySubstring;
    if (byFuzzy != null && byFuzzyScore >= 0.6) return byFuzzy;
    return null;
  }

  String _cleanQuery(String normQuery) {
    return normQuery
        .split(' ')
        .where((t) => t.isNotEmpty && !_searchStopWords.contains(t))
        .join(' ');
  }

  double _similarity(String a, String b) {
    if (a.isEmpty || b.isEmpty) return 0;
    final distance = _levenshtein(a, b);
    final maxLen = math.max(a.length, b.length);
    return 1 - distance / maxLen;
  }

  int _levenshtein(String s, String t) {
    if (s == t) return 0;
    if (s.isEmpty) return t.length;
    if (t.isEmpty) return s.length;
    var prev = List<int>.generate(t.length + 1, (i) => i);
    var curr = List<int>.filled(t.length + 1, 0);
    for (var i = 0; i < s.length; i++) {
      curr[0] = i + 1;
      for (var j = 0; j < t.length; j++) {
        final cost = s[i] == t[j] ? 0 : 1;
        curr[j + 1] = math.min(
          math.min(curr[j] + 1, prev[j + 1] + 1),
          prev[j] + cost,
        );
      }
      final tmp = prev;
      prev = curr;
      curr = tmp;
    }
    return prev[t.length];
  }

  Future<List<Program>> _allPrograms() async {
    final now = DateTime.now();
    final cacheValid = _allProgramsCacheTime != null &&
        now.difference(_allProgramsCacheTime!) < _allProgramsCacheTtl;
    if (_allProgramsCache.isNotEmpty && cacheValid) return _allProgramsCache;
    try {
      final result = await _repository.getAllPodcasts();
      if (result is Success) {
        _allProgramsCache = List<Program>.from(result.data ?? []);
        _allProgramsCacheTime = now;
      }
    } catch (e, st) {
      _report(e, st, 'AA _allPrograms getAllPodcasts');
    }
    return _allProgramsCache;
  }

  /// Quenta a caché de programas en segundo plano. Se estaba baleira, avisa ás
  /// pestañas que a pediron para que repinten con logos reais.
  void _warmPrograms(String tab) {
    final cacheValid = _allProgramsCache.isNotEmpty &&
        _allProgramsCacheTime != null &&
        DateTime.now().difference(_allProgramsCacheTime!) < _allProgramsCacheTtl;
    if (cacheValid) return;
    final hadCache = _allProgramsCache.isNotEmpty;
    if (!hadCache) _tabsWaitingForPrograms.add(tab);
    _programsWarm ??= () async {
      try {
        await _allPrograms().timeout(_phaseTimeout);
      } catch (e, st) {
        _report(e, st, 'AA _warmPrograms');
      } finally {
        _programsWarm = null;
      }
      final waiting = _tabsWaitingForPrograms.toList();
      _tabsWaitingForPrograms.clear();
      if (!hadCache && _allProgramsCache.isNotEmpty) {
        waiting.forEach(_notifyTabChanged);
      }
    }();
  }

  String _normalize(String input) {
    var s = input.toLowerCase();
    const accents = {
      'á': 'a', 'à': 'a', 'ä': 'a', 'â': 'a', 'ã': 'a',
      'é': 'e', 'è': 'e', 'ë': 'e', 'ê': 'e',
      'í': 'i', 'ì': 'i', 'ï': 'i', 'î': 'i',
      'ó': 'o', 'ò': 'o', 'ö': 'o', 'ô': 'o', 'õ': 'o',
      'ú': 'u', 'ù': 'u', 'ü': 'u', 'û': 'u',
      'ñ': 'n', 'ç': 'c',
    };
    final buffer = StringBuffer();
    for (final ch in s.split('')) {
      buffer.write(accents[ch] ?? ch);
    }
    return buffer
        .toString()
        .replaceAll(RegExp(r'[^a-z0-9 ]'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  Future<void> _dispatchPlayFromMediaId(
      String mediaId, CurrentPlayerContract player) async {
    if (mediaId == 'live') {
      await _playLive(player);
      return;
    }
    if (mediaId.startsWith('recent|')) {
      final item = _recentByKey[mediaId];
      if (item == null) return;
      final episodes = await _episodesFor(item.rssUrl);
      if (episodes.isEmpty) return;
      final sorted = List<Episode>.from(episodes)
        ..sort((a, b) => (a.pubDate.difference(item.start).inSeconds.abs())
            .compareTo(b.pubDate.difference(item.start).inSeconds.abs()));
      await _playEpisode(player, sorted.first, item.name, item.logoUrl);
      return;
    }
    if (mediaId.startsWith('cont|')) {
      final audio = mediaId.substring(5);
      final m = _continueByAudio[audio];
      final episode = Episode.fromMap({
        'title': m?['title'] ?? '',
        'audio': audio,
        'link': audio,
      });
      await _playEpisode(player, episode,
          m?['programName'] as String? ?? episode.title,
          m?['logoUrl'] as String? ?? '');
      return;
    }
    if (mediaId.startsWith('ep|')) {
      final rest = mediaId.substring(3);
      final sep = rest.indexOf('|');
      if (sep < 0) return;
      final rssUrl = rest.substring(0, sep);
      final audio = rest.substring(sep + 1);
      final episodes = await _episodesFor(rssUrl);
      Episode? episode;
      for (final e in episodes) {
        if (e.audio == audio) episode = e;
      }
      if (episode == null) return;
      final program = _favoriteByRss[rssUrl];
      await _playEpisode(
          player, episode, program?.name ?? episode.title, program?.logoUrl ?? '');
      return;
    }
    if (mediaId == 'pl_all') {
      if (_playlistItems.isEmpty) await _loadPlaylistItems();
      if (_playlistItems.isEmpty) return;
      final item = _playlistItems.first;
      final episode = Episode.fromMap(item);
      final logo = await _freshLogoForProgram(
          item['programName'] as String?, item['logoUrl'] ?? '');
      await _playEpisode(
          player, episode, item['programName'] ?? episode.title, logo);
      return;
    }
    if (mediaId.startsWith('pl|')) {
      final audio = mediaId.substring(3);
      Map<String, dynamic>? item;
      for (final it in _playlistItems) {
        if (it['audio'] == audio) item = it;
      }
      if (item == null) return;
      final episode = Episode.fromMap(item);
      final logo = await _freshLogoForProgram(
          item['programName'] as String?, item['logoUrl'] ?? '');
      await _playEpisode(
          player, episode, item['programName'] ?? episode.title, logo);
    }
  }

  Future<void> _playLive(CurrentPlayerContract player) async {
    var now = _liveNow;
    if (now == null) {
      try {
        final result = await _repository.getLiveBroadcast();
        if (result is Success) now = result.data;
      } catch (e, st) {
        _report(e, st, 'AA _playLive getLiveBroadcast');
      }
      now ??= Now.mock();
      _liveNow = now;
    }
    player.isPodcast = false;
    player.now = now;
    player.currentSong = now.name;
    player.currentImage = now.logoUrl;
    if (player.isPlaying()) {
      await player.stopAndPlay();
    } else {
      await player.play();
    }
  }

  Future<void> _playEpisode(CurrentPlayerContract player, Episode episode,
      String programName, String logoUrl) async {
    player.isPodcast = true;
    player.episode = episode;
    player.currentSong = programName;
    player.currentSubtitle = episode.title;
    player.currentImage = logoUrl.isNotEmpty ? logoUrl : _defaultProgrammeArt;
    if (player.isPlaying() || player.isPaused()) {
      await player.stopAndPlay();
    } else {
      await player.play();
    }
  }

  Map<String, dynamic> _progressExtras(String audioId,
      [Map<String, dynamic>? base]) {
    final extras = <String, dynamic>{};
    if (base != null) extras.addAll(base);
    if (audioId.isEmpty) return extras;
    try {
      final store =
          Injector.appInstance.get<EpisodeProgressLocalDataSourceContract>();
      final progress = store.getProgress(audioId);
      if (progress == null) return extras;
      final pos = (progress['position'] as num?)?.toInt() ?? 0;
      final dur = (progress['duration'] as num?)?.toInt() ?? 0;
      if (progress['completed'] == true) {
        extras[_completionStatus] = _completionFullyPlayed;
      } else if (pos > 0 && dur > 0) {
        extras[_completionStatus] = _completionPartiallyPlayed;
        extras[_completionPercentage] = (pos / dur).clamp(0.0, 1.0);
      }
    } catch (e, st) {
      _report(e, st, 'AA _progressExtras');
    }
    return extras;
  }

  String? _progressLabel(String audioId) {
    if (audioId.isEmpty) return null;
    try {
      final store =
          Injector.appInstance.get<EpisodeProgressLocalDataSourceContract>();
      final progress = store.getProgress(audioId);
      if (progress == null) return null;
      if (progress['completed'] == true) return 'Escoitado';
      final pos = (progress['position'] as num?)?.toInt() ?? 0;
      final dur = (progress['duration'] as num?)?.toInt() ?? 0;
      if (pos > 0 && dur > 0 && pos < dur) {
        return 'Restante: ${_formatRemaining(dur - pos)}';
      }
    } catch (e, st) {
      _report(e, st, 'AA _progressLabel');
    }
    return null;
  }

  String _formatRemaining(int seconds) {
    final totalMin = (seconds / 60).ceil();
    if (totalMin < 1) return '<1 min';
    if (totalMin < 60) return '$totalMin min';
    final h = totalMin ~/ 60;
    final m = totalMin % 60;
    return m == 0 ? '$h h' : '$h h $m min';
  }

  String _withLabel(String base, String? label) =>
      label == null ? base : '$base · $label';

  void _report(Object error, StackTrace stack, String reason) {
    try {
      final crashlytics = FirebaseCrashlytics.instance;
      crashlytics.setCustomKey('source', 'android_auto_handler');
      crashlytics.recordError(error, stack, reason: reason, fatal: false);
    } catch (_) {}
  }

  Map<String, dynamic> _gridStyle() => {
        _csBrowsableHint: _csGridItem,
        _csPlayableHint: _csGridItem,
        _csBrowsableHintLegacy: _csGridItem,
        _csPlayableHintLegacy: _csGridItem,
      };

  Map<String, dynamic> _homeStyle() => {
        _csBrowsableHint: _csGridItem,
        _csPlayableHint: _csListItem,
        _csBrowsableHintLegacy: _csGridItem,
        _csPlayableHintLegacy: _csListItem,
      };

  Map<String, dynamic> _group(String title) => {
        _csGroupTitleHint: title,
        _csGroupTitleHintLegacy: title,
      };

  Future<List<Program>> _discoverPrograms() async {
    List<Program> programs = [];
    try {
      final result = await _repository.getAllPodcasts();
      if (result is Success) programs = List<Program>.from(result.data ?? []);
    } catch (e, st) {
      _report(e, st, 'AA _discoverPrograms getAllPodcasts');
    }
    Box? cache;
    try {
      cache = Hive.box('episodes_cache');
    } catch (e, st) {
      _report(e, st, 'AA _discoverPrograms episodes_cache');
    }
    final withEpisodes = programs
        .where((p) => p.rssUrl.isNotEmpty && cache?.get(p.rssUrl) == true)
        .toList();
    final base = withEpisodes.isNotEmpty ? withEpisodes : <Program>[];
    if (base.isEmpty) return [];
    base.shuffle(math.Random(DateTime.now().year));
    final week = _isoWeek();
    final start = (week * 3) % base.length;
    final pick = <Program>[];
    for (int i = 0; i < 3 && i < base.length; i++) {
      pick.add(base[(start + i) % base.length]);
    }
    return pick;
  }

  int _isoWeek() {
    final now = DateTime.now();
    final jan4 = DateTime(now.year, 1, 4);
    final firstMonday = jan4.subtract(Duration(days: jan4.weekday - 1));
    return now.difference(firstMonday).inDays ~/ 7;
  }

  Uri _artUri(String url) {
    if (url.contains('cuac_music_cover')) {
      return Uri.parse(_musicCoverArt);
    }
    if (url.isEmpty ||
        url.startsWith('assets/') ||
        url.contains('default-programme-photo')) {
      return Uri.parse(_defaultProgrammeArt);
    }
    return Uri.parse(url);
  }
}
