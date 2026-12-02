import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'core/cache/local_cache_store.dart';
import 'core/motion/motion_tokens.dart';
import 'core/network/deezer_public_client.dart';
import 'core/sync/library_outbox.dart';
import 'core/sync/sync_engine.dart';
import 'data/repositories/music_repository.dart';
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

  runApp(InstantMusicApp(repository: repository, library: library));
}

class InstantMusicApp extends StatefulWidget {
  const InstantMusicApp({
    super.key,
    required this.repository,
    required this.library,
  });

  final MusicRepository repository;
  final LibraryOutboxStore library;

  @override
  State<InstantMusicApp> createState() => _InstantMusicAppState();
}

class _InstantMusicAppState extends State<InstantMusicApp> {
  /// Starts with zero animations everywhere; flip to [MotionTokens.standard]
  /// later (or via the app bar button) without touching any screen/data code.
  MotionTokens _motionTokens = MotionTokens.instant;
  late final AppLifecycleListener _lifecycleListener;
  late final StreamSubscription<MutationRollbackEvent> _rollbackSub;
  final GlobalKey<ScaffoldMessengerState> _messengerKey =
      GlobalKey<ScaffoldMessengerState>();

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
    super.dispose();
  }

  void _toggleMotion() {
    setState(() {
      _motionTokens = _motionTokens.isInstant
          ? MotionTokens.standard
          : MotionTokens.instant;
    });
  }

  @override
  Widget build(BuildContext context) {
    return MotionScope(
      tokens: _motionTokens,
      child: MaterialApp(
        scaffoldMessengerKey: _messengerKey,
        title: 'Local-First Music',
        theme: ThemeData(
          useMaterial3: true,
          colorSchemeSeed: Colors.indigo,
          // Disable Material splash animations when running in instant mode.
          splashFactory: _motionTokens.isInstant
              ? NoSplash.splashFactory
              : InkSparkle.splashFactory,
        ),
        home: SearchScreen(
          repository: widget.repository,
          library: widget.library,
          onToggleMotion: _toggleMotion,
        ),
      ),
    );
  }
}
