import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

/// Result of a conditional HTTP GET (supports 304 Not Modified via ETag).
class ConditionalJsonResponse {
  const ConditionalJsonResponse({
    required this.notModified,
    this.json,
    this.etag,
  });

  final bool notModified;
  final Map<String, dynamic>? json;
  final String? etag;
}

/// Persistent keep-alive HTTP client for Deezer's official public metadata API
/// (https://api.deezer.com) and public artwork CDN only.
class DeezerPublicClient {
  DeezerPublicClient({
    http.Client? httpClient,
    this.timeout = const Duration(seconds: 10),
  }) : _client = httpClient ?? http.Client();

  final http.Client _client;
  final Duration timeout;

  Future<ConditionalJsonResponse> searchTracks(
    String query, {
    int limit = 8,
    String? etag,
  }) {
    final Uri uri = Uri.https(
      'api.deezer.com',
      '/search/track',
      <String, String>{'q': query, 'limit': '$limit'},
    );
    return _getJson(uri, etag: etag);
  }

  Future<ConditionalJsonResponse> searchArtists(
    String query, {
    int limit = 5,
    String? etag,
  }) {
    final Uri uri = Uri.https(
      'api.deezer.com',
      '/search/artist',
      <String, String>{'q': query, 'limit': '$limit'},
    );
    return _getJson(uri, etag: etag);
  }

  Future<ConditionalJsonResponse> searchAlbums(
    String query, {
    int limit = 5,
    String? etag,
  }) {
    final Uri uri = Uri.https(
      'api.deezer.com',
      '/search/album',
      <String, String>{'q': query, 'limit': '$limit'},
    );
    return _getJson(uri, etag: etag);
  }

  Future<ConditionalJsonResponse> fetchTrack(
    int trackId, {
    String? etag,
  }) {
    final Uri uri = Uri.https('api.deezer.com', '/track/$trackId');
    return _getJson(uri, etag: etag);
  }

  Future<ConditionalJsonResponse> fetchAlbum(
    int albumId, {
    String? etag,
  }) {
    final Uri uri = Uri.https('api.deezer.com', '/album/$albumId');
    return _getJson(uri, etag: etag);
  }

  Future<ConditionalJsonResponse> fetchArtist(
    int artistId, {
    String? etag,
  }) {
    final Uri uri = Uri.https('api.deezer.com', '/artist/$artistId');
    return _getJson(uri, etag: etag);
  }

  Future<ConditionalJsonResponse> fetchArtistTopTracks(
    int artistId, {
    int limit = 10,
    String? etag,
  }) {
    final Uri uri = Uri.https(
      'api.deezer.com',
      '/artist/$artistId/top',
      <String, String>{'limit': '$limit'},
    );
    return _getJson(uri, etag: etag);
  }

  Future<ConditionalJsonResponse> fetchArtistAlbums(
    int artistId, {
    int limit = 25,
    String? etag,
  }) {
    final Uri uri = Uri.https(
      'api.deezer.com',
      '/artist/$artistId/albums',
      <String, String>{'limit': '$limit'},
    );
    return _getJson(uri, etag: etag);
  }

  Future<Uint8List> fetchCoverBytes(String coverUrl) async {
    final Uri uri = Uri.parse(coverUrl);
    final http.Response resp = await _client.get(uri).timeout(timeout);
    if (resp.statusCode != 200) {
      throw http.ClientException(
        'Artwork fetch failed with HTTP ${resp.statusCode}',
        uri,
      );
    }
    return resp.bodyBytes;
  }

  Future<ConditionalJsonResponse> _getJson(Uri uri, {String? etag}) async {
    final Map<String, String> headers = <String, String>{
      'Accept': 'application/json',
      if (etag != null && etag.isNotEmpty) 'If-None-Match': etag,
    };
    final http.Response resp =
        await _client.get(uri, headers: headers).timeout(timeout);

    if (resp.statusCode == 304) {
      return ConditionalJsonResponse(
        notModified: true,
        etag: resp.headers['etag'] ?? etag,
      );
    }
    if (resp.statusCode != 200) {
      throw http.ClientException(
        'Public API failed with HTTP ${resp.statusCode}',
        uri,
      );
    }
    final Object? decoded = jsonDecode(resp.body);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Expected JSON object from Deezer API');
    }
    return ConditionalJsonResponse(
      notModified: false,
      json: decoded,
      etag: resp.headers['etag'],
    );
  }

  void close() => _client.close();
}
