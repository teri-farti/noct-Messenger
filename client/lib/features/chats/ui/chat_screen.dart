import 'dart:async';
import 'dart:convert';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../../../core/audio/ui_sound_engine.dart';
import '../../../core/audio/voice_codec.dart';
import '../../../core/audio/voice_player_engine.dart';
import '../../../core/crypto/mlkem_ffi.dart' show secureZero;
import '../../../core/crypto/pqxdh.dart';
import '../../../core/media/media_sanitizer.dart';
import '../../../core/media/media_transfer_service.dart';
import '../../../core/storage/secure_db.dart';
import '../../../core/widgets/message_bubble_painter.dart';
import '../../../core/widgets/safety_grid_widget.dart';
import '../../../core/widgets/surfaces.dart';
import '../../../generated/envelope.pb.dart';
import '../../../generated/media_call.pb.dart';
import '../../../providers.dart';
import '../data/profile.dart';
import 'media_viewer.dart';
import 'voice_input.dart';
import 'voice_message_widget.dart';

class ChatScreen extends ConsumerStatefulWidget {
  final Profile profile;
  final String id;
  final VoidCallback back, lock;
  final ValueChanged<ConfirmedPeer> call;
  const ChatScreen({
    super.key,
    required this.profile,
    required this.id,
    required this.back,
    required this.lock,
    required this.call,
  });
  @override
  ConsumerState<ChatScreen> createState() => ChatScreenState();
}

class ChatScreenState extends ConsumerState<ChatScreen> {
  final draft = TextEditingController(), scroll = ScrollController();
  final input = FocusNode();
  final entries = <TimelineEntry>[];
  final expiryClock = TimelineClock();
  final cache = <String, Uint8List>{};
  final mic = GlobalKey<VoiceInputState>();
  late final player = VoicePlayerEngine(_nextVoice, () {
    if (mounted) notice(context, 'Запись недоступна');
  });

  VoiceItem _voice(TimelineEntry row) => (
    id: row.seq,
    meta: row.payload.media.voice,
    load: () => _download(row.payload.media),
  );

  VoiceItem? _nextVoice(int id) {
    final index = entries.indexWhere((e) => e.seq == id);
    if (!mounted || index <= 0) return null;
    final row = entries[index - 1];
    if (!row.payload.media.hasVoice() ||
        fading.contains(row.seq) ||
        row.expires <= expiryClock.now)
      return null;
    return _voice(row);
  }

  Future<void> stopAudio() async {
    player.stop();
    await mic.currentState?.cancel();
  }

  final fading = <int>{};
  List<String> notes = [];
  late final peer = widget.id.isEmpty
      ? null
      : ConfirmedPeer(base64Decode(widget.id));
  String? reply;
  bool busy = false, loading = false, more = true, dirty = false;
  int ttl = 604800;
  Timer? expiry;
  SanitizedImage? photo;
  @override
  void initState() {
    super.initState();
    _load();
    scroll.addListener(_scroll);
  }

  void _scroll() {
    if (more && !loading && scroll.position.extentAfter < 180)
      _load(older: true);
  }

  Future<void> _load({bool older = false}) async {
    if (loading) {
      if (!older) dirty = true;
      return;
    }
    loading = true;
    try {
      final db = ref.read(databaseProvider);
      if (peer == null) {
        final list = await db.notes();
        if (mounted) setState(() => notes = list);
        more = false;
        return;
      }
      final list = await db.page(
        peer!.pair,
        before: older && entries.isNotEmpty ? entries.last.seq : 0,
      );
      if (!mounted) return;
      setState(() {
        if (older) {
          entries.addAll(list);
          more = list.length == 50;
        } else {
          if (list.length < 50) {
            entries.clear();
            more = false;
          } else {
            entries.removeWhere((e) => e.seq >= list.last.seq);
            more = true;
          }
          entries.insertAll(0, list);
        }
        final now = expiryClock.now;
        entries.removeWhere((row) {
          if (row.expires > now) return false;
          _evict(row);
          return true;
        });
      });
      _schedule();
    } catch (_) {
      if (mounted) notice(context, 'История недоступна');
    } finally {
      loading = false;
      if (mounted && dirty) {
        dirty = false;
        _load();
      }
    }
  }

  void _schedule() {
    expiry?.cancel();
    if (entries.isEmpty) return;
    final end = entries.map((e) => e.expires).reduce((a, b) => a < b ? a : b);
    expiry = Timer(
      Duration(milliseconds: end - expiryClock.now - 220),
      () async {
        if (!mounted) return;
        setState(
          () => fading.addAll(
            entries.where((e) => e.expires <= end).map((e) => e.seq),
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 220));
        if (!mounted) return;
        setState(() {
          for (final e in entries.where((e) => fading.contains(e.seq))) {
            _evict(e);
          }
          entries.removeWhere((e) => fading.contains(e.seq));
          fading.clear();
          reply = null;
        });
        _schedule();
      },
    );
  }

  void _evict(TimelineEntry row) {
    if (player.current == row.seq) player.stop();
    if (row.payload.hasMedia()) {
      _forget(base64Encode(row.payload.media.mediaId));
    }
  }

  void update(DecryptedPayload payload) {
    if (payload.hasDestruct()) {
      final id = base64Encode(payload.destruct.messageId);
      setState(
        () => entries.removeWhere((e) {
          if (!e.sent && base64Encode(e.payload.messageId) == id) {
            _evict(e);
            return true;
          }
          return false;
        }),
      );
    }
    _load();
  }

  ImageProvider _preview(Uint8List bytes) =>
      ResizeImage(MemoryImage(bytes), width: 560);

  void _forget(String id) {
    final bytes = cache.remove(id);
    if (bytes == null) return;
    _preview(bytes).evict().ignore();
    secureZero(bytes);
  }

  void _remember(MediaKeyDescriptor d, Uint8List bytes) {
    if (cache.length >= 4) _forget(cache.keys.first);
    cache[base64Encode(d.mediaId)] = bytes;
  }

  Future<Uint8List> _download(MediaKeyDescriptor d) async {
    final known = cache[base64Encode(d.mediaId)];
    if (known != null) return known;
    final bytes = await Download(d).resume(ref.read(messagesProvider).relay);
    if (!mounted ||
        !entries.any(
          (row) =>
              base64Encode(row.payload.media.mediaId) ==
              base64Encode(d.mediaId),
        )) {
      secureZero(bytes);
      throw StateError('Expired');
    }
    _remember(d, bytes);
    return bytes;
  }

  Future<void> _view(MediaKeyDescriptor d) async {
    try {
      if (!d.metadataStripped) throw const FormatException();
      final bytes = await _download(d);
      if (mounted) await openPage(context, RamPhoto(bytes));
    } catch (_) {
      if (mounted) notice(context, 'Фото недоступно');
    }
  }

  void _clearPhoto() {
    final current = photo;
    if (current != null) MemoryImage(current.bytes).evict().ignore();
    photo = null;
  }

  Future<void> _attach() async {
    if (busy) return;
    setState(() => busy = true);
    try {
      final file = await openFile(
        acceptedTypeGroups: const [
          XTypeGroup(
            label: 'Фото',
            extensions: ['png', 'jpg', 'jpeg', 'webp'],
            mimeTypes: ['image/png', 'image/jpeg', 'image/webp'],
            uniformTypeIdentifiers: ['public.image'],
          ),
        ],
      );
      if (!mounted || file == null) return;
      if (await file.length() > 32 << 20) throw const FormatException();
      final clean = await const MediaSanitizer().sanitize(
        await file.readAsBytes(),
      );
      if (mounted) setState(() => photo = clean);
    } catch (_) {
      if (mounted)
        notice(
          context,
          'Не удалось очистить фото. Выберите JPEG, PNG или WebP до 32 МБ.',
        );
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> send([VoiceClip? clip]) async {
    if (busy) {
      if (clip != null) secureZero(clip.bytes);
      return;
    }
    var retained = false;
    final clean = photo, text = draft.text.trim();
    if (text.isEmpty && clean == null && clip == null) return;
    setState(() => busy = true);
    try {
      final engine = ref.read(messagesProvider),
          service = ref.read(mediaProvider);
      final duration = Duration(seconds: ttl);
      if (peer == null) {
        await widget.profile.db.addNote(text);
      } else if (clip != null || clean != null) {
        final upload = clip != null
            ? await service.prepareVoice(
                const Uuid().v4obj().toBytes(),
                clip.bytes,
                clip.meta,
              )
            : await service.prepareClean(clean!);
        if (!mounted) return;
        await upload.resume(engine.relay);
        if (!mounted) return;
        await engine.media(peer!, upload.descriptor, ttl: duration);
        if (!mounted) return;
        _remember(upload.descriptor, clip?.bytes ?? clean!.bytes);
        retained = true;
        _clearPhoto();
      } else {
        await engine.text(
          peer!,
          reply == null ? text : '> $reply\n$text',
          ttl: duration,
        );
      }
      if (!mounted) return;
      widget.profile.sounds.emit(clip == null ? UiCue.send : UiCue.sentVoice);
      if (clean == null && clip == null) {
        draft.clear();
        reply = null;
      }
      await _load();
      if (mounted && scroll.hasClients) scroll.jumpTo(0);
    } catch (_) {
      if (mounted)
        notice(
          context,
          'Не удалось отправить. Для первого сообщения и медиа нужен сервер.',
        );
    } finally {
      if (clip != null && !retained) secureZero(clip.bytes);
      if (mounted) setState(() => busy = false);
    }
  }

  String _label(DecryptedPayload p) => p.hasText()
      ? p.text
      : p.media.hasVoice()
      ? 'Голосовое сообщение'
      : 'Фото';
  void _reply(TimelineEntry row) {
    setState(() => reply = _label(row.payload).characters.take(96).toString());
    input.requestFocus();
  }

  Future<void> _menu(TimelineEntry row) async {
    final choice = await showModalBottomSheet<int>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.reply),
              title: const Text('Ответить'),
              onTap: () => Navigator.pop(ctx, 1),
            ),
            if (row.payload.hasText())
              ListTile(
                leading: const Icon(Icons.copy),
                title: const Text('Копировать текст'),
                onTap: () => Navigator.pop(ctx, 2),
              ),
            if (row.sent)
              ListTile(
                leading: const Icon(Icons.delete_outline),
                title: const Text('Отозвать сообщение'),
                onTap: () => Navigator.pop(ctx, 3),
              ),
          ],
        ),
      ),
    );
    if (!mounted) return;
    if (choice == 1) _reply(row);
    if (choice == 2) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Скопировать в системный буфер?'),
          content: const Text(
            'Текст может сохраниться в истории буфера обмена и стать доступным другим приложениям.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Отмена'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Копировать'),
            ),
          ],
        ),
      );
      if (mounted && confirmed == true) {
        await Clipboard.setData(ClipboardData(text: row.payload.text));
      }
    }
    if (choice == 3 && mounted) {
      try {
        await ref.read(messagesProvider).destroy(peer!, row.payload.messageId);
        if (!mounted) return;
        setState(() => fading.add(row.seq));
        await Future<void>.delayed(const Duration(milliseconds: 220));
        if (mounted) {
          setState(() {
            entries.removeWhere((e) => e.seq == row.seq);
            fading.remove(row.seq);
            _evict(row);
          });
          _schedule();
        }
      } catch (_) {
        if (mounted) notice(context, 'Не удалось отозвать');
      }
    }
  }

  Future<void> _verify() async {
    try {
      final number = await ref.read(identityProvider).safetyNumber(peer!.pair);
      if (mounted)
        await openPage(
          context,
          SheetPage('PQXDH Verified', [
            const EmptyState(
              'verify',
              'Сверка ключей',
              'Сравните отпечаток и все цифры',
            ),
            Center(child: SafetyGridWidget(number)),
            SelectableText(number),
          ]),
        );
    } catch (_) {
      if (mounted) notice(context, 'Отпечаток недоступен');
    }
  }

  Widget _bubble(BuildContext context, int index) {
    if (peer == null)
      return Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: MessageBubble(sent: true, child: Text(notes[index])),
      );
    final e = entries[index], p = e.payload, sent = e.sent;
    // Only show photos already sent from this session. Never fetch media
    // or decode untrusted incoming files as a side effect of scrolling.
    final photoBytes =
        sent && p.hasMedia() && !p.media.hasVoice() && p.media.metadataStripped
        ? cache[base64Encode(p.media.mediaId)]
        : null;
    final above = index + 1 < entries.length && entries[index + 1].sent == sent,
        below = index > 0 && entries[index - 1].sent == sent;
    final time = DateTime.fromMillisecondsSinceEpoch(e.expires);
    final theme = Theme.of(context);
    return Dismissible(
      key: ValueKey(e.seq),
      direction: DismissDirection.startToEnd,
      background: const Align(
        alignment: Alignment.centerLeft,
        child: Icon(Icons.reply),
      ),
      confirmDismiss: (_) async {
        widget.profile.sounds.emit(UiCue.reply);
        _reply(e);
        return false;
      },
      child: Align(
        alignment: sent ? Alignment.centerRight : Alignment.centerLeft,
        child: GestureDetector(
          onLongPress: () => _menu(e),
          onSecondaryTap: () => _menu(e),
          child: Container(
            margin: EdgeInsets.only(bottom: below ? 3 : 12),
            constraints: BoxConstraints(
              maxWidth: (MediaQuery.sizeOf(context).width * .78).clamp(
                200,
                510,
              ),
            ),
            child: MessageBubble(
              sent: sent,
              joinsAbove: above,
              joinsBelow: below,
              vanishing: fading.contains(e.seq),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (p.hasText())
                    MessageText(p.text)
                  else if (p.media.hasVoice())
                    VoiceMessageWidget(_voice(e), player)
                  else ...[
                    if (photoBytes != null)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(10),
                          child: GestureDetector(
                            onTap: () => _view(p.media),
                            child: Image(
                              image: _preview(photoBytes),
                              width: 278,
                              height: 132,
                              fit: BoxFit.cover,
                              semanticLabel: 'Открыть фото',
                            ),
                          ),
                        ),
                      )
                    else
                      TextButton.icon(
                        onPressed: () => _view(p.media),
                        icon: const Icon(Icons.image_outlined),
                        label: const Text('Открыть фото'),
                      ),
                    if (sent && p.media.metadataStripped) const MetadataBadge(),
                  ],
                  const SizedBox(height: 4),
                  Text(
                    '◷  до ${time.day}.${time.month}  ${TimeOfDay.fromDateTime(time).format(context)}',
                    style: theme.textTheme.labelSmall,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    scroll.dispose();
    expiry?.cancel();
    draft.dispose();
    input.dispose();
    _clearPhoto();
    player.dispose();
    for (final key in cache.keys.toList()) {
      _forget(key);
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final count = peer == null ? notes.length : entries.length;
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          tooltip: 'Закрыть',
          onPressed: widget.back,
          icon: const Icon(Icons.arrow_back),
        ),
        titleSpacing: 0,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              peer == null ? 'Заметки' : widget.profile.contacts[widget.id]!,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.titleMedium,
            ),
            if (peer != null)
              InkWell(
                onTap: _verify,
                child: Text(
                  '✓ PQXDH Verified',
                  style: theme.textTheme.labelSmall!.copyWith(
                    color: theme.colorScheme.secondary,
                  ),
                ),
              ),
          ],
        ),
        actions: [
          if (peer != null) ...[
            IconButton(
              tooltip: 'Позвонить',
              onPressed: () => widget.call(peer!),
              icon: const Icon(Icons.call_outlined),
            ),
            PopupMenuButton<int>(
              tooltip: 'Самоуничтожение',
              icon: const Icon(Icons.timer_outlined),
              initialValue: ttl,
              onSelected: (n) => setState(() => ttl = n),
              itemBuilder: (_) => [
                for (final v in const {
                  60: '1 минута',
                  3600: '1 час',
                  86400: '1 день',
                  604800: '7 дней',
                }.entries)
                  PopupMenuItem(value: v.key, child: Text(v.value)),
              ],
            ),
          ],
          IconButton(
            tooltip: 'Заблокировать',
            onPressed: widget.lock,
            icon: const Icon(Icons.lock_outline),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: count == 0
                  ? EmptyState(
                      'chat',
                      peer == null ? 'Личные заметки' : 'Начните диалог',
                      peer == null
                          ? 'Заметки остаются в хранилище'
                          : 'Ключи собеседника подтверждены',
                    )
                  : ListView.builder(
                      controller: scroll,
                      reverse: true,
                      padding: const EdgeInsets.fromLTRB(20, 16, 20, 10),
                      itemCount: count,
                      itemBuilder: _bubble,
                    ),
            ),
            if (reply != null)
              ListTile(
                leading: const Icon(Icons.reply),
                title: Text(
                  reply!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: IconButton(
                  onPressed: () => setState(() => reply = null),
                  icon: const Icon(Icons.close),
                ),
              ),
            if (photo != null)
              ListTile(
                leading: Image.memory(
                  photo!.bytes,
                  width: 56,
                  height: 56,
                  fit: BoxFit.cover,
                ),
                title: const MetadataBadge(),
                trailing: IconButton(
                  onPressed: busy ? null : () => setState(_clearPhoto),
                  icon: const Icon(Icons.close),
                ),
              ),
            if (busy) const LinearProgressIndicator(),
            Padding(
              padding: const EdgeInsets.fromLTRB(6, 6, 6, 12),
              child: Row(
                children: [
                  if (peer != null && photo == null)
                    IconButton(
                      tooltip: 'Фото',
                      onPressed: busy ? null : _attach,
                      icon: const Icon(Icons.add_photo_alternate_outlined),
                    ),
                  Expanded(
                    child: TextField(
                      focusNode: input,
                      controller: draft,
                      enabled: !busy,
                      minLines: 1,
                      maxLines: 4,
                      autocorrect: false,
                      enableSuggestions: false,
                      decoration: InputDecoration(
                        hintText: peer == null ? 'Записать…' : 'Сообщение…',
                      ),
                    ),
                  ),
                  ValueListenableBuilder(
                    valueListenable: draft,
                    builder: (_, value, child) =>
                        peer != null &&
                            value.text.trim().isEmpty &&
                            photo == null
                        ? VoiceInput(
                            send,
                            player.stop,
                            widget.profile.sounds,
                            key: mic,
                          )
                        : IconButton(
                            tooltip: 'Отправить',
                            enableFeedback: false,
                            onPressed: busy ? null : send,
                            icon: Icon(
                              peer == null ? Icons.add : Icons.send_rounded,
                            ),
                          ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
