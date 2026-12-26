import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:record/record.dart';

import 'core/crypto/identity_manager.dart';
import 'core/crypto/pqxdh.dart';
import 'core/media/media_transfer_service.dart';
import 'core/network/bridge_manager.dart';
import 'core/network/local_mesh.dart';
import 'core/storage/vault_container.dart';
import 'core/storage/secure_db.dart';
import 'core/storage/decoy_activity_scheduler.dart';
import 'features/bridges/bridge_share_service.dart';
import 'features/chats/data/jittered_outbox.dart';
import 'features/chats/data/message_engine.dart';
import 'features/calls/data/call_engine.dart';

final vaultProvider = Provider.family<VaultContainer, String>(
  (ref, path) => VaultContainer(path),
);
final identityProvider = Provider((ref) => const IdentityManager());
final databaseProvider = Provider((ref) => const SecureDb());
final decoyProvider = Provider((ref) {
  final scheduler = DecoyActivityScheduler();
  ref.onDispose(scheduler.stop);
  return scheduler;
});
final bridgeShareProvider = Provider(
  (ref) => BridgeShareService(ref.watch(identityProvider)),
);
final routesProvider = Provider((ref) {
  final routes = BridgeManager();
  ref.onDispose(routes.dispose);
  return routes;
});
final routeStatusProvider = StreamProvider((ref) async* {
  final r = ref.watch(routesProvider);
  yield r.status;
  yield* r.changes;
});
final meshProvider = Provider((ref) {
  final mesh = LocalMesh();
  ref.onDispose(mesh.dispose);
  return mesh;
});
final outboxProvider = Provider(
  (ref) => JitteredOutbox(ref.watch(databaseProvider)),
);
final messagesProvider = Provider((ref) {
  final engine = MessageEngine(
    ref.watch(identityProvider),
    ref.watch(routesProvider),
    ref.watch(outboxProvider),
  );
  ref.onDispose(engine.dispose);
  return engine;
});
final eventsProvider = StreamProvider(
  (ref) => ref.watch(messagesProvider).events,
);
final mediaProvider = Provider((ref) => const MediaTransferService());
typedef CallOptions = ({
  ConfirmedPeer peer,
  TurnAccount? turn,
  bool relay,
  List<int>? callId,
});
final callProvider = Provider.autoDispose.family<CallEngine, CallOptions>((
  ref,
  args,
) {
  final call = CallEngine(
    ref.watch(messagesProvider),
    args.turn,
    args.peer,
    hideIp: args.relay,
    callId: args.callId,
  );
  ref.onDispose(call.close);
  return call;
});
final recorderProvider = Provider.autoDispose((ref) {
  final recorder = AudioRecorder();
  ref.onDispose(recorder.dispose);
  return recorder;
});
final levelsProvider = StreamProvider.autoDispose(
  (ref) => ref
      .watch(recorderProvider)
      .onAmplitudeChanged(const Duration(milliseconds: 80)),
);
