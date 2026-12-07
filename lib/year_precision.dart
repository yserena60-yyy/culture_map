// Dates that are only known to a decade, a century or "about" a year.
//
// Wikidata stores "4th century" as a single year plus a precision flag.
// Showing only the year ("AD 400") makes it look exact, so every date in
// the app is kept as a YearSpan: a representative year plus a precision,
// from which a start/end range and a readable label are derived.
//
// Years are signed: negative = BC. There is no year 0.

import 'package:flutter/widgets.dart';

import 'moderation.dart' show tr;

enum DatePrecision { exact, circa, decade, century, millennium }

DatePrecision datePrecisionFromName(String? name) => DatePrecision.values
    .firstWhere((p) => p.name == name, orElse: () => DatePrecision.exact);

class YearSpan {
  final int year;
  final DatePrecision precision;

  const YearSpan(this.year, [this.precision = DatePrecision.exact]);

  /// [wikidataPrecision]: 6 = millennium, 7 = century, 8 = decade,
  /// 9 or more = year (or finer). [circa]: the statement is marked "circa".
  factory YearSpan.fromWikidata(int year, int wikidataPrecision,
      {bool circa = false}) {
    if (wikidataPrecision <= 6) return YearSpan(year, DatePrecision.millennium);
    if (wikidataPrecision == 7) return YearSpan(year, DatePrecision.century);
    if (wikidataPrecision == 8) return YearSpan(year, DatePrecision.decade);
    return YearSpan(year, circa ? DatePrecision.circa : DatePrecision.exact);
  }

  bool get isBC => year < 0;
  int get _abs => year.abs();

  /// 1-based century / millennium number, e.g. 4 for the 4th century.
  int get _centuryNumber => (_abs - 1) ~/ 100 + 1;
  int get _millenniumNumber => (_abs - 1) ~/ 1000 + 1;
  int get _decadeStart => (_abs ~/ 10) * 10;

  /// Earliest year the date could mean.
  int get start {
    switch (precision) {
      case DatePrecision.exact:
        return year;
      case DatePrecision.circa:
        return year - 10;
      case DatePrecision.decade:
        return isBC ? -(_decadeStart + 9) : _decadeStart;
      case DatePrecision.century:
        return isBC
            ? -(_centuryNumber * 100)
            : (_centuryNumber - 1) * 100 + 1;
      case DatePrecision.millennium:
        return isBC
            ? -(_millenniumNumber * 1000)
            : (_millenniumNumber - 1) * 1000 + 1;
    }
  }

  /// Latest year the date could mean.
  int get end {
    switch (precision) {
      case DatePrecision.exact:
        return year;
      case DatePrecision.circa:
        return year + 10;
      case DatePrecision.decade:
        return isBC ? -_decadeStart : _decadeStart + 9;
      case DatePrecision.century:
        return isBC
            ? -((_centuryNumber - 1) * 100 + 1)
            : _centuryNumber * 100;
      case DatePrecision.millennium:
        return isBC
            ? -((_millenniumNumber - 1) * 1000 + 1)
            : _millenniumNumber * 1000;
    }
  }

  /// True when any part of this date falls inside [from]..[to].
  bool overlaps(num from, num to) => end >= from && start <= to;

  static String _ordinal(int n) {
    final mod100 = n % 100;
    if (mod100 >= 11 && mod100 <= 13) return '${n}th';
    switch (n % 10) {
      case 1:
        return '${n}st';
      case 2:
        return '${n}nd';
      case 3:
        return '${n}rd';
      default:
        return '${n}th';
    }
  }

  /// English label, used where no BuildContext is available.
  String get labelEn {
    final bc = isBC ? ' BC' : '';
    switch (precision) {
      case DatePrecision.exact:
        return isBC ? '$_abs BC' : 'AD $_abs';
      case DatePrecision.circa:
        return isBC ? 'c. $_abs BC' : 'c. AD $_abs';
      case DatePrecision.decade:
        return '${_decadeStart}s$bc';
      case DatePrecision.century:
        return '${_ordinal(_centuryNumber)} century$bc';
      case DatePrecision.millennium:
        return '${_ordinal(_millenniumNumber)} millennium$bc';
    }
  }

  String get labelZh {
    final era = isBC ? '公元前' : '公元';
    switch (precision) {
      case DatePrecision.exact:
        return '$era $_abs 年';
      case DatePrecision.circa:
        return '约$era $_abs 年';
      case DatePrecision.decade:
        return '$era $_decadeStart 年代';
      case DatePrecision.century:
        return '$era $_centuryNumber 世纪';
      case DatePrecision.millennium:
        return '$era $_millenniumNumber 千纪';
    }
  }

  String label(BuildContext context) => tr(context, labelEn, labelZh);
}

/// Choices offered when a user adds a place.
String datePrecisionChoiceLabel(BuildContext context, DatePrecision p) {
  switch (p) {
    case DatePrecision.exact:
      return tr(context, 'Exact year', '确切年份');
    case DatePrecision.circa:
      return tr(context, 'About (c.)', '大约');
    case DatePrecision.decade:
      return tr(context, 'Decade', '年代');
    case DatePrecision.century:
      return tr(context, 'Century', '世纪');
    case DatePrecision.millennium:
      return tr(context, 'Millennium', '千纪');
  }
}
