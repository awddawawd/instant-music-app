import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

/// A cached JSON entry with freshness metadata for Stale-While-Revalidate.
class CachedJsonEntry {
  const CachedJsonEntry({
    required this.key,
    required this.namespace,
    required this.payload,
    required this.fetchedAt,
    required this.expiresAt,
    this.etag,
  });

  final String key;
  final String namespace;
  final Map<String, dynamic> payload;
  final DateTime fetchedAt;
  final DateTime expiresAt;
  final String? etag;

  bool isFreshAt(DateTime now) => now.isBefore(expiresAt);
}

/// A cached binary entry (e.g. album artwork JPEG) with TTL metadata.
class CachedBlobEntry {
  const CachedBlobEntry({
    required this.key,
    required this.bytes,
    required this.fetchedAt,
    required this.expiresAt,
  });

  final String key;
  final Uint8List bytes;
  final DateTime fetchedAt;
  final DateTime expiresAt;

  bool isFreshAt(DateTime now) => now.isBefore(expiresAt);
}

/// Local-first reactive SQLite + L1 memory cache with TTL and bounded LRU eviction.
class LocalCacheStore {
  LocalCacheStore({
    required Database database,
    this.maxJsonEntries = 5000,
    this.maxBlobBytes = 100 * 1024 * 1024, // 100 MB default artwork cap
    DateTime Function()? clock,
  })  : _db = database,
        _clock = clock ?? DateTime.now;

  static const int _schemaVersion = 3;

  final Database _db;
  final int maxJsonEntries;
  final int maxBlobBytes;
  final DateTime Function() _clock;

  /// Underlying SQLite database handle (shared so optimistic library writes
  /// and outbox records commit in the same atomic transaction).
  Database get database => _db;

  // L1 hot in-memory caches for instant synchronous reads on repeat visits.
  final Map<String, CachedJsonEntry> _memJson = <String, CachedJsonEntry>{};
  final Map<String, CachedBlobEntry> _memBlob = <String, CachedBlobEntry>{};

  // Broadcast controllers keyed by cache key so UI streams update reactively.
  final Map<String, StreamController<CachedJsonEntry?>> _jsonControllers =
      <String, StreamController<CachedJsonEntry?>>{};
  final Map<String, StreamController<CachedBlobEntry?>> _blobControllers =
      <String, StreamController<CachedBlobEntry?>>{};

  static Future<void> _createV2LibraryTables(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS favorites (
        track_id INTEGER PRIMARY KEY,
        track_json TEXT NOT NULL,
        updated_at INTEGER NOT NULL
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS playlists (
        playlist_id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        updated_at INTEGER NOT NULL
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS playlist_tracks (
        playlist_id TEXT NOT NULL,
        track_id INTEGER NOT NULL,
        track_json TEXT NOT NULL,
        position INTEGER NOT NULL,
        added_at INTEGER NOT NULL,
        PRIMARY KEY (playlist_id, track_id)
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS mutation_outbox (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        dedupe_key TEXT NOT NULL UNIQUE,
        op_type TEXT NOT NULL,
        payload_json TEXT NOT NULL,
        rollback_json TEXT NOT NULL,
        attempts INTEGER NOT NULL DEFAULT 0,
        next_retry_at INTEGER NOT NULL,
        created_at INTEGER NOT NULL,
        last_error TEXT
      )
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_outbox_due ON mutation_outbox(next_retry_at ASC, id ASC)',
    );
  }

  static Future<void> _createV3DownloadTables(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS fake_downloads (
        track_id INTEGER PRIMARY KEY,
        track_json TEXT NOT NULL,
        size_bytes INTEGER NOT NULL,
        downloaded_at INTEGER NOT NULL
      )
    ''');
  }

  /// Opens (or creates) the SQLite database at [dbPath] or [inMemoryDatabasePath].
  static Future<LocalCacheStore> open({
    String? dbPath,
    int maxJsonEntries = 5000,
    int maxBlobBytes = 100 * 1024 * 1024,
    DateTime Function()? clock,
  }) async {
    final String resolvedPath =
        dbPath ?? p.join(await getDatabasesPath(), 'instant_music_cache.db');
    final Database db = await openDatabase(
      resolvedPath,
      version: _schemaVersion,
      onCreate: (Database db, int version) async {
        await db.execute('''
          CREATE TABLE json_cache (
            cache_key TEXT PRIMARY KEY,
            namespace TEXT NOT NULL,
            payload TEXT NOT NULL,
            etag TEXT,
            fetched_at INTEGER NOT NULL,
            expires_at INTEGER NOT NULL,
            last_accessed_at INTEGER NOT NULL,
            size_bytes INTEGER NOT NULL
          )
        ''');
        await db.execute(
          'CREATE INDEX idx_json_lru ON json_cache(last_accessed_at ASC)',
        );
        await db.execute(
          'CREATE INDEX idx_json_expires ON json_cache(namespace, expires_at ASC)',
        );

        await db.execute('''
          CREATE TABLE blob_cache (
            cache_key TEXT PRIMARY KEY,
            bytes BLOB NOT NULL,
            fetched_at INTEGER NOT NULL,
            expires_at INTEGER NOT NULL,
            last_accessed_at INTEGER NOT NULL,
            size_bytes INTEGER NOT NULL
          )
        ''');
        await db.execute(
          'CREATE INDEX idx_blob_lru ON blob_cache(last_accessed_at ASC)',
        );

        await _createV2LibraryTables(db);
        await _createV3DownloadTables(db);
      },
      onUpgrade: (Database db, int oldVersion, int newVersion) async {
        if (oldVersion < 2) {
          await _createV2LibraryTables(db);
        }
        if (oldVersion < 3) {
          await _createV3DownloadTables(db);
        }
      },
    );

    return LocalCacheStore(
      database: db,
      maxJsonEntries: maxJsonEntries,
      maxBlobBytes: maxBlobBytes,
      clock: clock,
    );
  }

  /// Instant synchronous L1 lookup (returns null if only in SQLite or absent).
  CachedJsonEntry? peekJson(String key) => _memJson[key];

  /// Instant synchronous L1 lookup for binary blobs.
  CachedBlobEntry? peekBlob(String key) => _memBlob[key];

  /// Reads from L1 memory first, then falls back to SQLite.
  Future<CachedJsonEntry?> getJson(String key) async {
    final CachedJsonEntry? mem = _memJson[key];
    if (mem != null) {
      unawaited(_touchJson(key));
      return mem;
    }
    if (_closed || !_db.isOpen) {
      return null;
    }

    final List<Map<String, Object?>> rows = await _db.query(
      'json_cache',
      where: 'cache_key = ?',
      whereArgs: <Object?>[key],
      limit: 1,
    );
    if (rows.isEmpty) {
      return null;
    }

    final Map<String, Object?> row = rows.first;
    final CachedJsonEntry entry = CachedJsonEntry(
      key: row['cache_key']! as String,
      namespace: row['namespace']! as String,
      payload: jsonDecode(row['payload']! as String) as Map<String, dynamic>,
      etag: row['etag'] as String?,
      fetchedAt:
          DateTime.fromMillisecondsSinceEpoch(row['fetched_at']! as int),
      expiresAt:
          DateTime.fromMillisecondsSinceEpoch(row['expires_at']! as int),
    );
    _putMemJson(entry);
    unawaited(_touchJson(key));
    return entry;
  }

  /// Writes a JSON entry to SQLite + L1 cache, notifies watchers, and enforces LRU cap.
  Future<void> putJson({
    required String key,
    required String namespace,
    required Map<String, dynamic> payload,
    required Duration ttl,
    String? etag,
  }) async {
    if (_closed || !_db.isOpen) {
      return;
    }
    final DateTime now = _clock();
    final DateTime expiresAt = now.add(ttl);
    final String encoded = jsonEncode(payload);
    final int nowMs = now.millisecondsSinceEpoch;

    await _db.insert(
      'json_cache',
      <String, Object?>{
        'cache_key': key,
        'namespace': namespace,
        'payload': encoded,
        'etag': etag,
        'fetched_at': nowMs,
        'expires_at': expiresAt.millisecondsSinceEpoch,
        'last_accessed_at': nowMs,
        'size_bytes': utf8.encode(encoded).length,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );

    final CachedJsonEntry entry = CachedJsonEntry(
      key: key,
      namespace: namespace,
      payload: payload,
      etag: etag,
      fetchedAt: now,
      expiresAt: expiresAt,
    );
    _putMemJson(entry);
    _jsonControllers[key]?.add(entry);
    await _evictJsonIfNeeded();
  }

  /// Extends TTL on a 304 Not Modified response without re-encoding payload.
  Future<void> renewJsonTtl(String key, Duration ttl) async {
    final DateTime now = _clock();
    final DateTime expiresAt = now.add(ttl);
    await _db.update(
      'json_cache',
      <String, Object?>{
        'fetched_at': now.millisecondsSinceEpoch,
        'expires_at': expiresAt.millisecondsSinceEpoch,
        'last_accessed_at': now.millisecondsSinceEpoch,
      },
      where: 'cache_key = ?',
      whereArgs: <Object?>[key],
    );
    final CachedJsonEntry? existing = _memJson[key];
    if (existing != null) {
      final CachedJsonEntry renewed = CachedJsonEntry(
        key: existing.key,
        namespace: existing.namespace,
        payload: existing.payload,
        etag: existing.etag,
        fetchedAt: now,
        expiresAt: expiresAt,
      );
      _putMemJson(renewed);
      _jsonControllers[key]?.add(renewed);
    }
  }

  /// Reactive stream for a JSON cache key: emits cached value immediately, then updates.
  Stream<CachedJsonEntry?> watchJson(String key) {
    final StreamController<CachedJsonEntry?> hub =
        _jsonControllers.putIfAbsent(
      key,
      () => StreamController<CachedJsonEntry?>.broadcast(),
    );

    return Stream<CachedJsonEntry?>.multi((controller) {
      StreamSubscription<CachedJsonEntry?>? sub;
      bool closed = false;

      // Subscribe first so we never miss a write racing with initial read.
      sub = hub.stream.listen(
        (entry) {
          if (!closed) {
            controller.add(entry);
          }
        },
        onError: controller.addError,
      );

      getJson(key).then((initial) {
        if (!closed) {
          controller.add(initial);
        }
      }).catchError((Object err, StackTrace st) {
        if (!closed) {
          controller.addError(err, st);
        }
      });

      controller.onCancel = () {
        closed = true;
        sub?.cancel();
      };
    });
  }

  /// Lists stale JSON cache keys (e.g., for gentle foreground P2 revalidation).
  Future<List<String>> listStaleKeys({
    required String namespace,
    int limit = 25,
  }) async {
    final int nowMs = _clock().millisecondsSinceEpoch;
    final List<Map<String, Object?>> rows = await _db.query(
      'json_cache',
      columns: <String>['cache_key'],
      where: 'namespace = ? AND expires_at <= ?',
      whereArgs: <Object?>[namespace, nowMs],
      orderBy: 'last_accessed_at DESC',
      limit: limit,
    );
    return rows.map((r) => r['cache_key']! as String).toList();
  }

  /// Reads a cached binary blob (cover image) from L1 or SQLite.
  Future<CachedBlobEntry?> getBlob(String key) async {
    final CachedBlobEntry? mem = _memBlob[key];
    if (mem != null) {
      unawaited(_touchBlob(key));
      return mem;
    }

    final List<Map<String, Object?>> rows = await _db.query(
      'blob_cache',
      where: 'cache_key = ?',
      whereArgs: <Object?>[key],
      limit: 1,
    );
    if (rows.isEmpty) {
      return null;
    }

    final Map<String, Object?> row = rows.first;
    final CachedBlobEntry entry = CachedBlobEntry(
      key: row['cache_key']! as String,
      bytes: row['bytes']! as Uint8List,
      fetchedAt:
          DateTime.fromMillisecondsSinceEpoch(row['fetched_at']! as int),
      expiresAt:
          DateTime.fromMillisecondsSinceEpoch(row['expires_at']! as int),
    );
    _putMemBlob(entry);
    unawaited(_touchBlob(key));
    return entry;
  }

  /// Writes a binary blob and evicts least-recently-used blobs if over [maxBlobBytes].
  Future<void> putBlob({
    required String key,
    required Uint8List bytes,
    required Duration ttl,
  }) async {
    final DateTime now = _clock();
    final DateTime expiresAt = now.add(ttl);
    final int nowMs = now.millisecondsSinceEpoch;

    await _db.insert(
      'blob_cache',
      <String, Object?>{
        'cache_key': key,
        'bytes': bytes,
        'fetched_at': nowMs,
        'expires_at': expiresAt.millisecondsSinceEpoch,
        'last_accessed_at': nowMs,
        'size_bytes': bytes.length,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );

    final CachedBlobEntry entry = CachedBlobEntry(
      key: key,
      bytes: bytes,
      fetchedAt: now,
      expiresAt: expiresAt,
    );
    _putMemBlob(entry);
    _blobControllers[key]?.add(entry);
    await _evictBlobsIfNeeded();
  }

  /// Reactive stream for a cached binary blob.
  Stream<CachedBlobEntry?> watchBlob(String key) {
    final StreamController<CachedBlobEntry?> hub =
        _blobControllers.putIfAbsent(
      key,
      () => StreamController<CachedBlobEntry?>.broadcast(),
    );

    return Stream<CachedBlobEntry?>.multi((controller) {
      StreamSubscription<CachedBlobEntry?>? sub;
      bool closed = false;

      sub = hub.stream.listen(
        (entry) {
          if (!closed) {
            controller.add(entry);
          }
        },
        onError: controller.addError,
      );

      getBlob(key).then((initial) {
        if (!closed) {
          controller.add(initial);
        }
      }).catchError((Object err, StackTrace st) {
        if (!closed) {
          controller.addError(err, st);
        }
      });

      controller.onCancel = () {
        closed = true;
        sub?.cancel();
      };
    });
  }

  Future<int> totalBlobBytes() async {
    final List<Map<String, Object?>> res = await _db.rawQuery(
      'SELECT COALESCE(SUM(size_bytes), 0) AS total FROM blob_cache',
    );
    return (res.first['total']! as num).toInt();
  }

  Future<int> jsonEntryCount() async {
    final List<Map<String, Object?>> res = await _db.rawQuery(
      'SELECT COUNT(*) AS cnt FROM json_cache',
    );
    return (res.first['cnt']! as num).toInt();
  }

  void _putMemJson(CachedJsonEntry entry) {
    _memJson.remove(entry.key);
    _memJson[entry.key] = entry;
    if (_memJson.length > 250) {
      _memJson.remove(_memJson.keys.first);
    }
  }

  void _putMemBlob(CachedBlobEntry entry) {
    _memBlob.remove(entry.key);
    _memBlob[entry.key] = entry;
    if (_memBlob.length > 80) {
      _memBlob.remove(_memBlob.keys.first);
    }
  }

  bool _closed = false;

  Future<void> _touchJson(String key) async {
    if (_closed || !_db.isOpen) {
      return;
    }
    try {
      await _db.update(
        'json_cache',
        <String, Object?>{'last_accessed_at': _clock().millisecondsSinceEpoch},
        where: 'cache_key = ?',
        whereArgs: <Object?>[key],
      );
    } catch (_) {
      // Ignore transient/close races on best-effort LRU timestamp updates.
    }
  }

  Future<void> _touchBlob(String key) async {
    if (_closed || !_db.isOpen) {
      return;
    }
    try {
      await _db.update(
        'blob_cache',
        <String, Object?>{'last_accessed_at': _clock().millisecondsSinceEpoch},
        where: 'cache_key = ?',
        whereArgs: <Object?>[key],
      );
    } catch (_) {
      // Ignore transient/close races on best-effort LRU timestamp updates.
    }
  }

  Future<void> _evictJsonIfNeeded() async {
    final int count = await jsonEntryCount();
    final int overflow = count - maxJsonEntries;
    if (overflow <= 0) {
      return;
    }
    final List<Map<String, Object?>> victims = await _db.query(
      'json_cache',
      columns: <String>['cache_key'],
      orderBy: 'last_accessed_at ASC',
      limit: overflow,
    );
    final Batch batch = _db.batch();
    for (final Map<String, Object?> row in victims) {
      final String k = row['cache_key']! as String;
      _memJson.remove(k);
      batch.delete('json_cache', where: 'cache_key = ?', whereArgs: <Object?>[k]);
    }
    await batch.commit(noResult: true);
  }

  Future<void> _evictBlobsIfNeeded() async {
    int currentBytes = await totalBlobBytes();
    if (currentBytes <= maxBlobBytes) {
      return;
    }
    final List<Map<String, Object?>> victims = await _db.query(
      'blob_cache',
      columns: <String>['cache_key', 'size_bytes'],
      orderBy: 'last_accessed_at ASC',
    );
    final Batch batch = _db.batch();
    for (final Map<String, Object?> row in victims) {
      if (currentBytes <= maxBlobBytes) {
        break;
      }
      final String k = row['cache_key']! as String;
      final int sz = (row['size_bytes']! as num).toInt();
      _memBlob.remove(k);
      batch.delete('blob_cache', where: 'cache_key = ?', whereArgs: <Object?>[k]);
      currentBytes -= sz;
    }
    await batch.commit(noResult: true);
  }

  Future<void> close() async {
    _closed = true;
    for (final StreamController<CachedJsonEntry?> c in _jsonControllers.values) {
      await c.close();
    }
    for (final StreamController<CachedBlobEntry?> c in _blobControllers.values) {
      await c.close();
    }
    await _db.close();
  }
}
