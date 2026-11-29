import 'dart:convert';

import 'package:http/http.dart' as http;

/// Thin TheGamesDB API v1 client (ADR 0006). Project API key required.
class TheGamesDbClient {
  TheGamesDbClient({
    required this.apiKey,
    http.Client? httpClient,
    this.baseUri = 'https://api.thegamesdb.net/v1',
  }) : _http = httpClient ?? http.Client();

  final String apiKey;
  final String baseUri;
  final http.Client _http;

  Future<List<TgdbGame>> searchGames(String name, {int? platformId}) async {
    final params = <String, String>{
      'apikey': apiKey,
      'name': name,
      'fields': 'players,publishers,genres,overview',
    };
    if (platformId != null) params['filter[platform]'] = '$platformId';
    final uri = Uri.parse('$baseUri/Games/ByGameName').replace(queryParameters: params);
    final res = await _http.get(uri);
    _ensureOk(res);
    final data = jsonDecode(res.body) as Map<String, dynamic>;
    final games = data['data']?['games'] as List<dynamic>? ?? const [];
    return games
        .map((e) => TgdbGame.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<Map<String, String>> boxartUrls(Iterable<int> gameIds) async {
    final params = {
      'apikey': apiKey,
      'games_id': gameIds.map((e) => '$e').join(','),
      'filter[type]': 'boxart',
    };
    final uri =
        Uri.parse('$baseUri/Games/Images').replace(queryParameters: params);
    final res = await _http.get(uri);
    _ensureOk(res);
    final body = jsonDecode(res.body) as Map<String, dynamic>;
    final base = body['data']?['base_url']?['medium'] as String? ??
        body['data']?['base_url']?['original'] as String? ??
        '';
    final images = body['data']?['images'] as Map<String, dynamic>? ?? {};
    final out = <String, String>{};
    for (final entry in images.entries) {
      final list = entry.value as List<dynamic>? ?? const [];
      if (list.isEmpty) continue;
      final first = list.first as Map<String, dynamic>;
      final file = first['filename'] as String? ?? '';
      if (file.isNotEmpty) out[entry.key] = '$base$file';
    }
    return out;
  }

  void _ensureOk(http.Response res) {
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw TheGamesDbException(res.statusCode, res.body);
    }
  }

  void close() => _http.close();
}

class TheGamesDbException implements Exception {
  TheGamesDbException(this.statusCode, this.body);
  final int statusCode;
  final String body;
  @override
  String toString() => 'TheGamesDbException($statusCode)';
}

class TgdbGame {
  TgdbGame({required this.id, required this.gameTitle, this.overview});
  final int id;
  final String gameTitle;
  final String? overview;
  factory TgdbGame.fromJson(Map<String, dynamic> j) => TgdbGame(
        id: j['id'] as int,
        gameTitle: j['game_title'] as String? ?? '',
        overview: j['overview'] as String?,
      );
}
