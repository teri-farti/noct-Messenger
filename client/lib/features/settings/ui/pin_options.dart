import 'package:material_ui/material_ui.dart';

import '../../../core/widgets/surfaces.dart';

const pinLabels = ['Основной PIN', 'Ложный PIN', 'Тревожный PIN'];
final pinPattern = RegExp(r'^[0-9]{6,32}$');

class PinOptions extends StatelessWidget {
  final int attempts, days;
  final void Function(int, int) change;
  const PinOptions(this.attempts, this.days, this.change, {super.key});
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const Section('Автоматическое стирание'),
      const Text(
        'Основной профиль станет недоступен без возможности восстановления. Учитываются ошибки ввода и дни с последнего основного входа. Проверка при запуске и входе зависит от часов устройства.',
      ),
      const SizedBox(height: 16),
      Choice('Auto-Panic', attempts, {
        0: 'Выкл',
        for (final n in {5, 7, 10, if (attempts != 0) attempts})
          n: '$n ошибок подряд',
      }, (n) => change(n, days)),
      Choice("Dead Man’s Switch", days, {
        0: 'Выкл',
        for (final n in {7, 14, 30, 60, if (days != 0) days}) n: '$n дн.',
      }, (n) => change(attempts, n)),
    ],
  );
}
