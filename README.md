# Instant Music App (Local-First Flutter Starter)

A cross-platform (iOS + Android) Flutter starter designed for **zero loading spinners** and **zero animations today, drop-in animations later**—using only official public metadata APIs (`api.deezer.com`) and public cover art.

## Architecture

- **`lib/core/cache/local_cache_store.dart`** — Reactive SQLite + L1 in-memory cache with per-namespace TTLs, ETag renewal, and bounded LRU eviction (default 5,000 JSON entries, 100 MB cover art cap).
- **`lib/core/sync/sync_engine.dart`** — Priority background worker pool (`P0` critical cold miss, `P1` touch-down/viewport prefetch, `P2` foreground stale refresh) with single-flight request deduplication, priority promotion, concurrency cap, and `TokenBucketRateLimiter`.
- **`lib/core/sync/library_outbox.dart`** — Optimistic UI Favorites & Playlists store backed by an atomic SQLite `mutation_outbox` queue with opposite-op coalescing, exponential-backoff retry, and automatic rollback on permanent server rejection.
- **`lib/core/motion/`** — Centralized `MotionTokens` defaulting to `MotionTokens.instant` (`Duration.zero`, zero tickers, pass-through `MotionPresence` / `MotionHero` / `InstantOrAnimatedRoute`). Flip `_motionTokens` in `lib/main.dart` to `MotionTokens.standard` later to enable transitions app-wide without refactoring screens or data code.
- **`lib/data/repositories/music_repository.dart`** — Local-first Stale-While-Revalidate (SWR) layer: UI streams read exclusively from SQLite; background sync patches updates silently.
- **`lib/ui/`** — `TouchPrefetchTile` (`onPointerDown` prefetching), scroll-velocity-aware lookahead, instant partial-data handoff into `TrackDetailScreen`, and `LibraryScreen` with live outbox status.

## Commands

```bash
flutter analyze
flutter test
flutter run
```
