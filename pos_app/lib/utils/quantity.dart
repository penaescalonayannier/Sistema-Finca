/// "3" for whole quantities, "3.50" otherwise.
String formatQuantity(double value) =>
    value == value.roundToDouble() ? value.toStringAsFixed(0) : value.toStringAsFixed(2);

/// Removes floating point noise from sums of decimal quantities.
double roundQuantity(double value) => (value * 1e6).roundToDouble() / 1e6;
