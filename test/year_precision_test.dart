import 'package:flutter_test/flutter_test.dart';
import 'package:culture_map/year_precision.dart';

void main() {
  test('Wikidata century 0400 is the 4th century, 301-400', () {
    final s = YearSpan.fromWikidata(400, 7);
    expect(s.labelEn, '4th century');
    expect(s.labelZh, '公元 4 世纪');
    expect(s.start, 301);
    expect(s.end, 400);
  });

  test('century stored as first year (0901) is the 10th century', () {
    expect(YearSpan.fromWikidata(901, 7).labelEn, '10th century');
  });

  test('BC century', () {
    final s = YearSpan.fromWikidata(-350, 7);
    expect(s.labelEn, '4th century BC');
    expect(s.start, -400);
    expect(s.end, -301);
  });

  test('decade and circa', () {
    expect(YearSpan.fromWikidata(1453, 8).labelEn, '1450s');
    expect(YearSpan.fromWikidata(1453, 8).end, 1459);
    final c = YearSpan.fromWikidata(1510, 9, circa: true);
    expect(c.labelEn, 'c. AD 1510');
    expect(c.overlaps(1495, 1505), isTrue);
  });

  test('timeline overlap uses the whole range', () {
    final s = YearSpan.fromWikidata(400, 7);
    expect(s.overlaps(350, 360), isTrue);
    expect(s.overlaps(401, 500), isFalse);
  });

  test('ordinals', () {
    expect(YearSpan.fromWikidata(1100, 7).labelEn, '11th century');
    expect(YearSpan.fromWikidata(2100, 7).labelEn, '21st century');
    expect(YearSpan.fromWikidata(2200, 7).labelEn, '22nd century');
  });
}
