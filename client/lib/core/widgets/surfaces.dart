import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';

import '../theme/noct_theme.dart';

void notice(BuildContext context, String message) {
  if (!context.mounted) return;
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));
}

Future<T?> openPage<T>(BuildContext context, Widget child) =>
    Navigator.of(context).push<T>(MaterialPageRoute(builder: (_) => child));

class EmptyState extends StatelessWidget {
  final String asset, title, hint;
  const EmptyState(this.asset, this.title, this.hint, {super.key});
  @override
  Widget build(BuildContext context) => Center(
    child: SingleChildScrollView(
      padding: Space.page,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SvgPicture.asset('assets/vectors/$asset.svg', width: 180),
          Space.gap,
          Text(
            title,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: 8),
          Text(
            hint,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    ),
  );
}

class SheetPage extends StatelessWidget {
  final String title;
  final List<Widget> children;
  const SheetPage(this.title, this.children, {super.key});
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(title)),
    body: SafeArea(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 620),
          child: ListView(padding: Space.page, children: children),
        ),
      ),
    ),
  );
}

class Section extends StatelessWidget {
  final String label;
  const Section(this.label, {super.key});
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 24, bottom: 12),
    child: Text(
      label,
      style: Theme.of(context).textTheme.titleMedium!
          .copyWith(color: Theme.of(context).colorScheme.secondary),
    ),
  );
}

class Field extends StatelessWidget {
  final String label;
  final TextEditingController controller;
  final bool obscure, digits;
  final ValueChanged<String>? changed;
  const Field(
    this.label,
    this.controller, {
    super.key,
    this.obscure = false,
    this.digits = false,
    this.changed,
  });
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: TextField(
      controller: controller,
      onChanged: changed,
      autocorrect: false,
      enableSuggestions: false,
      enableIMEPersonalizedLearning: false,
      obscureText: obscure,
      keyboardType: digits ? TextInputType.number : TextInputType.text,
      decoration: InputDecoration(labelText: label),
    ),
  );
}

class Choice<T> extends StatelessWidget {
  final T value;
  final String label;
  final Map<T, String> values;
  final ValueChanged<T> change;
  const Choice(this.label, this.value, this.values, this.change, {super.key});
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: InputDecorator(
      decoration: InputDecoration(labelText: label),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<T>(
          value: value,
          isDense: true,
          isExpanded: true,
          items: [
            for (final v in values.entries)
              DropdownMenuItem(value: v.key, child: Text(v.value)),
          ],
          onChanged: (v) {
            if (v != null) change(v);
          },
        ),
      ),
    ),
  );
}
