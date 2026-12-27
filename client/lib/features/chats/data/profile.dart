import 'package:flutter/foundation.dart' show kIsWeb;

import 'dart:convert';

import '../../../core/audio/ui_sound_engine.dart';
import '../../../core/crypto/pqxdh.dart';
import '../../../core/network/bootstrap.dart';
import '../../../core/storage/secure_db.dart';
import '../../../core/storage/vault_container.dart';
import '../../../generated/bridge.pb.dart';
import '../../calls/data/call_engine.dart';

class Profile {
  final VaultContainer? vault;
  final SecureDb db;
  final bool decoy;
  final Map<String, dynamic> data, shell;
  final List<int> pair;
  late final sounds = UiSoundEngine(
    decoy ? SoundScope.decoy : SoundScope.primary,
    quiet: shell['quiet'] == true,
  );
  Profile(this.vault, this.db, this.decoy, this.data, this.shell, this.pair);
  String get name => data['name'] ?? 'Мои заметки';
  String get host => data['host'] ?? defaultServer;
  Map<String, String> get contacts =>
      Map<String, String>.from(data['contacts'] ?? {});
  Set<String> get pinned => Set<String>.from(data['pinned'] ?? []);
  ConfirmedPeer? resolve(List<int> pair) =>
      contacts.containsKey(base64Encode(pair)) ? ConfirmedPeer(pair) : null;
  bool get relay => data['relay'] != false;
  TurnAccount? get turn => !relay && (data['turnHost'] ?? '').isEmpty
      ? null
      : TurnAccount(
          data['turnHost'] ?? '',
          data['user'] ?? '',
          data['turnKey'] ?? '',
        );
  BridgeConfig get config => BridgeConfig(
    host: host,
    port: 443,
    utlsProfile: data['tls'] ?? 'chrome',
    accessKey: base64Decode(data['access'] ?? ''),
    pinnedSpkiSha256: base64Decode(data['pin'] ?? ''),
    echConfigList: data['ech'] == true
        ? base64Decode(data['config'] ?? '')
        : null,
  );
  Future<void> save(Map<String, dynamic> changes) async {
    final copy = {...data, ...changes}..removeWhere((k, v) => v == null);
    await db.saveProfile(copy);
    data
      ..clear()
      ..addAll(copy);
  }

  Future<void> appearance(String key, dynamic value) async {
    final next = {...shell, key: value};
    if (!kIsWeb) await vault!.saveShell(next);
    shell.addAll(next);
  }
}
