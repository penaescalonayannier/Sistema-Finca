/// Parses a decimal typed by the user, accepting a comma as separator.
/// Empty input is null; anything that is not a number is NaN.
double? parseDecimalInput(String text) {
  final value = text.trim().replaceAll(',', '.');
  if (value.isEmpty) return null;
  return double.tryParse(value) ?? double.nan;
}
