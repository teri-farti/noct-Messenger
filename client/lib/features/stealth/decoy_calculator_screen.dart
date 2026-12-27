import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/audio/ui_sound_engine.dart';
import 'calculation.dart';

class DecoyCalculatorScreen extends StatefulWidget {
  final Future<bool> Function(String) submit;
  final bool quiet;
  const DecoyCalculatorScreen(this.submit, {this.quiet = false, super.key});
  @override
  State<DecoyCalculatorScreen> createState() => _CalculatorState();
}

class _CalculatorState extends State<DecoyCalculatorScreen>
    with WidgetsBindingObserver {
  String display = '', history = '', last = '';
  late final sounds = UiSoundEngine(SoundScope.calculator, quiet: widget.quiet);
  bool finished = false, invalid = false;
  static const rows = [
    ['AC', '(', ')', '÷'],
    ['7', '8', '9', '×'],
    ['4', '5', '6', '−'],
    ['1', '2', '3', '+'],
    ['%', '0', ',', '='],
  ];
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    HardwareKeyboard.instance.addHandler(key);
  }

  @override
  void dispose() {
    sounds.close();
    WidgetsBinding.instance.removeObserver(this);
    HardwareKeyboard.instance.removeHandler(key);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    sounds.cover(state != AppLifecycleState.resumed);
    if (state == AppLifecycleState.hidden || state == AppLifecycleState.paused)
      setState(() {
        display = '';
        invalid = false;
        finished = false;
      });
  }

  bool key(KeyEvent event) {
    if (event is! KeyDownEvent) return false;
    final k = event.logicalKey;
    final input =
        k == LogicalKeyboardKey.enter || k == LogicalKeyboardKey.numpadEnter
        ? '='
        : k == LogicalKeyboardKey.backspace
        ? '⌫'
        : k == LogicalKeyboardKey.escape
        ? 'AC'
        : event.character;
    if (input == null || input.length != 1 && input != 'AC') return false;
    final v = const {'*': '×', '/': '÷', '-': '−', '.': ','}[input] ?? input;
    if (v != '⌫' && !rows.any((r) => r.contains(v))) return false;
    press(v);
    return true;
  }

  void press(String v) {
    sounds.emit(UiCue.calculator);
    setState(() {
      if (v == 'AC') {
        display = '';
        invalid = false;
        finished = false;
        return;
      }
      if (v == '⌫') {
        if (display.isNotEmpty)
          display = display.substring(0, display.length - 1);
        invalid = false;
        finished = false;
        return;
      }
      if (v == '=') {
        if (display.isEmpty || finished) return;
        final code = display;
        try {
          final out = Calculation.evaluate(display);
          if (RegExp(r'^[0-9]{6,32}$').hasMatch(code)) {
            // Show a normal result immediately. Bare codes never enter the history.
            unawaited(widget.submit(code));
          } else if (!RegExp(r'^[0-9]+$').hasMatch(code)) {
            history = '$display = $out';
            last = out;
          }
          display = out;
          invalid = false;
          finished = true;
        } on FormatException {
          invalid = true;
        }
        return;
      }
      if (finished && '0123456789(,'.contains(v)) display = '';
      finished = false;
      invalid = false;
      if (display.length >= 160) return;
      if ((display.endsWith(')') || display.endsWith('%')) &&
          '0123456789'.contains(v))
        display += '×';
      if (v == ',' &&
          (display.isEmpty || '+−÷×('.contains(display[display.length - 1])))
        display += '0';
      display += v;
    });
  }

  @override
  Widget build(BuildContext context) {
    const op = Color(0xfffc9e34),
        number = Color(0xff262629),
        utility = Color(0xff414145);
    return Theme(
      data: ThemeData.dark(useMaterial3: true),
      child: Scaffold(
        backgroundColor: const Color(0xff101011),
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 430, maxHeight: 750),
              child: LayoutBuilder(
                builder: (context, bounds) {
                  final compact = bounds.maxHeight < 460;
                  return Padding(
                    padding: EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: compact ? 2 : 16,
                    ),
                    child: Column(
                      children: [
                        Expanded(
                          flex: compact ? 3 : 4,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            mainAxisAlignment: MainAxisAlignment.end,
                            children: [
                              if (history.isNotEmpty)
                                Flexible(
                                  child: TextButton(
                                    style: TextButton.styleFrom(
                                      alignment: Alignment.centerRight,
                                      foregroundColor: Colors.white60,
                                    ),
                                    onPressed: () => setState(() {
                                      display = last;
                                      finished = true;
                                      invalid = false;
                                    }),
                                    child: Text(
                                      history,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(fontSize: 18),
                                    ),
                                  ),
                                ),
                              Flexible(
                                flex: 2,
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: FittedBox(
                                        fit: BoxFit.scaleDown,
                                        alignment: Alignment.centerRight,
                                        child: Text(
                                          invalid
                                              ? 'Ошибка'
                                              : display.isEmpty
                                              ? '0'
                                              : display,
                                          maxLines: 1,
                                          style: const TextStyle(
                                            fontWeight: FontWeight.w300,
                                            fontSize: 66,
                                            color: Colors.white,
                                          ),
                                        ),
                                      ),
                                    ),
                                    IconButton(
                                      tooltip: 'Удалить цифру',
                                      enableFeedback: false,
                                      onPressed: () => press('⌫'),
                                      icon: const Icon(
                                        Icons.backspace_outlined,
                                        size: 22,
                                        color: Colors.white60,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                        SizedBox(height: compact ? 2 : 20),
                        Expanded(
                          flex: 10,
                          child: Column(
                            children: [
                              for (final row in rows)
                                Expanded(
                                  child: Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      for (final v in row)
                                        Expanded(
                                          child: Padding(
                                            padding: EdgeInsets.all(
                                              compact ? 2 : 5,
                                            ),
                                            child: Material(
                                              color: v == '='
                                                  ? op
                                                  : '÷×−+'.contains(v)
                                                  ? const Color(0xff3d3024)
                                                  : 'AC()%'.contains(v)
                                                  ? utility
                                                  : number,
                                              shape: const StadiumBorder(),
                                              clipBehavior: Clip.antiAlias,
                                              child: InkWell(
                                                enableFeedback: false,
                                                onTap: () => press(v),
                                                child: Center(
                                                  child: FittedBox(
                                                    child: Text(
                                                      v,
                                                      style: TextStyle(
                                                        fontSize: compact
                                                            ? 21
                                                            : 30,
                                                        color: v == '='
                                                            ? Colors.black
                                                            : '÷×−+'.contains(v)
                                                            ? op
                                                            : Colors.white,
                                                      ),
                                                    ),
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}
