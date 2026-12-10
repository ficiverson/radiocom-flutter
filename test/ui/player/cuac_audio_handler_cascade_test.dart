import 'dart:async';
import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:cuacfm/data/datasource/episode_progress_local_datasource_contract.dart';
import 'package:cuacfm/domain/repository/favorites_repository_contract.dart';
import 'package:cuacfm/domain/repository/playlist_repository_contract.dart';
import 'package:cuacfm/domain/repository/radiocom_repository_contract.dart';
import 'package:cuacfm/domain/result/result.dart';
import 'package:cuacfm/injector/dependency_injector.dart';
import 'package:cuacfm/models/episode.dart';
import 'package:cuacfm/models/new.dart';
import 'package:cuacfm/models/now.dart';
import 'package:cuacfm/models/outstanding.dart';
import 'package:cuacfm/models/program.dart';
import 'package:cuacfm/models/radiostation.dart';
import 'package:cuacfm/models/time_table.dart';
import 'package:cuacfm/ui/player/cuac_audio_handler.dart';
import 'package:cuacfm/ui/player/current_player.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:injector/injector.dart';
import 'package:just_audio/just_audio.dart';
import 'package:mockito/mockito.dart';

import '../../instrument/data/local_repository_mock.dart';
import '../../instrument/helper/helper-instrument.dart';
import '../../instrument/model/now_instrument.dart';
import '../../instrument/model/program_instrument.dart';
import '../../instrument/model/timetable_instrument.dart';

// ---------------------------------------------------------------------------
// Fakes
// ---------------------------------------------------------------------------
class _FakeAudioPlayer extends Fake implements AudioPlayer {
  final _playbackEventCtrl = StreamController<PlaybackEvent>.broadcast();
  final _playingCtrl = StreamController<bool>.broadcast();
  final _durationCtrl = StreamController<Duration?>.broadcast();

  @override
  Stream<PlaybackEvent> get playbackEventStream => _playbackEventCtrl.stream;
  @override
  Stream<bool> get playingStream => _playingCtrl.stream;
  @override
  Stream<Duration?> get durationStream => _durationCtrl.stream;

  bool _playing = false;

  @override
  bool get playing => _playing;
  @override
  ProcessingState get processingState => ProcessingState.idle;
  @override
  Duration get position => Duration.zero;
  @override
  Duration get bufferedPosition => Duration.zero;
  @override
  double get speed => 1.0;
  @override
  Duration? get duration => null;

  int playCalls = 0;

  @override
  Future<void> play() async {
    playCalls++;
    _playing = true;
  }

  void emitPlaying(bool value) => _playingCtrl.add(value);

  void fakeClose() {
    _playbackEventCtrl.close();
    _playingCtrl.close();
    _durationCtrl.close();
  }
}

class _FakeProgressStore implements EpisodeProgressLocalDataSourceContract {
  @override
  void save(String episodeId, int positionSeconds, int durationSeconds,
      {String? title, String? programName, String? logoUrl}) {}
  @override
  void markCompleted(String episodeId, int durationSeconds) {}
  @override
  Map<String, dynamic>? getProgress(String episodeId) => null;
  @override
  Map<String, Map<String, dynamic>> getAll() => {};
}

/// Repositorio cuyas respostas se controlan desde o test.
class _FakeRepo implements CuacRepositoryContract {
  Future<Result<Now>> Function() live =
      () async => Success(NowInstrument.givenANow(), Status.ok);
  Future<Result<List<TimeTable>>> Function() timetable = () async => Success(
      [TimeTableInstrument.givenATimeTable(isLive: true)], Status.ok);
  Future<Result<List<Program>>> Function() programs =
      () async => Success([ProgramInstrument.givenAProgram()], Status.ok);
  Future<Result<List<Episode>>> Function() episodes =
      () async => Success(<Episode>[], Status.ok);

  int liveCalls = 0;
  int timetableCalls = 0;
  int programCalls = 0;

  @override
  Future<Result<Now>> getLiveBroadcast() {
    liveCalls++;
    return live();
  }

  @override
  Future<Result<List<TimeTable>>> getTimetableData(String after, String before) {
    timetableCalls++;
    return timetable();
  }

  @override
  Future<Result<List<Program>>> getAllPodcasts() {
    programCalls++;
    return programs();
  }

  @override
  Future<Result<List<Episode>>> getEpisodes(String feedUrl) => episodes();

  @override
  Future<Result<RadioStation>> getRadioStationData() =>
      throw UnimplementedError();
  @override
  Future<Result<List<New>>> getNews() => throw UnimplementedError();
  @override
  Future<Result<Outstanding>> getOutStanding(String url) =>
      throw UnimplementedError();
}

Future<void> _pump() => Future<void>.delayed(Duration.zero);

List<String> _ids(List<MediaItem> items) => items.map((i) => i.id).toList();

// ---------------------------------------------------------------------------
// Tests
// ---------------------------------------------------------------------------
void main() {
  late Directory hiveDir;
  late _FakeAudioPlayer player;
  late CuacAudioHandler handler;
  late _FakeRepo repo;
  late MockFavoritesRepository favorites;
  late MockPlaylistRepository playlist;
  final subscriptions = <StreamSubscription>[];

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    hiveDir = await setupHiveForTest();
    DependencyInjector().loadModules();
    // Program.fromInstance (usado polos fixtures) le CuacLocalization.
    mockTranslationsWithLocale();
  });

  tearDownAll(() async {
    await teardownHiveForTest(hiveDir).timeout(
      const Duration(seconds: 5),
      onTimeout: () {},
    );
  });

  setUp(() async {
    await Hive.box('episodes_cache').clear();
    await Hive.box('aa_cache').clear();
    repo = _FakeRepo();
    favorites = MockFavoritesRepository();
    playlist = MockPlaylistRepository();
    // Estes mocks só definen returnValue: sen stub explícito lanzan
    // MissingStubError. Datos por defecto; cada test pode sobrescribilos.
    when(favorites.getFavorites())
        .thenReturn(MockFavoritesRepository.favorites());
    when(playlist.getRawItems())
        .thenReturn(MockPlaylistRepository.playlistItems());
    Injector.appInstance.registerDependency<CuacRepositoryContract>(() => repo,
        override: true);
    Injector.appInstance.registerDependency<FavoritesRepositoryContract>(
        () => favorites,
        override: true);
    Injector.appInstance.registerDependency<PlaylistRepositoryContract>(
        () => playlist,
        override: true);
    Injector.appInstance.registerSingleton<EpisodeProgressLocalDataSourceContract>(
        () => _FakeProgressStore(),
        override: true);
    Injector.appInstance.registerDependency<CurrentPlayerContract>(
        () => MockPlayer(),
        override: true);
    player = _FakeAudioPlayer();
    handler = CuacAudioHandler(player);
  });

  tearDown(() async {
    for (final s in subscriptions) {
      await s.cancel();
    }
    subscriptions.clear();
    player.fakeClose();
  });

  // -------------------------------------------------------------------------
  group('Inicio (tab_live)', () {
    test('responde ao instante co directo mock sen agardar pola rede', () async {
      final pending = Completer<Result<Now>>();
      repo.live = () => pending.future; // a rede non responde

      final items = await handler
          .getChildren('tab_live')
          .timeout(const Duration(seconds: 1));

      expect(items, isNotEmpty);
      expect(items.first.id, 'live');
      expect(items.first.title, Now.mock().name);
      expect(repo.liveCalls, 1, reason: 'o refresco arrancou en segundo plano');

      pending.complete(Success(NowInstrument.givenANow(), Status.ok));
      await handler.pendingRefresh('tab_live');
    });

    test('fase 1 troca o mock polo programa real e avisa unha vez', () async {
      var notifications = 0;
      subscriptions.add(handler
          .subscribeToChildren('tab_live')
          .listen((_) => notifications++));
      await _pump();
      final baseline = notifications;

      final first = await handler.getChildren('tab_live');
      expect(first.first.title, Now.mock().name);

      await handler.pendingRefresh('tab_live');
      await _pump();
      expect(notifications, greaterThan(baseline));

      final settled = notifications;
      final second = await handler.getChildren('tab_live');
      await _pump();
      expect(second.first.title, NowInstrument.givenANow().name);
      expect(notifications, settled, reason: 'sen bucle de avisos');
      expect(repo.liveCalls, 1, reason: 'datos frescos: sen nova descarga');
    });

    test('varias consultas simultáneas fan unha única descarga', () async {
      await Future.wait([
        handler.getChildren('tab_live'),
        handler.getChildren('tab_live'),
        handler.getChildren('tab_live'),
      ]);
      await handler.pendingRefresh('tab_live');
      expect(repo.liveCalls, 1);
    });

    test('fase 2 engade "Descubre podcasts" cando chegan', () async {
      await Hive.box('episodes_cache').put('http://feed', true);

      await handler.getChildren('tab_live');
      await handler.pendingRefresh('tab_live');
      final items = await handler.getChildren('tab_live');

      expect(_ids(items), containsAll(['live', 'fav|http://feed']));
    });

    test('se a rede falla mantense o contido anterior', () async {
      await Hive.box('episodes_cache').put('http://feed', true);
      await handler.getChildren('tab_live');
      await handler.pendingRefresh('tab_live');

      // A rede cae e o usuario remata un podcast (invalida a caché de Inicio).
      repo.live = () async => throw Exception('net');
      repo.programs = () async => throw Exception('net');
      handler.setNowPlaying(const MediaItem(id: 'ep', title: 'ep'),
          isLive: false);
      player.emitPlaying(true);
      await _pump();
      player.emitPlaying(false);
      await _pump();

      await handler.getChildren('tab_live');
      await handler.pendingRefresh('tab_live');
      final items = await handler.getChildren('tab_live');

      expect(_ids(items), containsAll(['live', 'fav|http://feed']));
      expect(items.first.title, NowInstrument.givenANow().name);
    });

    test('se a fase 1 esgota o tempo non se marca como fresco e reintenta',
        () async {
      repo.live = () => Completer<Result<Now>>().future; // nunca responde

      final first = await handler.getChildren('tab_live');
      expect(first.first.title, Now.mock().name);
      await handler.pendingRefresh('tab_live').timeout(
            const Duration(seconds: 12),
          );

      final second = await handler.getChildren('tab_live');
      expect(second.first.title, Now.mock().name,
          reason: 'segue o directo mock, nunca baleiro');
      expect(repo.liveCalls, 2, reason: 'reintenta ao non estar fresco');
      await handler.pendingRefresh('tab_live').timeout(
            const Duration(seconds: 12),
          );
    }, timeout: const Timeout(Duration(seconds: 40)));
  });

  // -------------------------------------------------------------------------
  group('Recentes (tab_recent)', () {
    test('mostra un aviso de carga ao instante, nunca baleiro', () async {
      final pending = Completer<Result<List<TimeTable>>>();
      repo.timetable = () => pending.future;

      final items = await handler
          .getChildren('tab_recent')
          .timeout(const Duration(seconds: 1));

      expect(items, hasLength(1));
      expect(items.single.id, startsWith('ph|'));

      pending.complete(Success(<TimeTable>[], Status.ok));
      await handler.pendingRefresh('tab_recent');
    });

    test('a fase 1 substitúe o aviso polos episodios do horario', () async {
      var notifications = 0;
      subscriptions.add(handler
          .subscribeToChildren('tab_recent')
          .listen((_) => notifications++));
      await _pump();
      final baseline = notifications;

      await handler.getChildren('tab_recent');
      await handler.pendingRefresh('tab_recent');
      await _pump();
      final items = await handler.getChildren('tab_recent');

      expect(items.any((i) => i.id.startsWith('recent|')), isTrue);
      expect(items.any((i) => i.id.startsWith('ph|')), isFalse);
      expect(notifications, greaterThan(baseline));
      expect(repo.timetableCalls, 1);
    });

    test('a fase 2 (boletíns) é opcional: se falla, o horario segue', () async {
      repo.programs = () async => throw Exception('net');

      await handler.getChildren('tab_recent');
      await handler.pendingRefresh('tab_recent');
      final items = await handler.getChildren('tab_recent');

      expect(items.any((i) => i.id.startsWith('recent|')), isTrue);
    });

    test('con erro de rede mostra mensaxe (non baleiro) e reintenta', () async {
      repo.timetable = () async => throw Exception('net');

      await handler.getChildren('tab_recent');
      await handler.pendingRefresh('tab_recent');
      final items = await handler.getChildren('tab_recent');

      expect(items.single.id, 'ph|recent_empty');
      expect(items.single.title, contains('Non se puido cargar'));
      await handler.pendingRefresh('tab_recent');
      expect(repo.timetableCalls, 2, reason: 'non se marca fresco');
    });

    test('sen episodios no horario mostra mensaxe informativa', () async {
      repo.timetable = () async => Success(<TimeTable>[], Status.ok);

      await handler.getChildren('tab_recent');
      await handler.pendingRefresh('tab_recent');
      final items = await handler.getChildren('tab_recent');

      expect(items.single.id, 'ph|recent_empty');
      expect(items.single.title, contains('Sen episodios'));
    });
  });

  // -------------------------------------------------------------------------
  group('Favoritos e Playlist', () {
    test('Favoritos non agarda pola rede dos logos', () async {
      repo.programs = () => Completer<Result<List<Program>>>().future;

      final items = await handler
          .getChildren('tab_favorites')
          .timeout(const Duration(seconds: 1));

      expect(_ids(items), ['fav|http://feed']);
    });

    test('Favoritos baleiro mostra un placeholder', () async {
      when(favorites.getFavorites()).thenReturn([]);

      final items = await handler.getChildren('tab_favorites');

      expect(items.single.id, 'ph|favorites_empty');
    });

    test('Playlist baleira mostra un placeholder', () async {
      when(playlist.getRawItems()).thenReturn(<Map<String, dynamic>>[]);

      final items = await handler.getChildren('tab_playlist');

      expect(items.single.id, 'ph|playlist_empty');
    });

    test('Playlist con contido non agarda pola rede dos logos', () async {
      repo.programs = () => Completer<Result<List<Program>>>().future;

      final items = await handler
          .getChildren('tab_playlist')
          .timeout(const Duration(seconds: 1));

      expect(items.first.id, 'pl_all');
    });

    test('cando chegan os programas repinta Favoritos con logos reais',
        () async {
      var notifications = 0;
      subscriptions.add(handler
          .subscribeToChildren('tab_favorites')
          .listen((_) => notifications++));
      await _pump();
      final baseline = notifications;

      await handler.getChildren('tab_favorites');
      // Dá tempo a que remate a quecedura en segundo plano.
      await Future<void>.delayed(const Duration(milliseconds: 100));

      expect(notifications, greaterThan(baseline));
      expect(repo.programCalls, greaterThanOrEqualTo(1));
    });
  });

  // -------------------------------------------------------------------------
  group('Caché en disco', () {
    late _FakeAudioPlayer secondPlayer;

    setUp(() => secondPlayer = _FakeAudioPlayer());
    tearDown(() => secondPlayer.fakeClose());

    test('Inicio restaura o último contido real sen rede', () async {
      await Hive.box('episodes_cache').put('http://feed', true);
      await handler.getChildren('tab_live');
      await handler.pendingRefresh('tab_live');

      // "Reinicio" da app: novo handler, a rede non responde.
      repo.live = () => Completer<Result<Now>>().future;
      final restarted = CuacAudioHandler(secondPlayer);
      final items = await restarted
          .getChildren('tab_live')
          .timeout(const Duration(seconds: 1));

      expect(items.first.title, NowInstrument.givenANow().name,
          reason: 'directo real do disco, non o mock');
      expect(_ids(items), contains('fav|http://feed'));
    });

    test('Recentes restaura os episodios sen rede', () async {
      await handler.getChildren('tab_recent');
      await handler.pendingRefresh('tab_recent');

      repo.timetable = () => Completer<Result<List<TimeTable>>>().future;
      final restarted = CuacAudioHandler(secondPlayer);
      final items = await restarted
          .getChildren('tab_recent')
          .timeout(const Duration(seconds: 1));

      expect(items.any((i) => i.id.startsWith('recent|')), isTrue);
      expect(items.any((i) => i.id.startsWith('ph|')), isFalse);
    });

    test('un episodio restaurado de Recentes pode reproducirse', () async {
      await handler.getChildren('tab_recent');
      await handler.pendingRefresh('tab_recent');
      final saved = (await handler.getChildren('tab_recent'))
          .firstWhere((i) => i.id.startsWith('recent|'));

      final restarted = CuacAudioHandler(secondPlayer);
      repo.episodes =
          () async => Success(<Episode>[], Status.ok); // sen episodios: sen efecto
      await restarted.playFromMediaId(saved.id); // non debe lanzar

      expect(secondPlayer.playCalls, 0);
    });

    test('datos corruptos no disco ignóranse (arranca co mock)', () async {
      await Hive.box('aa_cache').put('home', 'lixo');
      await Hive.box('aa_cache').put('recent', {'savedAt': 'non-é-un-int'});
      repo.live = () => Completer<Result<Now>>().future;

      final restarted = CuacAudioHandler(secondPlayer);
      final home = await restarted.getChildren('tab_live');
      final recent = await restarted.getChildren('tab_recent');

      expect(home.first.title, Now.mock().name);
      expect(recent.single.id, startsWith('ph|'));
    });

    test('datos caducados (máis de 7 días) ignóranse', () async {
      final old = DateTime.now()
          .subtract(const Duration(days: 8))
          .millisecondsSinceEpoch;
      await Hive.box('aa_cache').put('home', {
        'savedAt': old,
        'live': {
          'name': 'Vello',
          'description': '',
          'programme_url': '',
          'logo_url': '',
          'rss_url': '',
        },
      });
      repo.live = () => Completer<Result<Now>>().future;

      final restarted = CuacAudioHandler(secondPlayer);
      final home = await restarted.getChildren('tab_live');

      expect(home.first.title, Now.mock().name);
    });

    test('se a fase 1 falla non se sobrescribe o disco co mock', () async {
      await handler.getChildren('tab_live');
      await handler.pendingRefresh('tab_live'); // garda "Spoiler"

      final failing = _FakeRepo()..live = () async => throw Exception('net');
      Injector.appInstance.registerDependency<CuacRepositoryContract>(
          () => failing,
          override: true);
      final restarted = CuacAudioHandler(secondPlayer);
      await restarted.getChildren('tab_live');
      await restarted.pendingRefresh('tab_live');

      final third = CuacAudioHandler(_FakeAudioPlayer());
      final items = await third.getChildren('tab_live');
      expect(items.first.title, NowInstrument.givenANow().name);
    });
  });

  // -------------------------------------------------------------------------
  group('Robustez', () {
    test('a raíz devolve as catro pestañas', () async {
      final items = await handler.getChildren(AudioService.browsableRootId);
      expect(_ids(items),
          ['tab_live', 'tab_recent', 'tab_favorites', 'tab_playlist']);
    });

    test('un placeholder non se pode reproducir (sen efecto)', () async {
      await handler.playFromMediaId('ph|recent_loading');
      expect(player.playCalls, 0);
    });

    test('un id descoñecido devolve lista baleira sen lanzar', () async {
      expect(await handler.getChildren('non_existe'), isEmpty);
    });
  });
}
