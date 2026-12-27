import 'package:bank_imbang/money.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final (amount, text) in [
    (0, 'Rp0'),
    (999, 'Rp999'),
    (1000, 'Rp1.000'),
    (1250000, 'Rp1.250.000'),
    (50000000, 'Rp50.000.000'),
    (-2500, '-Rp2.500'),
  ]) {
    test('$amount is written $text', () => expect(formatRupiah(amount), text));
  }
}
