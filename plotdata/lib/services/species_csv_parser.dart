/// Pure (Flutter-free) parsing for the species importer, so the CSV logic and
/// column mapping can be unit-tested off-device.
///
/// Two import shapes are supported:
///  - **Multi-column** (a Darwin Core / spreadsheet export with a header row):
///    [parseDelimitedRows] tokenises the file, [hasHeaderRow] detects it, and
///    [mapDataRows] turns the rows into [ParsedSpeciesRow]s using a column
///    mapping the user confirms in the UI.
///  - **Single-column** (one scientific name per line, the legacy NSW list):
///    [parseScientificNameLines] is the fallback and mirrors the original
///    line-split behaviour.
library;

/// One species ready to be stored in sc_species_list. The optional fields are
/// null when the source has no matching column / value.
class ParsedSpeciesRow {
  final String genus;
  final String? speciesEpithet;
  final String fullName;
  final String? commonName;
  final String? family;
  final String? establishmentMeans;
  final String? weedCategory;

  /// Conservation status under national legislation (EPBC in Australia, ESA in
  /// the USA, …) and under the relevant state/province. Either being non-empty
  /// marks the species as listed-threatened. Country-neutral by design.
  final String? nationalStatus;
  final String? stateStatus;

  const ParsedSpeciesRow({
    required this.genus,
    required this.speciesEpithet,
    required this.fullName,
    this.commonName,
    this.family,
    this.establishmentMeans,
    this.weedCategory,
    this.nationalStatus,
    this.stateStatus,
  });

  /// The map shape consumed by [SpeciesRepository.importNamedList].
  Map<String, dynamic> toMap() => {
        'genus': genus,
        'species_epithet': speciesEpithet,
        'full_name': fullName,
        'common_name': commonName,
        'family': family,
        'establishment_means': establishmentMeans,
        'weed_category': weedCategory,
        'national_status': nationalStatus,
        'state_status': stateStatus,
      };
}

/// Which source column feeds each species field (by 0-based index into the
/// header / data row). Only [scientific] is required.
class ColumnMapping {
  final int scientific;
  final int? family;
  final int? commonName;
  final int? establishmentMeans;
  final int? weedCategory;
  final int? nationalStatus;
  final int? stateStatus;

  const ColumnMapping({
    required this.scientific,
    this.family,
    this.commonName,
    this.establishmentMeans,
    this.weedCategory,
    this.nationalStatus,
    this.stateStatus,
  });

  ColumnMapping copyWith({
    int? scientific,
    int? Function()? family,
    int? Function()? commonName,
    int? Function()? establishmentMeans,
    int? Function()? weedCategory,
    int? Function()? nationalStatus,
    int? Function()? stateStatus,
  }) =>
      ColumnMapping(
        scientific: scientific ?? this.scientific,
        family: family != null ? family() : this.family,
        commonName: commonName != null ? commonName() : this.commonName,
        establishmentMeans: establishmentMeans != null
            ? establishmentMeans()
            : this.establishmentMeans,
        weedCategory:
            weedCategory != null ? weedCategory() : this.weedCategory,
        nationalStatus:
            nationalStatus != null ? nationalStatus() : this.nationalStatus,
        stateStatus: stateStatus != null ? stateStatus() : this.stateStatus,
      );
}

/// An optional include-filter applied during mapping: keep only data rows
/// whose [column] cell equals [value] (case-insensitive, trimmed). This is the
/// safety net for an unfiltered Atlas of Living Australia export that mixes
/// every kingdom — e.g. keep only `kingdom = Plantae`, or `phylum =
/// Tracheophyta` for strictly vascular plants. Inactive (keeps everything) when
/// [column] or [value] is null/blank.
class RowFilter {
  final int? column;
  final String? value;

  const RowFilter({this.column, this.value});

  bool get isActive =>
      column != null && value != null && value!.trim().isNotEmpty;

  /// True when [row] passes the filter (or no filter is active).
  bool keeps(List<String> row) {
    if (!isActive) return true;
    final i = column!;
    final cell = (i >= 0 && i < row.length) ? row[i].trim() : '';
    return cell.toLowerCase() == value!.trim().toLowerCase();
  }
}

/// Tokenises delimited text into rows of fields. Handles:
///  - quoted fields (`"a,b"`), embedded delimiters and newlines inside quotes,
///    and `""` escapes for a literal quote;
///  - `\r\n` and `\n` line endings;
///  - a trailing newline (no empty final row).
///
/// The delimiter is auto-detected from the first line: a tab if the first line
/// has more tabs than commas, otherwise a comma. Fully blank rows are dropped.
List<List<String>> parseDelimitedRows(String content) {
  if (content.isEmpty) return [];
  final delimiter = _detectDelimiter(content);

  final rows = <List<String>>[];
  var field = StringBuffer();
  var row = <String>[];
  var inQuotes = false;
  var i = 0;
  final n = content.length;

  void endField() {
    row.add(field.toString());
    field = StringBuffer();
  }

  void endRow() {
    endField();
    // Drop rows that are entirely empty (e.g. a blank trailing line).
    if (!(row.length == 1 && row.first.trim().isEmpty)) {
      rows.add(row);
    }
    row = <String>[];
  }

  while (i < n) {
    final ch = content[i];
    if (inQuotes) {
      if (ch == '"') {
        if (i + 1 < n && content[i + 1] == '"') {
          field.write('"');
          i += 2;
          continue;
        }
        inQuotes = false;
        i++;
        continue;
      }
      field.write(ch);
      i++;
      continue;
    }

    if (ch == '"') {
      inQuotes = true;
      i++;
    } else if (ch == delimiter) {
      endField();
      i++;
    } else if (ch == '\r') {
      // Swallow \r; the \n (or end of input) closes the row.
      if (i + 1 < n && content[i + 1] == '\n') {
        endRow();
        i += 2;
      } else {
        endRow();
        i++;
      }
    } else if (ch == '\n') {
      endRow();
      i++;
    } else {
      field.write(ch);
      i++;
    }
  }
  // Flush the final field/row when the file does not end in a newline.
  if (field.isNotEmpty || row.isNotEmpty) {
    endRow();
  }
  return rows;
}

String _detectDelimiter(String content) {
  final firstLine = content.split(RegExp(r'\r?\n')).first;
  final tabs = '\t'.allMatches(firstLine).length;
  final commas = ','.allMatches(firstLine).length;
  return tabs > commas ? '\t' : ',';
}

/// True when [rows] look like a multi-column file with a header row: the first
/// row has two or more columns. A one-column file (one name per line) is the
/// single-column fallback and returns false.
bool hasHeaderRow(List<List<String>> rows) =>
    rows.isNotEmpty && rows.first.length >= 2;

// Header names (lower-cased, trimmed) recognised for each field, so a Darwin
// Core / ALA export maps itself without the user having to touch every
// dropdown. Ordered by **priority** — `_findHeader` returns the first column
// matching the earliest candidate, so a specific header wins over a generic
// one. This matters for ALA species-list exports, where column "Species" holds
// a taxon URL and the binomial is in "Species Name": `species name` must beat
// the bare `species`.
const _scientificHeaders = [
  'scientificname',
  'scientific name',
  'scientific_name',
  'species name',
  'speciesname',
  'taxon name',
  'taxonname',
  'taxon',
  'full_name',
  'fullname',
  'species',
  'name',
];
const _familyHeaders = ['family'];
const _commonHeaders = [
  'vernacularname',
  'vernacular name',
  'common name',
  'commonname',
  'common_name',
  'common',
];
const _meansHeaders = [
  'establishmentmeans',
  'establishment means',
  'establishment_means',
  'establishment',
  'origin',
  'status',
];
const _weedHeaders = [
  'weedcategory',
  'weed category',
  'weed_category',
  'weed',
  'weedstatus',
];
// National (federal) conservation status. The Australian EPBC export header is
// the common case; generic and US (ESA) variants are recognised too. State
// status is left to manual mapping by default: a multi-jurisdiction source
// (e.g. ALA) carries one "<State> : Conservation Status" column per state, and
// only the surveyor knows which one applies to where they are working — so the
// generic candidates below match a single deliberately-named column, not the
// per-state format.
const _nationalStatusHeaders = [
  'epbc act threatened species',
  'epbc act status',
  'epbc status',
  'epbc',
  'national conservation status',
  'national status',
  'commonwealth conservation status',
  'commonwealth status',
  'federal status',
  'esa status',
];
const _stateStatusHeaders = [
  'state conservation status',
  'state status',
  'province conservation status',
  'province status',
];
const _kingdomHeaders = ['kingdom'];

/// Returns the index of the first header that matches the earliest [candidates]
/// entry (priority order), or null when none match.
int? _findHeader(List<String> headers, List<String> candidates) {
  for (final cand in candidates) {
    for (var i = 0; i < headers.length; i++) {
      if (headers[i].trim().toLowerCase() == cand) return i;
    }
  }
  return null;
}

/// Best-guess mapping for a header row. Scientific name falls back to column 0
/// when no recognised header is found, so the mapping is always valid; the user
/// can override every field in the UI.
ColumnMapping defaultColumnMapping(List<String> headers) {
  return ColumnMapping(
    scientific: _findHeader(headers, _scientificHeaders) ?? 0,
    family: _findHeader(headers, _familyHeaders),
    commonName: _findHeader(headers, _commonHeaders),
    establishmentMeans: _findHeader(headers, _meansHeaders),
    weedCategory: _findHeader(headers, _weedHeaders),
    nationalStatus: _findHeader(headers, _nationalStatusHeaders),
    stateStatus: _findHeader(headers, _stateStatusHeaders),
  );
}

/// Best-guess safety filter for a header row: when a `kingdom` column is
/// present (as in an ALA Darwin Core export), pre-set the filter to keep only
/// `Plantae` so a forgotten source-side filter does not pull in animals/fungi.
/// No kingdom column ⇒ inactive filter. The user can clear or change it.
RowFilter defaultRowFilter(List<String> headers) {
  final kingdom = _findHeader(headers, _kingdomHeaders);
  return kingdom == null
      ? const RowFilter()
      : RowFilter(column: kingdom, value: 'Plantae');
}

/// Strips embedded NUL characters (the one byte that can truncate a string at
/// the SQLite C boundary) and trims. All other characters — quotes, commas,
/// semicolons, accented/Unicode letters — are kept and stored verbatim via
/// bound parameters, so they cannot break SQL or crash the import.
String _clean(String s) => s.replaceAll(String.fromCharCode(0), '').trim();

String? _cell(List<String> row, int? index) {
  if (index == null || index < 0 || index >= row.length) return null;
  final v = _clean(row[index]);
  return v.isEmpty ? null : v;
}

/// Maps one data row to a species using [mapping]. Returns null when the
/// scientific-name cell is empty (the row carries no usable species).
ParsedSpeciesRow? mapDataRow(List<String> row, ColumnMapping mapping) {
  final sci = _cell(row, mapping.scientific);
  if (sci == null) return null;
  final spaceIdx = sci.indexOf(' ');
  final genus = spaceIdx == -1 ? sci : sci.substring(0, spaceIdx);
  final epithet = spaceIdx == -1 ? null : sci.substring(spaceIdx + 1).trim();
  return ParsedSpeciesRow(
    genus: genus,
    speciesEpithet: (epithet == null || epithet.isEmpty) ? null : epithet,
    fullName: sci,
    commonName: _cell(row, mapping.commonName),
    family: _cell(row, mapping.family),
    establishmentMeans: _cell(row, mapping.establishmentMeans),
    weedCategory: _cell(row, mapping.weedCategory),
    nationalStatus: _cell(row, mapping.nationalStatus),
    stateStatus: _cell(row, mapping.stateStatus),
  );
}

/// Maps every data row (the rows *after* the header) through [mapping],
/// dropping rows with no scientific name and any row rejected by [filter]
/// (the optional kingdom/phylum include-filter).
List<ParsedSpeciesRow> mapDataRows(
  List<List<String>> dataRows,
  ColumnMapping mapping, {
  RowFilter? filter,
}) {
  final f = filter ?? const RowFilter();
  final out = <ParsedSpeciesRow>[];
  for (final row in dataRows) {
    if (!f.keeps(row)) continue;
    final parsed = mapDataRow(row, mapping);
    if (parsed != null) out.add(parsed);
  }
  return out;
}

/// Legacy fallback: one scientific name per line. The first word is the genus,
/// the rest the epithet. Skips blanks and `#` comments and strips a pair of
/// surrounding double quotes (Access / Excel single-column exports wrap values).
List<ParsedSpeciesRow> parseScientificNameLines(String content) {
  final out = <ParsedSpeciesRow>[];
  for (final raw in content.split(RegExp(r'\r?\n'))) {
    var line = _clean(raw);
    if (line.isEmpty || line.startsWith('#')) continue;
    if (line.length >= 2 && line.startsWith('"') && line.endsWith('"')) {
      line = line.substring(1, line.length - 1).trim();
    }
    if (line.isEmpty) continue;
    final spaceIdx = line.indexOf(' ');
    final genus = spaceIdx == -1 ? line : line.substring(0, spaceIdx);
    final epithet = spaceIdx == -1 ? null : line.substring(spaceIdx + 1).trim();
    out.add(ParsedSpeciesRow(
      genus: genus,
      speciesEpithet: (epithet == null || epithet.isEmpty) ? null : epithet,
      fullName: line,
    ));
  }
  return out;
}
