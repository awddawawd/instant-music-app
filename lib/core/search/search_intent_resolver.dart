import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../../data/models/music_models.dart';

enum SearchEntityKind { artist, album, track }

/// A single statistically scored search candidate.
@immutable
class ResolvedEntity {
  const ResolvedEntity.artist(
    ArtistSummary this.artist, {
    required this.score,
  })  : kind = SearchEntityKind.artist,
        album = null,
        track = null;

  const ResolvedEntity.album(
    AlbumSummary this.album, {
    required this.score,
  })  : kind = SearchEntityKind.album,
        artist = null,
        track = null;

  const ResolvedEntity.track(
    TrackSummary this.track, {
    required this.score,
  })  : kind = SearchEntityKind.track,
        artist = null,
        album = null;

  final SearchEntityKind kind;
  final ArtistSummary? artist;
  final AlbumSummary? album;
  final TrackSummary? track;
  final double score;

  String get label {
    switch (kind) {
      case SearchEntityKind.artist:
        return artist!.name;
      case SearchEntityKind.album:
        return album!.title;
      case SearchEntityKind.track:
        return track!.title;
    }
  }

  String get subtitle {
    switch (kind) {
      case SearchEntityKind.artist:
        return 'Artist';
      case SearchEntityKind.album:
        return 'Album • ${album!.artistName}';
      case SearchEntityKind.track:
        return 'Track • ${track!.artistName}';
    }
  }

  String get uniqueKey {
    switch (kind) {
      case SearchEntityKind.artist:
        return 'artist:${artist!.artistId}';
      case SearchEntityKind.album:
        return 'album:${album!.albumId}';
      case SearchEntityKind.track:
        return 'track:${track!.trackId}';
    }
  }
}

/// Final statistical resolution: one direct destination + up to 3 alternates.
@immutable
class IntentResolution {
  const IntentResolution({
    required this.query,
    required this.primary,
    required this.confidence,
    required this.alternates,
  });

  final String query;
  final ResolvedEntity? primary;
  final double confidence;
  final List<ResolvedEntity> alternates;
}

/// Pure statistical search intent resolver.
///
/// Combines normalized text similarity, popularity priors (artist fan counts,
/// track Deezer rank, studio album vs. single record type), and cross-endpoint
/// statistical consensus (e.g., whether top tracks/albums are all by the same
/// artist) to navigate directly to the single entity the user most likely wants.
class SearchIntentResolver {
  const SearchIntentResolver();

  IntentResolution resolve({
    required String query,
    required List<ArtistSummary> artists,
    required List<AlbumSummary> albums,
    required List<TrackSummary> tracks,
  }) {
    final String q = normalize(query);
    if (q.isEmpty) {
      return IntentResolution(
        query: query,
        primary: null,
        confidence: 0,
        alternates: const <ResolvedEntity>[],
      );
    }

    // Lookup map of artist fan strength from returned artist candidates.
    final Map<int, double> artistFanStrength = <int, double>{
      for (final ArtistSummary a in artists)
        a.artistId: _fanPrior(a.fanCount),
    };

    // Exact-matching full studio albums (used to keep moderate title tracks
    // from hijacking an intentional studio album query like "Briques Rouges").
    final Set<int> exactFullAlbumIds = <int>{};
    for (final AlbumSummary al in albums) {
      final bool isFullAlbum =
          al.recordType == 'album' && al.trackCount >= 6;
      if (isFullAlbum &&
          textScore(q, al.title, secondaryArtist: al.artistName) >= 0.90) {
        exactFullAlbumIds.add(al.albumId);
      }
    }

    final List<ResolvedEntity> candidates = <ResolvedEntity>[];

    // 1. Score Artist candidates.
    for (final ArtistSummary a in artists) {
      final double text = textScore(q, a.name);
      final double fanPrior = _fanPrior(a.fanCount);

      final double trackOwnership = tracks.isEmpty
          ? 0.0
          : tracks.where((TrackSummary t) => t.artistId == a.artistId).length /
              tracks.length;
      final double albumOwnership = albums.isEmpty
          ? 0.0
          : albums.where((AlbumSummary al) => al.artistId == a.artistId).length /
              albums.length;

      double score = 0.50 * text +
          0.24 * fanPrior +
          0.22 * trackOwnership +
          0.12 * albumOwnership;

      // Penalize weak text matches so unrelated artists (e.g. Daft Punk for
      // "Random Access Memories") don't hijack album/track searches.
      if (text < 0.45) {
        score *= 0.35;
      }
      // Penalize obscure homonym artists with tiny fanbases and 0 track ownership
      // (e.g. a 794-fan artist named "Billie Jean").
      if (a.fanCount < 2000 && trackOwnership == 0.0) {
        score *= 0.55;
      }

      candidates.add(ResolvedEntity.artist(a, score: score));
    }

    // 2. Score Album candidates.
    for (int i = 0; i < albums.length; i++) {
      final AlbumSummary al = albums[i];
      final double text = textScore(
        q,
        al.title,
        secondaryArtist: al.artistName,
      );

      final double recordTypePrior;
      if (al.recordType == 'album' && al.trackCount >= 6) {
        recordTypePrior = 0.26;
      } else if (al.recordType == 'ep' || al.trackCount >= 4) {
        recordTypePrior = 0.16;
      } else {
        recordTypePrior = 0.02; // 1-2 track singles shouldn't outrank tracks
      }

      double artistStrength = artistFanStrength[al.artistId] ?? 0.35;
      if (!artistFanStrength.containsKey(al.artistId)) {
        final Iterable<TrackSummary> artistTracks =
            tracks.where((TrackSummary t) => t.artistId == al.artistId);
        if (artistTracks.isNotEmpty) {
          final int maxRank = artistTracks
              .map((TrackSummary t) => t.rank)
              .reduce(math.max);
          artistStrength = (maxRank / 1000000.0).clamp(0.25, 1.0);
        }
      }

      final String normAlbumTitle = baseTitle(al.title);
      final double albumTrackPresence = tracks.isEmpty
          ? 0.0
          : tracks
                  .where(
                    (TrackSummary t) =>
                        t.albumId == al.albumId ||
                        baseTitle(t.albumTitle) == normAlbumTitle,
                  )
                  .length /
              tracks.length;

      final double resultRankPrior = math.max(0.0, 0.06 - i * 0.015);

      double score = 0.48 * text +
          recordTypePrior +
          0.14 * artistStrength +
          0.10 * albumTrackPresence +
          resultRankPrior;

      if (text < 0.45) {
        score *= 0.35;
      }

      candidates.add(ResolvedEntity.album(al, score: score));
    }

    // 3. Score Track candidates.
    for (final TrackSummary t in tracks) {
      final double text = textScore(
        q,
        t.title,
        secondaryArtist: t.artistName,
      );
      final double rankPrior = (t.rank / 1000000.0).clamp(0.0, 1.0);

      final String normTrackTitle = baseTitle(t.title);
      final double titleDominance = tracks.isEmpty
          ? 0.0
          : tracks
                  .where((TrackSummary o) => baseTitle(o.title) == normTrackTitle)
                  .length /
              tracks.length;

      double score =
          0.48 * text + 0.34 * rankPrior + 0.10 * titleDominance;

      // If this track is the title track of an exact-matching studio album and
      // isn't an ultra-viral hit, prefer opening the full studio album.
      if (exactFullAlbumIds.contains(t.albumId) && t.rank < 750000) {
        score -= 0.08;
      }

      if (text < 0.45) {
        score *= 0.35;
      }

      candidates.add(ResolvedEntity.track(t, score: score));
    }

    if (candidates.isEmpty) {
      return IntentResolution(
        query: query,
        primary: null,
        confidence: 0,
        alternates: const <ResolvedEntity>[],
      );
    }

    candidates.sort((ResolvedEntity a, ResolvedEntity b) =>
        b.score.compareTo(a.score));

    // Deduplicate alternates by uniqueKey + collapse duplicate track remasters
    // of the same base title by the same artist.
    final List<ResolvedEntity> deduped = <ResolvedEntity>[];
    final Set<String> seenKeys = <String>{};
    for (final ResolvedEntity c in candidates) {
      final String semanticKey = c.kind == SearchEntityKind.track
          ? 'track:${c.track!.artistId}:${baseTitle(c.track!.title)}'
          : c.uniqueKey;
      if (seenKeys.add(semanticKey)) {
        deduped.add(c);
      }
    }

    final ResolvedEntity primary = deduped.first;
    final List<ResolvedEntity> alternates = deduped.skip(1).take(3).toList();

    // Softmax confidence over top candidates (temperature = 0.15).
    final List<ResolvedEntity> topForSoftmax = deduped.take(4).toList();
    final double maxScore = primary.score;
    final List<double> exps = topForSoftmax
        .map((ResolvedEntity e) => math.exp((e.score - maxScore) / 0.15))
        .toList();
    final double sumExp = exps.fold<double>(0.0, (double a, double b) => a + b);
    final double confidence = sumExp > 0 ? exps.first / sumExp : 1.0;

    return IntentResolution(
      query: query,
      primary: primary,
      confidence: confidence,
      alternates: alternates,
    );
  }

  static double _fanPrior(int nbFan) {
    if (nbFan <= 0) {
      return 0.0;
    }
    return (math.log(nbFan + 1) / math.ln10 / 7.0).clamp(0.0, 1.0);
  }

  /// Normalizes strings (lowercase, fold common diacritics, strip punctuation).
  static String normalize(String input) {
    const Map<String, String> fold = <String, String>{
      'à': 'a', 'á': 'a', 'â': 'a', 'ã': 'a', 'ä': 'a', 'å': 'a',
      'ç': 'c',
      'è': 'e', 'é': 'e', 'ê': 'e', 'ë': 'e',
      'ì': 'i', 'í': 'i', 'î': 'i', 'ï': 'i',
      'ñ': 'n',
      'ò': 'o', 'ó': 'o', 'ô': 'o', 'õ': 'o', 'ö': 'o',
      'ù': 'u', 'ú': 'u', 'û': 'u', 'ü': 'u',
      'ý': 'y', 'ÿ': 'y',
      'œ': 'oe', 'æ': 'ae',
    };
    final StringBuffer sb = StringBuffer();
    for (final int rune in input.toLowerCase().runes) {
      final String ch = String.fromCharCode(rune);
      final String mapped = fold[ch] ?? ch;
      if (RegExp(r'[a-z0-9]').hasMatch(mapped)) {
        sb.write(mapped);
      } else {
        sb.write(' ');
      }
    }
    return sb.toString().trim().replaceAll(RegExp(r'\s+'), ' ');
  }

  /// Strips trailing parenthetical/bracketed qualifiers like "(Radio Edit)".
  static String baseTitle(String input) {
    final String stripped = input.replaceAll(
      RegExp(r'\s*[\(\[][^\)\]]*[\)\]]'),
      '',
    );
    return normalize(stripped);
  }

  /// Computes normalized text similarity in [0, 1].
  static double textScore(
    String normalizedQuery,
    String candidatePrimary, {
    String? secondaryArtist,
  }) {
    final String pNorm = normalize(candidatePrimary);
    final String pBase = baseTitle(candidatePrimary);
    if (pNorm.isEmpty) {
      return 0.0;
    }
    if (pNorm == normalizedQuery) {
      return 1.0;
    }
    if (pBase == normalizedQuery) {
      return 0.95;
    }

    if (secondaryArtist != null && secondaryArtist.isNotEmpty) {
      final String aNorm = normalize(secondaryArtist);
      if ('$aNorm $pNorm' == normalizedQuery ||
          '$pNorm $aNorm' == normalizedQuery ||
          '$aNorm $pBase' == normalizedQuery ||
          '$pBase $aNorm' == normalizedQuery) {
        return 0.97;
      }
    }

    if (normalizedQuery.length >= 3 && pNorm.startsWith(normalizedQuery)) {
      return 0.78;
    }

    final Set<String> qTokens = normalizedQuery.split(' ').toSet();
    final Set<String> pTokens = pBase.split(' ').where((s) => s.isNotEmpty).toSet();
    final Set<String> combinedTokens = <String>{
      ...pTokens,
      if (secondaryArtist != null)
        ...normalize(secondaryArtist).split(' ').where((s) => s.isNotEmpty),
    };

    if (qTokens.isEmpty) {
      return 0.0;
    }
    final int matchedPrimary = qTokens.intersection(pTokens).length;
    final int matchedCombined = qTokens.intersection(combinedTokens).length;

    if (matchedPrimary == qTokens.length && pTokens.isNotEmpty) {
      final double coverage = qTokens.length / pTokens.length;
      return 0.68 + 0.20 * coverage;
    }
    if (matchedCombined == qTokens.length && matchedPrimary > 0) {
      final double coverage = qTokens.length / combinedTokens.length;
      return 0.65 + 0.25 * coverage;
    }

    final int union = qTokens.union(pTokens).length;
    return union == 0 ? 0.0 : (matchedPrimary / union) * 0.55;
  }
}
