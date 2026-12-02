# Instant Music App (Local-First Flutter Starter)

A cross-platform (iOS + Android) Flutter starter designed for **zero loading spinners** and **zero animations today, drop-in animations later**—using only official public metadata APIs (`api.deezer.com`) and public cover art.

## Architecture

- **`lib/core/cache/local_cache_store.dart`** — Reactive SQLite + L1 in-memory cache with per-namespace TTLs, ETag renewal, and bounded LRU eviction (default 5,000 JSON entries, 100 MB cover art cap).
- **`lib/core/search/search_intent_resolver.dart`** — Statistical intent resolver combining normalized text similarity, popularity priors (fan counts, track rank, studio album vs. single), and cross-endpoint ownership consensus so searching an artist opens the Artist page directly, an album opens the Album page, and a track opens the Track page.
- **`lib/core/sync/sync_engine.dart`** — Priority background worker pool (`P0` critical cold miss, `P1` touch-down/viewport prefetch, `P2` foreground stale refresh) with single-flight request deduplication, priority promotion, concurrency cap, and `TokenBucketRateLimiter`.
- **`lib/core/sync/library_outbox.dart`** — Optimistic UI Favorites & Playlists store backed by an atomic SQLite `mutation_outbox` queue with opposite-op coalescing, exponential-backoff retry, and automatic rollback on permanent server rejection.
- **`lib/core/player/`** — Spotify-style `PlaybackController` (context playback, Up Next queue with reorder/jump/play-next, shuffle/repeat/seek) powered by `just_audio` for official public 30s previews with seamless offline simulated fallback.
- **`lib/core/downloads/fake_download_manager.dart`** — Simulated offline download system persisted in SQLite (`fake_downloads`) with realistic queued/progress states and concurrency cap (metadata-only, no copyrighted audio saved to disk).
- **`lib/core/motion/`** — Centralized `MotionTokens` defaulting to `MotionTokens.instant` (`Duration.zero`, zero tickers, pass-through `MotionPresence` / `MotionHero` / `InstantOrAnimatedRoute`). Flip `_motionTokens` in `lib/main.dart` to `MotionTokens.standard` later to enable transitions app-wide without refactoring screens or data code.
- **`lib/data/repositories/music_repository.dart`** — Local-first Stale-While-Revalidate (SWR) layer with parallel 3-endpoint statistical intent caching (`resolveSearchIntent`) and auto-prefetching.
- **`lib/ui/`** — Minimalist zero-chrome omni-search home routing straight to `ArtistScreen`, `AlbumScreen`, or `TrackDetailScreen`, persistent bottom `MiniPlayerBar`, full-screen `NowPlayingScreen`, interactive `QueueSheet`, and `LibraryScreen` (Favorites / Playlists / Downloads).

## Commands

```bash
flutter analyze
flutter test
flutter run
```
