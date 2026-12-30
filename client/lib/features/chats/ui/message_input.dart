import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

class MessageInput extends StatelessWidget {
  const MessageInput({
    super.key,
    required this.focusNode,
    required this.controller,
    required this.onSend,
    required this.hint,
  });

  final FocusNode focusNode;
  final TextEditingController controller;
  final VoidCallback? onSend;
  final String hint;

  KeyEventResult _handleKey(FocusNode node, KeyEvent event) {
    if (event.logicalKey != LogicalKeyboardKey.enter &&
        event.logicalKey != LogicalKeyboardKey.numpadEnter) {
      return KeyEventResult.ignored;
    }
    final value = controller.value;
    // Let the input method confirm its current candidate.
    if (!value.composing.isCollapsed) return KeyEventResult.ignored;
    if (event is! KeyDownEvent || onSend == null) return KeyEventResult.handled;

    final keys = HardwareKeyboard.instance;
    if (keys.isShiftPressed || keys.isControlPressed || keys.isAltPressed) {
      final range = value.selection.isValid
          ? value.selection
          : TextSelection.collapsed(offset: value.text.length);
      controller.value = value
          .replaced(range, '\n')
          .copyWith(
            selection: TextSelection.collapsed(offset: range.start + 1),
          );
    } else {
      onSend!();
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) => Focus(
    canRequestFocus: false,
    onKeyEvent: _handleKey,
    child: TextField(
      focusNode: focusNode,
      controller: controller,
      readOnly: onSend == null,
      minLines: 1,
      maxLines: 4,
      keyboardType: TextInputType.multiline,
      textInputAction: TextInputAction.send,
      onEditingComplete: () {},
      onSubmitted: (_) => onSend?.call(),
      autocorrect: false,
      enableSuggestions: false,
      decoration: InputDecoration(hintText: hint),
    ),
  );
}
