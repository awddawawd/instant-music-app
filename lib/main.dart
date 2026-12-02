import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'core/cache/local_cache_store.dart';
import 'core/downloads/fake_download_manager.dart';
import 'core/motion/motion_tokens.dart';
import 'core/network/deezer_public_client.dart';
import 'core/player/playback_controller.dart';
import 'core/sync/library_outbox.dart';
import 'core/sync/sync_engine.dart';
import 'data/repositories/music_repository.dart';
import 'ui/player/mini_player_bar.dart';
import 'ui/screens/search_screen.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  final LocalCacheStore cache = await LocalCacheStore.open();
  final PrioritySyncEngine sync = PrioritySyncEngine(maxConcurrency: 3);
  final DeezerPublicClient api = DeezerPublicClient();
  final MusicRepository repository = MusicRepository(
    cache: cache,
    sync: sync,
    api: api,
  );

  // Optimistic Favorites + Playlist outbox sharing the same SQLite DB.
  final LibraryOutboxStore library = LibraryOutboxStore(
    database: cache.database,
  );
  await library.init();

  // Persistent simulated offline download manager sharing SQLite DB.
  final FakeDownloadManager downloads = FakeDownloadManager(
    database: cache.database,
  );
  await downloads.init();

  // Spotify-style playback + queue engine (plays official 30s public previews
  // with seamless offline simulated fallback).
  final PlaybackController player = PlaybackController(repository: repository);

  runApp(
    InstantMusicApp(
      repository: repository,
      library: library,
      player: player,
      downloads: downloads,
    ),
  );
}

class InstantMusicApp extends StatefulWidget {
  const InstantMusicApp({
    super.key,
    required this.repository,
    required this.library,
    required this.player,
    required this.downloads,
  });

  final MusicRepository repository;
  final LibraryOutboxStore library;
  final PlaybackController player;
  final FakeDownloadManager downloads;

  @override
  State<InstantMusicApp> createState() => _InstantMusicAppState();
}

class _InstantMusicAppState extends State<InstantMusicApp> {
  /// Starts with zero animations everywhere; switch to [MotionTokens.standard]
  /// later in this single line without touching any screen or data code.
  static const MotionTokens _motionTokens = MotionTokens.instant;

  late final AppLifecycleListener _lifecycleListener;
  late final StreamSubscription<MutationRollbackEvent> _rollbackSub;
  final GlobalKey<ScaffoldMessengerState> _messengerKey =
      GlobalKey<ScaffoldMessengerState>();
  final GlobalKey<NavigatorState> _navigatorKey = GlobalKey<NavigatorState>();
  final ValueNotifier<bool> _nowPlayingOpen = ValueNotifier<bool>(false);

  @override
  void initState() {
    super.initState();
    _lifecycleListener = AppLifecycleListener(
      onResume: () {
        widget.repository.sync.resumeBackground();
        unawaited(widget.repository.refreshStaleOnForeground());
        unawaited(widget.library.flush());
      },
      onPause: () => widget.repository.sync.pauseBackground(),
      onInactive: () => widget.repository.sync.pauseBackground(),
    );
    _rollbackSub = widget.library.rollbackEvents.listen((event) {
      _messengerKey.currentState?.showSnackBar(
        SnackBar(
          content: Text('Reverted ${event.opType}: ${event.reason}'),
        ),
      );
    });
  }

  @override
  void dispose() {
    _rollbackSub.cancel();
    _lifecycleListener.dispose();
    _nowPlayingOpen.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MotionScope(
      tokens: _motionTokens,
      child: MaterialApp(
        navigatorKey: _navigatorKey,
        scaffoldMessengerKey: _messengerKey,
        debugShowCheckedModeBanner: false,
        title: 'Instant Music',
        theme: ThemeData(
          useMaterial3: true,
          colorSchemeSeed: Colors.indigo,
          splashFactory: _motionTokens.isInstant
              ? NoSplash.splashFactory
              : InkSparkle.splashFactory,
        ),
        builder: (BuildContext context, Widget? child) {
          return Column(
            children: <Widget>[
              Expanded(child: child ?? const SizedBox.shrink()),
              MiniPlayerBar(
                navigatorKey: _navigatorKey,
                repository: widget.repository,
                library: widget.library,
                player: widget.player,
                downloads: widget.downloads,
                nowPlayingOpen: _nowPlayingOpen,
              ),
            ],
          );
        },
        home: SearchScreen(
          repository: widget.repository,
          library: widget.library,
          player: widget.player,
          downloads: widget.downloads,
        ),
      ),
    );
  }
}
