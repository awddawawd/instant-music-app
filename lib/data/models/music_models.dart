import 'package:flutter/foundation.dart';

/// Lightweight track summary available immediately from search results.
/// Passed directly to detail screens for instant zero-spinner partial rendering.
@immutable
class TrackSummary {
  const TrackSummary({
    required this.trackId,
    required this.title,
    required this.artistName,
    required this.albumId,
    required this.albumTitle,
    required this.durationSeconds,
    required this.coverMediumUrl,
    required this.coverXlUrl,
  });

  final int trackId;
  final String title;
  final String artistName;
  final int albumId;
  final String albumTitle;
  final int durationSeconds;
  final String coverMediumUrl;
  final String coverXlUrl;

  factory TrackSummary.fromApiJson(Map<String, dynamic> json) {
    final Map<String, dynamic> artist =
        (json['artist'] as Map<String, dynamic>?) ?? const <String, dynamic>{};
    final Map<String, dynamic> album =
        (json['album'] as Map<String, dynamic>?) ?? const <String, dynamic>{};

    return TrackSummary(
      trackId: (json['id'] as num).toInt(),
      title: (json['title'] as String?) ?? '',
      artistName: (artist['name'] as String?) ?? '',
      albumId: (album['id'] as num?)?.toInt() ?? 0,
      albumTitle: (album['title'] as String?) ?? '',
      durationSeconds: (json['duration'] as num?)?.toInt() ?? 0,
      coverMediumUrl: (album['cover_medium'] as String?) ?? '',
      coverXlUrl: (album['cover_xl'] as String?) ??
          (album['cover_big'] as String?) ??
          (album['cover_medium'] as String?) ??
          '',
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'trackId': trackId,
        'title': title,
        'artistName': artistName,
        'albumId': albumId,
        'albumTitle': albumTitle,
        'durationSeconds': durationSeconds,
        'coverMediumUrl': coverMediumUrl,
        'coverXlUrl': coverXlUrl,
      };

  factory TrackSummary.fromStorageJson(Map<String, dynamic> json) {
    return TrackSummary(
      trackId: (json['trackId'] as num).toInt(),
      title: (json['title'] as String?) ?? '',
      artistName: (json['artistName'] as String?) ?? '',
      albumId: (json['albumId'] as num?)?.toInt() ?? 0,
      albumTitle: (json['albumTitle'] as String?) ?? '',
      durationSeconds: (json['durationSeconds'] as num?)?.toInt() ?? 0,
      coverMediumUrl: (json['coverMediumUrl'] as String?) ?? '',
      coverXlUrl: (json['coverXlUrl'] as String?) ?? '',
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

/// Full public metadata for a track (note: excludes ephemeral signed stream URLs).
@immutable
class TrackDetail {
  const TrackDetail({
    required this.trackId,
    required this.title,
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

/// Public album metadata deduplicated by [albumId].
@immutable
class AlbumDetail {
  const AlbumDetail({
    required this.albumId,
    required this.title,
    required this.artistName,
    required this.releaseDate,
    required this.label,
    required this.trackCount,
    required this.coverXlUrl,
  });

  final int albumId;
  final String title;
  final String artistName;
  final String releaseDate;
  final String label;
  final int trackCount;
  final String coverXlUrl;

  factory AlbumDetail.fromApiJson(Map<String, dynamic> json) {
    final Map<String, dynamic> artist =
        (json['artist'] as Map<String, dynamic>?) ?? const <String, dynamic>{};
    return AlbumDetail(
      albumId: (json['id'] as num).toInt(),
      title: (json['title'] as String?) ?? '',
      artistName: (artist['name'] as String?) ?? '',
      releaseDate: (json['release_date'] as String?) ?? '',
      label: (json['label'] as String?) ?? '',
      trackCount: (json['nb_tracks'] as num?)?.toInt() ?? 0,
      coverXlUrl: (json['cover_xl'] as String?) ??
          (json['cover_big'] as String?) ??
          '',
    );
  }
}
