/// Which metadata provider fills a given field (ADR 0006 / NeoOS multi-scraper).
enum ScraperSource {
  screenscraper,
  thegamesdb,
  steamgriddb,
  neoAssets,
}

/// Library kind for default source chains.
enum ScraperLibraryKind { retro, windows }

/// Resolves the scraper for one metadata field.
///
/// Precedence: per-game override → per-field default → library default
/// (retro → ScreenScraper, windows → SteamGridDB).
ScraperSource resolveFieldSource(
  String field, {
  Map<String, ScraperSource>? perGame,
  Map<String, ScraperSource>? perFieldDefault,
  ScraperLibraryKind kind = ScraperLibraryKind.retro,
}) {
  final game = perGame?[field];
  if (game != null) return game;
  final fieldDefault = perFieldDefault?[field];
  if (fieldDefault != null) return fieldDefault;
  return kind == ScraperLibraryKind.windows
      ? ScraperSource.steamgriddb
      : ScraperSource.screenscraper;
}

/// Retro fallback chain after the preferred source fails / misses a field.
List<ScraperSource> retroFallbackChain(ScraperSource preferred) {
  const chain = [ScraperSource.screenscraper, ScraperSource.thegamesdb];
  return [preferred, ...chain.where((s) => s != preferred)];
}
