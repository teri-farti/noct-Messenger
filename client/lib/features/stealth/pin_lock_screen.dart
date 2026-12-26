import 'dart:math';

import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/noct_theme.dart';

class PinLockScreen extends StatefulWidget {
  final Future<bool> Function(String) submit;
  final bool shuffle, enabled;
  const PinLockScreen(
    this.submit, {
    super.key,
    required this.shuffle,
    required this.enabled,
  });
  @override
  State<PinLockScreen> createState() => _PinState();
}

class _PinState extends State<PinLockScreen> with WidgetsBindingObserver {
  final pin = TextEditingController();
  final digits = ['1', '2', '3', '4', '5', '6', '7', '8', '9', '0'];
  final random = Random.secure();
  bool failed = false;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (widget.shuffle) digits.shuffle(random);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) {
      pin.clear();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    pin.dispose();
    super.dispose();
  }

  Future<void> unlock() async {
    if (!widget.enabled || pin.text.isEmpty) return;
    final code = pin.text;
    pin.clear();
    final success = await widget.submit(code);
    if (mounted && !success)
      setState(() {
        failed = true;
        if (widget.shuffle) digits.shuffle(random);
      });
  }

  void enter(String d) {
    if (!widget.enabled) return;
    final value = d.isEmpty
        ? pin.text.characters.skipLast(1).toString()
        : pin.text + d;
    if (value.length > 128) return;
    setState(() {
      failed = false;
      pin.value = TextEditingValue(
        text: value,
        selection: TextSelection.collapsed(offset: value.length),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: Space.page,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 312),
              child: Column(
                children: [
                  SvgPicture.asset('assets/vectors/noct.svg', width: 60),
                  Space.gap,
                  Text('Введите PIN', style: theme.textTheme.headlineSmall),
                  Space.gap,
                  TextField(
                    controller: pin,
                    enabled: widget.enabled,
                    keyboardType: TextInputType.visiblePassword,
                    textAlign: TextAlign.center,
                    autocorrect: false,
                    enableSuggestions: false,
                    enableIMEPersonalizedLearning: false,
                    obscureText: true,
                    enableInteractiveSelection: false,
                    showCursor: false,
                    onSubmitted: (_) => unlock(),
                    onChanged: (_) {
                      if (failed) setState(() => failed = false);
                    },
                    style: theme.textTheme.titleLarge?.copyWith(
                      letterSpacing: 6,
                    ),
                    decoration: InputDecoration(
                      hintText: '••••••',
                      errorText: failed ? 'Не удалось открыть профиль' : null,
                    ),
                  ),
                  Space.gap,
                  for (int y = 0; y < 4; y++)
                    Row(
                      children: [
                        for (int x = 0; x < 3; x++)
                          Expanded(
                            child: Padding(
                              padding: const EdgeInsets.all(6),
                              child: SizedBox(
                                height: 62,
                                child: y == 3 && x == 0
                                    ? IconButton(
                                        tooltip: 'Удалить цифру',
                                        onPressed: () => enter(''),
                                        icon: const Icon(
                                          Icons.backspace_outlined,
                                        ),
                                      )
                                    : y == 3 && x == 2
                                    ? FilledButton(
                                        onPressed: widget.enabled
                                            ? unlock
                                            : null,
                                        child: const Icon(
                                          Icons.arrow_forward_rounded,
                                        ),
                                      )
                                    : FilledButton.tonal(
                                        onPressed: () => enter(
                                          digits[y == 3 ? 9 : y * 3 + x],
                                        ),
                                        child: Text(
                                          digits[y == 3 ? 9 : y * 3 + x],
                                          style: theme.textTheme.headlineSmall,
                                        ),
                                      ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  TextButton(
                    onPressed: widget.enabled ? unlock : null,
                    child: const Text('Открыть'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
