/// Whole rupiah as an integer. On the web an int is exact up to 9 quadrillion,
/// far above any balance in the simulation.
///
/// Always uses the Indonesian format, in every language: Rp1.250.000
String formatRupiah(int amount) {
  final digits = amount.abs().toString().replaceAllMapped(
    RegExp(r'\B(?=(\d{3})+$)'),
    (_) => '.',
  );
  return '${amount < 0 ? '-' : ''}Rp$digits';
}
