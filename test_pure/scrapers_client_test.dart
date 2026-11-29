import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:neostation/services/scrapers/steamgriddb_client.dart';
import 'package:neostation/services/scrapers/thegamesdb_client.dart';
import 'package:test/test.dart';

void main() {
  test('SteamGridDB search parses data[]', () async {
    final client = SteamGridDbClient(
      apiKey: 'test',
      httpClient: MockClient((req) async {
        expect(req.headers['Authorization'], 'Bearer test');
        return http.Response(
          jsonEncode({
            'data': [
              {'id': 1, 'name': 'Hades'},
            ],
          }),
          200,
        );
      }),
    );
    final games = await client.searchGames('Hades');
    expect(games.single.id, 1);
    expect(games.single.name, 'Hades');
  });

  test('TheGamesDB search parses games[]', () async {
    final client = TheGamesDbClient(
      apiKey: 'tgdb',
      httpClient: MockClient((req) async {
        expect(req.url.queryParameters['apikey'], 'tgdb');
        return http.Response(
          jsonEncode({
            'data': {
              'games': [
                {'id': 42, 'game_title': 'Celeste', 'overview': 'climb'},
              ],
            },
          }),
          200,
        );
      }),
    );
    final games = await client.searchGames('Celeste');
    expect(games.single.id, 42);
    expect(games.single.gameTitle, 'Celeste');
  });
}
