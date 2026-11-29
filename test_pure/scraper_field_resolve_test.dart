import 'package:neostation/utils/scraper_field_resolve.dart';
import 'package:test/test.dart';

void main() {
  test('retro default is screenscraper', () {
    expect(resolveFieldSource('cover'), ScraperSource.screenscraper);
  });

  test('windows default is steamgriddb', () {
    expect(
      resolveFieldSource('cover', kind: ScraperLibraryKind.windows),
      ScraperSource.steamgriddb,
    );
  });

  test('per-game override wins', () {
    expect(
      resolveFieldSource(
        'cover',
        perGame: {'cover': ScraperSource.thegamesdb},
        perFieldDefault: {'cover': ScraperSource.screenscraper},
      ),
      ScraperSource.thegamesdb,
    );
  });

  test('per-field default', () {
    expect(
      resolveFieldSource(
        'description',
        perFieldDefault: {'description': ScraperSource.thegamesdb},
      ),
      ScraperSource.thegamesdb,
    );
  });

  test('retro fallback chain', () {
    expect(retroFallbackChain(ScraperSource.screenscraper), [
      ScraperSource.screenscraper,
      ScraperSource.thegamesdb,
    ]);
    expect(retroFallbackChain(ScraperSource.thegamesdb), [
      ScraperSource.thegamesdb,
      ScraperSource.screenscraper,
    ]);
  });
}
