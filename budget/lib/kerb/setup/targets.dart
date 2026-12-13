// Kerb: amounts are stored as integer pence.
const showLegacyTools = false;
const defaultFoodLimit = 2500;

int? targetPence(String input) {
  final text = input.trim().replaceFirst(RegExp(r'^£\s*'), '');
  if (!RegExp(r'^\d{1,8}([.,]\d{1,2})?$').hasMatch(text)) return null;
  final parts = text.split(RegExp('[.,]'));
  return int.parse(parts.first) * 100 +
      (parts.length == 1 ? 0 : int.parse(parts.last.padRight(2, '0')));
}

class Targets {
  const Targets(
      {this.food = defaultFoodLimit,
      this.goal,
      this.by,
      this.other = 0,
      this.day = DateTime.sunday});
  final DateTime? by;
  final int other;
  final int day;
  final int food;
  final int? goal;
  static const key = 'targets';
  factory Targets.fromJson(Map<String, dynamic>? data) => Targets(
        food: data?['food'] as int? ?? defaultFoodLimit,
        day: data?['day'] as int? ?? DateTime.sunday,
        by: DateTime.tryParse(data?['by'] ?? ''),
        other: data?['other'] as int? ?? 0,
        goal: data?['goal'] as int?,
      );
  Map<String, dynamic> toJson() => {
        'food': food,
        'goal': goal,
        'day': day,
        'by': by?.toIso8601String(),
        'other': other
      };
}
