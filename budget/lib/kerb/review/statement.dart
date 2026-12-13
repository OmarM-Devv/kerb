import 'package:budget/kerb/monzo/monzo_models.dart';
import 'package:budget/kerb/setup/targets.dart';
import 'package:csv/csv.dart';

/// Validate the entire export before touching the ledger. Never echo rows
/// in an error (including malformed amounts or account information).
List<MonzoTransaction> parseStatement(String input) {
  final table = const CsvToListConverter(
          eol: '\n', shouldParseNumbers: false, allowInvalid: false)
      .convert(input.replaceFirst('\ufeff', '').replaceAll('\r\n', '\n'));
  if (table.isEmpty) throw const FormatException();
  final headers =
      table.first.map((s) => s.toString().trim().toLowerCase()).toList();
  if (!headers.toSet().containsAll(
      ['transaction id', 'name', 'date', 'time', 'category', 'amount'])) {
    throw const FormatException();
  }
  final result = <MonzoTransaction>[];
  for (final row in table.skip(1)) {
    if (row.every((v) => v.toString().trim().isEmpty)) continue;
    String field(String name) {
      final i = headers.indexOf(name);
      return i < 0 || i >= row.length ? '' : row[i].toString().trim();
    }

    String code(String name) =>
        field(name).toLowerCase().replaceAll(RegExp('[^a-z0-9]+'), '_');
    final type = code('type');
    if (type.contains('pot_transfer') ||
        type.contains('round_up') ||
        type.contains('declined') ||
        type == 'pot' ||
        type == 'internal_transfer' ||
        code('category') == 'savings' ||
        code('status') == 'declined') continue;
    final id = field('transaction id');
    final raw = field('amount').replaceAll('£', '').trim();
    final pence = targetPence(raw
        .replaceFirst(RegExp('^[+-]'), '')
        .replaceAll(RegExp(r',(?=\d{3}([,.]|$))'), ''));
    if (id.isEmpty ||
        pence == null ||
        !['', 'GBP'].contains(field('currency').toUpperCase())) {
      throw const FormatException();
    }
    final day = field('date').split(RegExp('[-/]')).map(int.parse).toList();
    final time = field('time').split(':').map(int.parse).toList();
    if (day.length != 3 || time.length < 2 || time.length > 3)
      throw const FormatException();
    final yearFirst = day.first > 999;
    final y = yearFirst ? day.first : day.last,
        d = yearFirst ? day.last : day.first;
    final sec = time.length == 3 ? time.last : 0;
    final local = DateTime(y, day[1], d, time[0], time[1], sec);
    if (y < 2000 ||
        local.year != y ||
        local.month != day[1] ||
        local.day != d ||
        local.hour != time.first ||
        local.minute != time[1] ||
        local.second != sec) throw const FormatException();
    result.add(MonzoTransaction(
        id: id,
        created: local.toUtc(),
        settled: local.toUtc(),
        amountPence: raw.startsWith('-') ? -pence : pence,
        currency: 'GBP',
        description:
            field('name').isEmpty ? field('description') : field('name'),
        category: code('category')));
  }
  return result;
}
