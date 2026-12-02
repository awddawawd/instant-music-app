import 'package:flutter/foundation.dart';

/// Public artist summary returned by `/search/artist` and `/artist/{id}`.
@immutable
class ArtistSummary {
  const ArtistSummary({
    required this.artistId,
    required this.name,
    required this.fanCount,
    required this.albumCount,
    required this.pictureMediumUrl,
    required this.pictureXlUrl,
  });

  final int artistId;
  final String name;
  final int fanCount;
  final int albumCount;
  final String pictureMediumUrl;
  final String pictureXlUrl;

  factory ArtistSummary.fromApiJson(Map<String, dynamic> json) {
    return ArtistSummary(
      artistId: (json['id'] as num).toInt(),
      name: (json['name'] as String?) ?? '',
      fanCount: (json['nb_fan'] as num?)?.toInt() ?? 0,
      albumCount: (json['nb_album'] as num?)?.toInt() ?? 0,
      pictureMediumUrl: (json['picture_medium'] as String?) ?? '',
      pictureXlUrl: (json['picture_xl'] as String?) ??
          (json['picture_big'] as String?) ??
          (json['picture_medium'] as String?) ??
          '',
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': artistId,
        'name': name,
        'nb_fan': fanCount,
        'nb_album': albumCount,
        'picture_medium': pictureMediumUrl,
        'picture_xl': pictureXlUrl,
      };
}

/// Public album summary returned by `/search/album` and `/artist/{id}/albums`.
@immutable
class AlbumSummary {
  const AlbumSummary({
    required this.albumId,
    required this.title,
    required this.artistId,
    required this.artistName,
    required this.trackCount,
    required this.recordType,
    required this.releaseDate,
    required this.coverMediumUrl,
    required this.coverXlUrl,
  });

  final int albumId;
  final String title;
  final int artistId;
  final String artistName;
  final int trackCount;
  final String recordType;
  final String releaseDate;
  final String coverMediumUrl;
  final String coverXlUrl;

  factory AlbumSummary.fromApiJson(
    Map<String, dynamic> json, {
    int fallbackArtistId = 0,
    String fallbackArtistName = '',
  }) {
    final Map<String, dynamic> artist =
        (json['artist'] as Map<String, dynamic>?) ?? const <String, dynamic>{};
    return AlbumSummary(
      albumId: (json['id'] as num).toInt(),
      title: (json['title'] as String?) ?? '',
      artistId: (artist['id'] as num?)?.toInt() ?? fallbackArtistId,
      artistName: (artist['name'] as String?) ?? fallbackArtistName,
      trackCount: (json['nb_tracks'] as num?)?.toInt() ?? 0,
      recordType: ((json['record_type'] as String?) ?? 'album').toLowerCase(),
      releaseDate: (json['release_date'] as String?) ?? '',
      coverMediumUrl: (json['cover_medium'] as String?) ?? '',
      coverXlUrl: (json['cover_xl'] as String?) ??
          (json['cover_big'] as String?) ??
          (json['cover_medium'] as String?) ??
          '',
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': albumId,
        'title': title,
        'artist': <String, dynamic>{'id': artistId, 'name': artistName},
        'nb_tracks': trackCount,
        'record_type': recordType,
        'release_date': releaseDate,
        'cover_medium': coverMediumUrl,
        'cover_xl': coverXlUrl,
      };
}

/// Lightweight track summary available immediately from search/album/top lists.
/// Passed directly to detail screens for instant zero-spinner partial rendering.
@immutable
class TrackSummary {
  const TrackSummary({
    required this.trackId,
    required this.title,
    required this.artistId,
    required this.artistName,
    required this.albumId,
    required this.albumTitle,
    required this.durationSeconds,
    required this.coverMediumUrl,
    required this.coverXlUrl,
    this.rank = 0,
  });

  final int trackId;
  final String title;
  final int artistId;
  final String artistName;
  final int albumId;
  final String albumTitle;
  final int durationSeconds;
  final String coverMediumUrl;
  final String coverXlUrl;
  final int rank;

  factory TrackSummary.fromApiJson(
    Map<String, dynamic> json, {
    int fallbackAlbumId = 0,
    String fallbackAlbumTitle = '',
    String fallbackCoverMedium = '',
    String fallbackCoverXl = '',
  }) {
    final Map<String, dynamic> artist =
        (json['artist'] as Map<String, dynamic>?) ?? const <String, dynamic>{};
    final Map<String, dynamic> album =
        (json['album'] as Map<String, dynamic>?) ?? const <String, dynamic>{};

    return TrackSummary(
      trackId: (json['id'] as num).toInt(),
      title: (json['title'] as String?) ?? '',
      artistId: (artist['id'] as num?)?.toInt() ?? 0,
      artistName: (artist['name'] as String?) ?? '',
      albumId: (album['id'] as num?)?.toInt() ?? fallbackAlbumId,
      albumTitle: (album['title'] as String?) ?? fallbackAlbumTitle,
      durationSeconds: (json['duration'] as num?)?.toInt() ?? 0,
      coverMediumUrl:
          (album['cover_medium'] as String?) ?? fallbackCoverMedium,
      coverXlUrl: (album['cover_xl'] as String?) ??
          (album['cover_big'] as String?) ??
          (album['cover_medium'] as String?) ??
          fallbackCoverXl,
      rank: (json['rank'] as num?)?.toInt() ?? 0,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'trackId': trackId,
        'title': title,
        'artistId': artistId,
        'artistName': artistName,
        'albumId': albumId,
        'albumTitle': albumTitle,
        'durationSeconds': durationSeconds,
        'coverMediumUrl': coverMediumUrl,
        'coverXlUrl': coverXlUrl,
        'rank': rank,
      };

  factory TrackSummary.fromStorageJson(Map<String, dynamic> json) {
    return TrackSummary(
      trackId: (json['trackId'] as num).toInt(),
      title: (json['title'] as String?) ?? '',
      artistId: (json['artistId'] as num?)?.toInt() ?? 0,
      artistName: (json['artistName'] as String?) ?? '',
      albumId: (json['albumId'] as num?)?.toInt() ?? 0,
      albumTitle: (json['albumTitle'] as String?) ?? '',
      durationSeconds: (json['durationSeconds'] as num?)?.toInt() ?? 0,
      coverMediumUrl: (json['coverMediumUrl'] as String?) ?? '',
      coverXlUrl: (json['coverXlUrl'] as String?) ?? '',
      rank: (json['rank'] as num?)?.toInt() ?? 0,
    );
  }

  String get formattedDuration {
    final int m = durationSeconds ~/ 60;
    final int s = durationSeconds % 60;
    return '$m:${s.toString().padLeft(2, '0')}';
  }
}

/// Lightweight local-first user playlist model.
@immutable
class UserPlaylist {
  const UserPlaylist({
    required this.playlistId,
    required this.name,
    required this.trackCount,
    required this.updatedAt,
  });

  final String playlistId;
  final String name;
  final int trackCount;
  final DateTime updatedAt;
}

/// Full public metadata for a track (excludes ephemeral signed stream URLs).
@immutable
class TrackDetail {
  const TrackDetail({
    required this.trackId,
    required this.title,
    required this.artistId,
    required this.artistName,
    required this.albumId,
    required this.albumTitle,
    required this.durationSeconds,
    required this.trackPosition,
    required this.diskNumber,
    required this.releaseDate,
    required this.bpm,
    required this.explicitLyrics,
    required this.isrc,
  });

  final int trackId;
  final String title;
  final int artistId;
  final String artistName;
  final int albumId;
  final String albumTitle;
  final int durationSeconds;
  final int trackPosition;
  final int diskNumber;
  final String releaseDate;
  final double bpm;
  final bool explicitLyrics;
  final String isrc;

  factory TrackDetail.fromApiJson(Map<String, dynamic> json) {
    final Map<String, dynamic> artist =
        (json['artist'] as Map<String, dynamic>?) ?? const <String, dynamic>{};
    final Map<String, dynamic> album =
        (json['album'] as Map<String, dynamic>?) ?? const <String, dynamic>{};

    return TrackDetail(
      trackId: (json['id'] as num).toInt(),
      title: (json['title'] as String?) ?? '',
      artistId: (artist['id'] as num?)?.toInt() ?? 0,
      artistName: (artist['name'] as String?) ?? '',
      albumId: (album['id'] as num?)?.toInt() ?? 0,
      albumTitle: (album['title'] as String?) ?? '',
      durationSeconds: (json['duration'] as num?)?.toInt() ?? 0,
      trackPosition: (json['track_position'] as num?)?.toInt() ?? 0,
      diskNumber: (json['disk_number'] as num?)?.toInt() ?? 1,
      releaseDate: (json['release_date'] as String?) ?? '',
      bpm: (json['bpm'] as num?)?.toDouble() ?? 0.0,
      explicitLyrics: (json['explicit_lyrics'] as bool?) ?? false,
      isrc: (json['isrc'] as String?) ?? '',
    );
  }
}

/// Public album metadata including its full tracklist from `/album/{id}`.
@immutable
class AlbumDetail {
  const AlbumDetail({
    required this.albumId,
    required this.title,
    required this.artistId,
    required this.artistName,
    required this.releaseDate,
    required this.label,
    required this.trackCount,
    required this.coverMediumUrl,
    required this.coverXlUrl,
    required this.tracks,
  });

  final int albumId;
  final String title;
  final int artistId;
  final String artistName;
  final String releaseDate;
  final String label;
  final int trackCount;
  final String coverMediumUrl;
  final String coverXlUrl;
  final List<TrackSummary> tracks;

  factory AlbumDetail.fromApiJson(Map<String, dynamic> json) {
    final Map<String, dynamic> artist =
        (json['artist'] as Map<String, dynamic>?) ?? const <String, dynamic>{};
    final int albumId = (json['id'] as num).toInt();
    final String title = (json['title'] as String?) ?? '';
    final String coverMed = (json['cover_medium'] as String?) ?? '';
    final String coverXl = (json['cover_xl'] as String?) ??
        (json['cover_big'] as String?) ??
        coverMed;

    final Map<String, dynamic> tracksObj =
        (json['tracks'] as Map<String, dynamic>?) ?? const <String, dynamic>{};
    final List<dynamic> rawTracks =
        (tracksObj['data'] as List<dynamic>?) ?? const <dynamic>[];

    final List<TrackSummary> parsedTracks = rawTracks
        .whereType<Map<String, dynamic>>()
        .map(
          (Map<String, dynamic> t) => TrackSummary.fromApiJson(
            t,
            fallbackAlbumId: albumId,
            fallbackAlbumTitle: title,
            fallbackCoverMedium: coverMed,
            fallbackCoverXl: coverXl,
          ),
        )
        .toList();

    return AlbumDetail(
      albumId: albumId,
      title: title,
      artistId: (artist['id'] as num?)?.toInt() ?? 0,
      artistName: (artist['name'] as String?) ?? '',
      releaseDate: (json['release_date'] as String?) ?? '',
      label: (json['label'] as String?) ?? '',
      trackCount: (json['nb_tracks'] as num?)?.toInt() ?? parsedTracks.length,
      coverMediumUrl: coverMed,
      coverXlUrl: coverXl,
      tracks: parsedTracks,
    );
  }
}
