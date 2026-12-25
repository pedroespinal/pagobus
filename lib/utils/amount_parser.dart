/// Parses an amount typed by the user, accepting both "1,500.50" and "1500,50".
/// Returns null when the text is not a number.
double? parseAmount(String input) {
  var text = input.replaceAll(RegExp(r'\s'), '');
  final lastComma = text.lastIndexOf(',');
  final lastDot = text.lastIndexOf('.');
  if (lastComma >= 0 && lastDot >= 0) {
    // Whichever separator comes last is the decimal one.
    text = lastComma > lastDot
        ? text.replaceAll('.', '').replaceAll(',', '.')
        : text.replaceAll(',', '');
  } else if (RegExp(r'^\d{1,3}(,\d{3})+$').hasMatch(text)) {
    text = text.replaceAll(',', '');
  } else {
    text = text.replaceAll(',', '.');
  }
  final value = double.tryParse(text);
  return value != null && value.isFinite ? value : null;
}
