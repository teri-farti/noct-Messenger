import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:noct/features/chats/ui/message_input.dart';

void main() {
  late TextEditingController draft;
  late FocusNode focus;
  late List<String> sent;

  Future<void> openInput(WidgetTester tester) async {
    draft = TextEditingController();
    focus = FocusNode();
    sent = [];
    addTearDown(draft.dispose);
    addTearDown(focus.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MessageInput(
            controller: draft,
            focusNode: focus,
            hint: 'Сообщение…',
            onSend: () => sent.add(draft.text),
          ),
        ),
      ),
    );
    await tester.enterText(find.byType(TextField), 'ab');
  }

  testWidgets('Enter sends once per press and keeps focus', (tester) async {
    await openInput(tester);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
    expect(sent, ['ab']);
    await tester.sendKeyEvent(LogicalKeyboardKey.numpadEnter);
    expect(sent, ['ab', 'ab']);
    expect(focus.hasFocus, isTrue);
  });

  for (final modifier in [
    LogicalKeyboardKey.shiftLeft,
    LogicalKeyboardKey.controlLeft,
    LogicalKeyboardKey.altLeft,
  ]) {
    testWidgets(
      '${modifier.keyLabel}+Enter inserts a newline without sending',
      (tester) async {
        await openInput(tester);
        draft.selection = const TextSelection.collapsed(offset: 1);
        await tester.sendKeyDownEvent(modifier);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        expect(draft.text, 'a\nb');
        expect(draft.selection, const TextSelection.collapsed(offset: 2));
        draft.selection = const TextSelection(baseOffset: 3, extentOffset: 2);
        await tester.sendKeyEvent(LogicalKeyboardKey.numpadEnter);
        await tester.sendKeyUpEvent(modifier);
        expect(draft.text, 'a\n\n');
        expect(draft.selection, const TextSelection.collapsed(offset: 3));
        expect(sent, isEmpty);
      },
    );
  }

  testWidgets('soft keyboard sends without leaving the field', (tester) async {
    await openInput(tester);
    await tester.testTextInput.receiveAction(TextInputAction.send);
    await tester.pump();
    expect(sent, ['ab']);
    expect(focus.hasFocus, isTrue);
  });

  testWidgets('Enter does not send an unfinished composition', (tester) async {
    await openInput(tester);
    draft.value = draft.value.copyWith(
      composing: const TextRange(start: 0, end: 2),
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(sent, isEmpty);
  });
}
