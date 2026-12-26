import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/network/route_status.dart';
import '../../../core/widgets/network_beacon_widget.dart';
import '../../../core/widgets/surfaces.dart';
import '../../../providers.dart';
import '../data/profile.dart';

class ChatListScreen extends ConsumerStatefulWidget {
  final Profile profile;
  final FocusNode search;
  final String? selected;
  final ValueChanged<String> select;
  final VoidCallback settings, add, lock;
  final Set<String> unread;
  const ChatListScreen(
    this.profile,
    this.search,
    this.selected,
    this.select,
    this.settings,
    this.add,
    this.lock,
    this.unread, {
    super.key,
  });
  @override
  ConsumerState<ChatListScreen> createState() => _ListState();
}

class _ListState extends ConsumerState<ChatListScreen> {
  String filter = '';
  Future<bool> _pin(String id) async {
    final pinned = widget.profile.pinned;
    if (!pinned.remove(id)) pinned.add(id);
    try {
      await widget.profile.save({'pinned': pinned.toList()});
      if (mounted) setState(() {});
    } catch (_) {
      if (mounted) notice(context, 'Не удалось закрепить чат');
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), p = widget.profile;
    final all = {'': p.name, ...p.contacts}, pins = p.pinned;
    final ids =
        all.keys.where((id) => all[id]!.toLowerCase().contains(filter)).toList()
          ..sort(
            (a, b) => pins.contains(a) == pins.contains(b)
                ? 0
                : pins.contains(a)
                ? -1
                : 1,
          );
    return Scaffold(
      backgroundColor: theme.colorScheme.surfaceContainerLow,
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 6, 12),
              child: Row(
                children: [
                  SvgPicture.asset('assets/vectors/noct.svg', width: 32),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Noct',
                      style: theme.textTheme.headlineSmall,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  NetworkBeaconWidget(
                    ref.watch(routeStatusProvider).value ?? RouteStatus.offline,
                  ),
                  IconButton(
                    onPressed: widget.settings,
                    tooltip: 'Настройки',
                    icon: const Icon(Icons.settings_outlined),
                  ),
                  IconButton(
                    onPressed: widget.lock,
                    tooltip: 'Заблокировать',
                    icon: const Icon(Icons.lock_outline),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: TextField(
                focusNode: widget.search,
                onChanged: (v) =>
                    setState(() => filter = v.toLowerCase().trim()),
                decoration: const InputDecoration(
                  hintText: 'Поиск',
                  prefixIcon: Icon(Icons.search),
                ),
              ),
            ),
            const SizedBox(height: 12),
            Expanded(
              child: ids.isEmpty
                  ? const EmptyState(
                      'chat',
                      'Ничего не найдено',
                      'Измените запрос',
                    )
                  : ListView.builder(
                      padding: const EdgeInsets.fromLTRB(8, 0, 8, 90),
                      itemCount: ids.length,
                      itemBuilder: (context, i) {
                        final id = ids[i], name = all[id]!;
                        return Dismissible(
                          key: ValueKey(id),
                          direction: id.isEmpty
                              ? DismissDirection.none
                              : DismissDirection.horizontal,
                          confirmDismiss: (_) => _pin(id),
                          background: const Center(
                            child: Icon(Icons.push_pin_outlined),
                          ),
                          child: ListTile(
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(18),
                            ),
                            selected: widget.selected == id,
                            selectedTileColor:
                                theme.colorScheme.primaryContainer,
                            leading: CircleAvatar(
                              backgroundColor: id.isEmpty
                                  ? theme.colorScheme.primaryContainer
                                  : theme.colorScheme.surfaceContainerHigh,
                              child: id.isEmpty
                                  ? const Icon(Icons.bookmark_border)
                                  : Text(name.characters.first.toUpperCase()),
                            ),
                            title: Text(
                              name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            subtitle: Text(
                              id.isEmpty ? 'Личные заметки' : 'PQXDH Verified',
                              style: theme.textTheme.bodySmall,
                            ),
                            trailing: widget.unread.contains(id)
                                ? const Badge()
                                : pins.contains(id)
                                ? const Icon(Icons.push_pin, size: 17)
                                : null,
                            onLongPress: id.isEmpty ? null : () => _pin(id),
                            onTap: () => widget.select(id),
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
      floatingActionButton: FloatingActionButton(
        heroTag: null,
        tooltip: 'Новый контакт',
        onPressed: widget.add,
        child: const Icon(Icons.person_add_alt_1),
      ),
    );
  }
}
