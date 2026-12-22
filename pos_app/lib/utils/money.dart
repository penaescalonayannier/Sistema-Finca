/// "$12.50"; negative amounts as "-$12.50".
String formatMoney(double value) => '${value < 0 ? '-' : ''}\$${value.abs().toStringAsFixed(2)}';
