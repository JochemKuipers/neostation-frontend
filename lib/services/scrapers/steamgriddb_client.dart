import 'dart:convert';

import 'package:http/http.dart' as http;

/// Thin SteamGridDB API v2 client (ADR 0006). Key from settings / project.
class SteamGridDbClient {
  SteamGridDbClient({
    required this.apiKey,
    http.Client? httpClient,
    this.baseUri = 'https://www.steamgriddb.com/api/v2',
  }) : _http = httpClient ?? http.Client();

  final String apiKey;
  final String baseUri;
  final http.Client _http;

  Map<String, String> get _headers => {
        'Authorization': 'Bearer $apiKey',
        'Accept': 'application/json',
      };

  Future<List<SgdbGame>> searchGames(String term) async {
    final uri = Uri.parse('$baseUri/search/autocomplete/${Uri.encodeComponent(term)}');
    final res = await _http.get(uri, headers: _headers);
    _ensureOk(res);
    final data = jsonDecode(res.body) as Map<String, dynamic>;
    final list = (data['data'] as List<dynamic>? ?? const []);
    return list
        .map((e) => SgdbGame.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<List<SgdbGrid>> gridsForGame(int gameId) async {
    final uri = Uri.parse('$baseUri/grids/game/$gameId');
    final res = await _http.get(uri, headers: _headers);
    _ensureOk(res);
    final data = jsonDecode(res.body) as Map<String, dynamic>;
    final list = (data['data'] as List<dynamic>? ?? const []);
    return list
        .map((e) => SgdbGrid.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  void _ensureOk(http.Response res) {
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw SteamGridDbException(res.statusCode, res.body);
    }
  }

  void close() => _http.close();
}

class SteamGridDbException implements Exception {
  SteamGridDbException(this.statusCode, this.body);
  final int statusCode;
  final String body;
  @override
  String toString() => 'SteamGridDbException($statusCode)';
}

class SgdbGame {
  SgdbGame({required this.id, required this.name});
  final int id;
  final String name;
  factory SgdbGame.fromJson(Map<String, dynamic> j) => SgdbGame(
        id: j['id'] as int,
        name: j['name'] as String? ?? '',
      );
}

class SgdbGrid {
  SgdbGrid({required this.id, required this.url});
  final int id;
  final String url;
  factory SgdbGrid.fromJson(Map<String, dynamic> j) => SgdbGrid(
        id: j['id'] as int,
        url: j['url'] as String? ?? '',
      );
}
