import 'dart:async';
import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:firebase_core/firebase_core.dart';
// ignore: depend_on_referenced_packages
import 'package:firebase_core_platform_interface/test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flash_ink/core/mock/mock_data_config.dart';
import 'package:flash_ink/core/widgets/flash_bottom_nav_bar.dart';
import 'package:flash_ink/features/messages/domain/models/message_thread.dart';
import 'package:flash_ink/features/messages/presentation/screens/chat_conversation_screen.dart';
import 'package:flash_ink/features/messages/presentation/screens/messages_screen.dart';
import 'package:flash_ink/models/artist_dashboard/booking_request.dart';
import 'package:flash_ink/models/nav_destination_item.dart';
import 'package:flash_ink/repositories/artist_dashboard_repository.dart';
import 'package:flash_ink/services/auth/dev_mock_user.dart';
import 'package:flash_ink/services/auth_service.dart';
import 'package:flash_ink/services/booking_sync_service.dart';
import 'package:flash_ink/widgets/artist_top_bar.dart';

/// Deterministic adversarial proxy around [FakeFirebaseFirestore] that:
/// 1. Enforces `firebase/firestore.rules` for `/chats/{threadId}` and
///    `/chats/{threadId}/messages/{messageId}` and records EVERY violation
///    (even if the caller swallows exceptions in a `try/catch`).
/// 2. Supports injectable per-path async gates ([Completer]) to trigger exact
///    interleavings and race conditions deterministically.
class AdversarialRuleFirestore extends Fake implements FirebaseFirestore {
  final FakeFirebaseFirestore inner;
  String? authUid;
  bool enforceRules;
  final List<String> ruleViolations = <String>[];
  final Map<String, int> writeCountsByPath = <String, int>{};
  final Map<String, Future<void> Function()> readGates =
      <String, Future<void> Function()>{};
  final Map<String, Future<void> Function()> writeGates =
      <String, Future<void> Function()>{};

  AdversarialRuleFirestore({
    FakeFirebaseFirestore? inner,
    this.authUid,
    this.enforceRules = true,
  }) : inner = inner ?? FakeFirebaseFirestore();

  static const Set<String> _immutableChatFields = <String>{
    'participants',
    'clientId',
    'artistId',
    'bookingId',
    'createdAt',
  };

  void _deny(String reason) {
    ruleViolations.add(reason);
    throw FirebaseException(
      plugin: 'cloud_firestore',
      code: 'permission-denied',
      message: reason,
    );
  }

  Future<void> _maybeGate(
    Map<String, Future<void> Function()> gates,
    String key,
  ) async {
    final gate = gates[key];
    if (gate != null) {
      await gate();
    }
  }

  bool _isValidUnreadValue(dynamic val) {
    if (val is FieldValue) return true;
    return val is int && val >= 0;
  }

  bool _isCanonicalParticipantThreadId(String threadId, String uid) {
    return RegExp('^dm_${RegExp.escape(uid)}_.+').hasMatch(threadId) ||
        RegExp('^dm_.+_${RegExp.escape(uid)}\$').hasMatch(threadId);
  }

  Future<void> checkChatGet(String threadId, Map<String, dynamic>? data) async {
    if (!enforceRules) return;
    if (authUid == null || authUid!.isEmpty) {
      _deny('chats/$threadId get denied: unauthenticated');
    }
    if (data == null) {
      if (!_isCanonicalParticipantThreadId(threadId, authUid!)) {
        _deny(
          'chats/$threadId get denied: resource == null and $authUid not in canonical threadId',
        );
      }
      return;
    }
    final participants = data['participants'];
    if (participants is! List || !participants.contains(authUid)) {
      _deny('chats/$threadId get denied: $authUid not in participants');
    }
  }

  Future<void> checkChatRead(String threadId, Map<String, dynamic>? data) async {
    if (!enforceRules) return;
    if (authUid == null || authUid!.isEmpty) {
      _deny('chats/$threadId read denied: unauthenticated');
    }
    if (data == null) {
      _deny('chats/$threadId read denied: missing document data');
    }
    final participants = data!['participants'];
    if (participants is! List || !participants.contains(authUid)) {
      _deny('chats/$threadId read denied: $authUid not in participants');
    }
  }

  Future<void> checkChatCreate(
    String threadId,
    Map<String, dynamic> data,
  ) async {
    if (!enforceRules) return;
    if (authUid == null || authUid!.isEmpty) {
      _deny('chats/$threadId create denied: unauthenticated');
    }
    if (data.keys.length > 50) {
      _deny('chats/$threadId create denied: exceeds 50 keys (${data.keys.length})');
    }
    final participants = data['participants'];
    if (participants is! List ||
        participants.length != 2 ||
        !participants.contains(authUid)) {
      _deny('chats/$threadId create denied: invalid participants $participants');
    }
    final clientId = data['clientId'];
    final artistId = data['artistId'];
    if (clientId is! String ||
        artistId is! String ||
        clientId.isEmpty ||
        artistId.isEmpty ||
        clientId == artistId ||
        !participants.contains(clientId) ||
        !participants.contains(artistId)) {
      _deny(
        'chats/$threadId create denied: distinct non-empty clientId/artistId must be inside participants',
      );
    }
    if (threadId.startsWith('dm_')) {
      final validGuest =
          threadId.startsWith('dm_guest_') && clientId == 'client_unknown';
      final expected = 'dm_${clientId}_$artistId';
      if (!validGuest && threadId != expected) {
        _deny(
          'chats/$threadId create denied: canonical ID hijack (expected $expected)',
        );
      }
    }
    for (final k in const ['clientUnreadCount', 'artistUnreadCount', 'unreadCount']) {
      if (data.containsKey(k) && !_isValidUnreadValue(data[k])) {
        _deny('chats/$threadId create denied: invalid $k=${data[k]}');
      }
    }
  }

  Future<void> checkChatUpdate(
    String threadId,
    Map<String, dynamic> existingData,
    Map<Object, Object?> patch,
  ) async {
    if (!enforceRules) return;
    if (authUid == null || authUid!.isEmpty) {
      _deny('chats/$threadId update denied: unauthenticated');
    }
    final participants = existingData['participants'];
    if (participants is! List || !participants.contains(authUid)) {
      _deny('chats/$threadId update denied: $authUid not in participants');
    }
    final resultingKeys = <String>{
      ...existingData.keys,
      ...patch.keys.map((k) => k.toString()),
    };
    if (resultingKeys.length > 50) {
      _deny('chats/$threadId update denied: exceeds 50 keys');
    }
    for (final entry in patch.entries) {
      final key = entry.key.toString();
      if (_immutableChatFields.contains(key)) {
        final oldVal = existingData[key];
        final newVal = entry.value;
        final changed = oldVal.toString() != newVal.toString();
        if (changed) {
          _deny('chats/$threadId update denied: immutable field $key modified');
        }
      }
      if ((key == 'clientUnreadCount' ||
              key == 'artistUnreadCount' ||
              key == 'unreadCount') &&
          !_isValidUnreadValue(entry.value)) {
        _deny('chats/$threadId update denied: invalid $key=${entry.value}');
      }
    }
  }

  void checkChatDelete(String threadId) {
    if (!enforceRules) return;
    _deny('chats/$threadId delete denied: allow delete: if false');
  }

  Future<void> checkMessageRead(String threadId) async {
    if (!enforceRules) return;
    if (authUid == null || authUid!.isEmpty) {
      _deny('chats/$threadId/messages read denied: unauthenticated');
    }
    final parent = await inner.collection('chats').doc(threadId).get();
    if (!parent.exists) {
      _deny('chats/$threadId/messages read denied: parent chat does not exist');
    }
    final participants = parent.data()?['participants'];
    if (participants is! List || !participants.contains(authUid)) {
      _deny('chats/$threadId/messages read denied: $authUid not participant');
    }
  }

  Future<void> checkMessageCreate(
    String threadId,
    String msgId,
    Map<String, dynamic> data,
    bool alreadyExists,
  ) async {
    if (!enforceRules) return;
    if (alreadyExists) {
      _deny('chats/$threadId/messages/$msgId update denied: allow update: if false');
    }
    if (authUid == null || authUid!.isEmpty) {
      _deny('chats/$threadId/messages/$msgId create denied: unauthenticated');
    }
    if (data.keys.length > 50) {
      _deny('chats/$threadId/messages/$msgId create denied: exceeds 50 keys');
    }
    final parent = await inner.collection('chats').doc(threadId).get();
    if (!parent.exists) {
      _deny('chats/$threadId/messages/$msgId create denied: parent chat does not exist');
    }
    final participants = parent.data()?['participants'];
    if (participants is! List || !participants.contains(authUid)) {
      _deny('chats/$threadId/messages/$msgId create denied: $authUid not participant');
    }
    if (data['senderId'] != authUid) {
      _deny(
        'chats/$threadId/messages/$msgId create denied: senderId=${data['senderId']} != authUid=$authUid',
      );
    }
  }

  void checkMessageModifyOrDelete(String threadId, String msgId, String op) {
    if (!enforceRules) return;
    _deny('chats/$threadId/messages/$msgId $op denied: allow update, delete: if false');
  }

  @override
  CollectionReference<Map<String, dynamic>> collection(String collectionPath) {
    return _AdversarialCollectionRef(
      this,
      inner.collection(collectionPath),
      collectionPath,
    );
  }

  @override
  DocumentReference<Map<String, dynamic>> doc(String documentPath) {
    final clean = documentPath.startsWith('/')
        ? documentPath.substring(1)
        : documentPath;
    return _AdversarialDocRef(this, inner.doc(clean), clean);
  }

  @override
  Future<T> runTransaction<T>(
    TransactionHandler<T> transactionHandler, {
    Duration timeout = const Duration(seconds: 30),
    int maxAttempts = 5,
  }) async {
    final tx = _AdversarialTransaction(this);
    final result = await transactionHandler(tx);
    await tx.commit();
    return result;
  }
}

class _AdversarialTransaction extends Fake implements Transaction {
  final AdversarialRuleFirestore root;
  bool _hasWrite = false;
  final List<Future<void> Function()> _pendingWrites = <Future<void> Function()>[];

  _AdversarialTransaction(this.root);

  @override
  Future<DocumentSnapshot<T>> get<T extends Object?>(
    DocumentReference<T> documentReference,
  ) {
    if (_hasWrite) {
      throw StateError('Transactions require all reads before writes.');
    }
    return documentReference.get();
  }

  @override
  Transaction set<T>(
    DocumentReference<T> documentReference,
    T data, [
    SetOptions? options,
  ]) {
    _hasWrite = true;
    _pendingWrites.add(() => documentReference.set(data, options));
    return this;
  }

  @override
  Transaction update(
    DocumentReference<Object?> documentReference,
    Map<Object, Object?> data,
  ) {
    _hasWrite = true;
    _pendingWrites.add(() => documentReference.update(data));
    return this;
  }

  @override
  Transaction delete(DocumentReference<Object?> documentReference) {
    _hasWrite = true;
    _pendingWrites.add(() => documentReference.delete());
    return this;
  }

  Future<void> commit() async {
    for (final w in _pendingWrites) {
      await w();
    }
  }
}

// ignore: subtype_of_sealed_class
class _AdversarialCollectionRef extends Fake
    implements CollectionReference<Map<String, dynamic>> {
  final AdversarialRuleFirestore root;
  final CollectionReference<Map<String, dynamic>> inner;
  @override
  final String path;

  _AdversarialCollectionRef(this.root, this.inner, this.path);

  @override
  DocumentReference<Map<String, dynamic>> doc([String? id]) {
    final d = inner.doc(id);
    return _AdversarialDocRef(root, d, '$path/${d.id}');
  }

  @override
  Query<Map<String, dynamic>> where(
    Object field, {
    Object? isEqualTo,
    Object? isNotEqualTo,
    Object? isLessThan,
    Object? isLessThanOrEqualTo,
    Object? isGreaterThan,
    Object? isGreaterThanOrEqualTo,
    Object? arrayContains,
    Iterable<Object?>? arrayContainsAny,
    Iterable<Object?>? whereIn,
    Iterable<Object?>? whereNotIn,
    bool? isNull,
  }) {
    final q = inner.where(
      field,
      isEqualTo: isEqualTo,
      isNotEqualTo: isNotEqualTo,
      isLessThan: isLessThan,
      isLessThanOrEqualTo: isLessThanOrEqualTo,
      isGreaterThan: isGreaterThan,
      isGreaterThanOrEqualTo: isGreaterThanOrEqualTo,
      arrayContains: arrayContains,
      arrayContainsAny: arrayContainsAny,
      whereIn: whereIn,
      whereNotIn: whereNotIn,
      isNull: isNull,
    );
    return _AdversarialQuery(
      root,
      q,
      path,
      queryKey: '$path?${field.toString()}=${arrayContains ?? isEqualTo ?? ''}',
    );
  }

  @override
  Future<QuerySnapshot<Map<String, dynamic>>> get([GetOptions? options]) async {
    await root._maybeGate(root.readGates, path);
    final segments = path.split('/');
    if (segments.length == 3 &&
        segments[0] == 'chats' &&
        segments[2] == 'messages') {
      await root.checkMessageRead(segments[1]);
    }
    return inner.get(options);
  }

  @override
  Stream<QuerySnapshot<Map<String, dynamic>>> snapshots({
    bool includeMetadataChanges = false,
    ListenSource source = ListenSource.defaultSource,
  }) {
    return inner.snapshots(
      includeMetadataChanges: includeMetadataChanges,
      source: source,
    );
  }
}

// ignore: subtype_of_sealed_class
class _AdversarialQuery extends Fake implements Query<Map<String, dynamic>> {
  final AdversarialRuleFirestore root;
  final Query<Map<String, dynamic>> inner;
  final String collectionPath;
  final String queryKey;

  _AdversarialQuery(
    this.root,
    this.inner,
    this.collectionPath, {
    required this.queryKey,
  });

  @override
  Future<QuerySnapshot<Map<String, dynamic>>> get([GetOptions? options]) async {
    await root._maybeGate(root.readGates, queryKey);
    await root._maybeGate(root.readGates, collectionPath);
    final snap = await inner.get(options);
    if (collectionPath == 'chats') {
      for (final d in snap.docs) {
        await root.checkChatRead(d.id, d.data());
      }
    }
    return snap;
  }

  @override
  Stream<QuerySnapshot<Map<String, dynamic>>> snapshots({
    bool includeMetadataChanges = false,
    ListenSource source = ListenSource.defaultSource,
  }) {
    return inner.snapshots(
      includeMetadataChanges: includeMetadataChanges,
      source: source,
    );
  }
}

// ignore: subtype_of_sealed_class
class _AdversarialDocRef extends Fake
    implements DocumentReference<Map<String, dynamic>> {
  final AdversarialRuleFirestore root;
  final DocumentReference<Map<String, dynamic>> inner;
  @override
  final String path;

  _AdversarialDocRef(this.root, this.inner, this.path);

  @override
  String get id => inner.id;

  @override
  CollectionReference<Map<String, dynamic>> collection(String collectionPath) {
    return _AdversarialCollectionRef(
      root,
      inner.collection(collectionPath),
      '$path/$collectionPath',
    );
  }

  @override
  Future<DocumentSnapshot<Map<String, dynamic>>> get([
    GetOptions? options,
  ]) async {
    await root._maybeGate(root.readGates, path);
    final snap = await inner.get(options);
    final segments = path.split('/');
    if (segments.length == 2 && segments[0] == 'chats') {
      await root.checkChatGet(segments[1], snap.exists ? snap.data() : null);
    } else if (segments.length == 4 &&
        segments[0] == 'chats' &&
        segments[2] == 'messages') {
      await root.checkMessageRead(segments[1]);
    }
    return snap;
  }

  @override
  Future<void> set(Map<String, dynamic> data, [SetOptions? options]) async {
    await root._maybeGate(root.writeGates, path);
    final segments = path.split('/');
    if (segments.length == 2 && segments[0] == 'chats') {
      final existing = await inner.get();
      if (!existing.exists) {
        await root.checkChatCreate(segments[1], data);
      } else {
        await root.checkChatUpdate(
          segments[1],
          existing.data() ?? const <String, dynamic>{},
          data,
        );
      }
    } else if (segments.length == 4 &&
        segments[0] == 'chats' &&
        segments[2] == 'messages') {
      final existing = await inner.get();
      await root.checkMessageCreate(
        segments[1],
        segments[3],
        data,
        existing.exists,
      );
    }
    root.writeCountsByPath[path] = (root.writeCountsByPath[path] ?? 0) + 1;
    return inner.set(data, options);
  }

  @override
  Future<void> update(Map<Object, Object?> data) async {
    await root._maybeGate(root.writeGates, path);
    final segments = path.split('/');
    if (segments.length == 2 && segments[0] == 'chats') {
      final existing = await inner.get();
      if (!existing.exists) {
        throw FirebaseException(
          plugin: 'cloud_firestore',
          code: 'not-found',
          message: 'Document $path does not exist',
        );
      }
      await root.checkChatUpdate(
        segments[1],
        existing.data() ?? const <String, dynamic>{},
        data,
      );
    } else if (segments.length == 4 &&
        segments[0] == 'chats' &&
        segments[2] == 'messages') {
      root.checkMessageModifyOrDelete(segments[1], segments[3], 'update');
    }
    root.writeCountsByPath[path] = (root.writeCountsByPath[path] ?? 0) + 1;
    return inner.update(data);
  }

  @override
  Future<void> delete() async {
    final segments = path.split('/');
    if (segments.length == 2 && segments[0] == 'chats') {
      root.checkChatDelete(segments[1]);
    } else if (segments.length == 4 &&
        segments[0] == 'chats' &&
        segments[2] == 'messages') {
      root.checkMessageModifyOrDelete(segments[1], segments[3], 'delete');
    }
    return inner.delete();
  }
}

DevMockUser _mockDevUser(String uid, {String? displayName, String? photoURL}) =>
    DevMockUser(uid: uid, displayName: displayName ?? 'Test User', photoURL: photoURL);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setupFirebaseCoreMocks();

  setUpAll(() async {
    await Firebase.initializeApp();
  });

  setUp(() {
    MockDataConfig.debugOverride = false;
    BookingSyncService.enableCloudWrites = true;
    AuthService.devMockUser = null;
    BookingSyncService.resetSyncState();
    ArtistDashboardRepository.resetMockData();
  });

  tearDown(() {
    AuthService.devMockUser = null;
    BookingSyncService.resetSyncState();
    BookingSyncService.enableCloudWrites = true;
    MockDataConfig.resetDebugOverride();
  });

  // ===========================================================================
  // A. RACE CONDITIONS
  // ===========================================================================
  group('A. Adversarial Race Conditions', () {
    test(
      'concurrent legacy backfill NEVER wipes out a new message or resurrects read state written mid-migration',
      () async {
        final rawDb = FakeFirebaseFirestore();
        const clientUid = 'client_race_1';
        const artistUid = 'artist_race_1';
        final canonicalId = MessageThread.canonicalThreadId(
          clientId: clientUid,
          artistId: artistUid,
        );

        final t1 = DateTime(2026, 11, 10, 10, 0);
        final t2 = DateTime(2026, 11, 10, 11, 0);
        final t3 = DateTime(2026, 11, 10, 12, 0);

        // Seed 2 legacy duplicate docs before migration
        await rawDb.collection('chats').doc('thread_booking_R1').set({
          'id': 'thread_booking_R1',
          'clientId': clientUid,
          'artistId': artistUid,
          'clientName': 'Race Client',
          'artistName': 'Race Artist',
          'studioName': 'Race Studio',
          'participants': [clientUid, artistUid],
          'lastMessage': 'Legacy 1',
          'lastMessageTime': t1.toIso8601String(),
          'unreadCount': 1,
          'messages': [
            {
              'id': 'm_leg_1',
              'senderId': artistUid,
              'senderName': 'Race Artist',
              'text': 'Legacy 1',
              'timestamp': t1.toIso8601String(),
              'isFromArtist': true,
              'type': 'text',
            },
          ],
        });
        await rawDb.collection('chats').doc('thread_custom_R2').set({
          'id': 'thread_custom_R2',
          'clientId': clientUid,
          'artistId': artistUid,
          'clientName': 'Race Client',
          'artistName': 'Race Artist',
          'studioName': 'Race Studio',
          'participants': [clientUid, artistUid],
          'lastMessage': 'Legacy 2',
          'lastMessageTime': t2.toIso8601String(),
          'unreadCount': 1,
          'messages': [
            {
              'id': 'm_leg_2',
              'senderId': artistUid,
              'senderName': 'Race Artist',
              'text': 'Legacy 2',
              'timestamp': t2.toIso8601String(),
              'isFromArtist': true,
              'type': 'text',
            },
          ],
        });

        // Pause Device A's hydration RIGHT BEFORE canonical backfill (during artist avatar lookup)
        final pauseArtistLookup = Completer<void>();
        final artistLookupStarted = Completer<void>();
        final deviceADb = AdversarialRuleFirestore(
          inner: rawDb,
          authUid: clientUid,
        );
        deviceADb.readGates['artists/$artistUid'] = () async {
          if (!artistLookupStarted.isCompleted) {
            artistLookupStarted.complete();
          }
          await pauseArtistLookup.future;
        };

        AuthService.devMockUser = _mockDevUser(clientUid);

        // Start Device A hydration (will pause mid-consolidation before writing canonical doc)
        final deviceAFuture = BookingSyncService.hydrateClientDataFromCloud(
          clientUid,
          firestore: deviceADb,
        );
        await artistLookupStarted.future;

        // While Device A is paused mid-migration, Device B (or a Cloud Function) creates
        // the canonical doc with a brand-new message m_live_3 AND client has read everything!
        await rawDb.collection('chats').doc(canonicalId).set({
          'id': canonicalId,
          'clientId': clientUid,
          'artistId': artistUid,
          'clientName': 'Race Client',
          'artistName': 'Race Artist',
          'studioName': 'Race Studio',
          'participants': [clientUid, artistUid],
          'lastMessage': 'Brand new message written mid-migration!',
          'lastMessageTime': t3.toIso8601String(),
          'unreadCount': 0,
          'clientUnreadCount': 0,
          'artistUnreadCount': 1,
          'clientLastReadAt': t3.add(const Duration(seconds: 5)).toIso8601String(),
          'createdAt': t1.toIso8601String(),
          'messages': [
            {
              'id': 'm_live_3',
              'senderId': clientUid,
              'senderName': 'Race Client',
              'text': 'Brand new message written mid-migration!',
              'timestamp': t3.toIso8601String(),
              'isFromArtist': false,
              'type': 'text',
            },
          ],
        });

        // Unblock Device A to finish its canonical backfill!
        pauseArtistLookup.complete();
        await deviceAFuture;

        final canonicalDoc =
            (await rawDb.collection('chats').doc(canonicalId).get()).data()!;
        final persistedIds = (canonicalDoc['messages'] as List)
            .map((m) => (m as Map)['id'].toString())
            .toSet();

        // MUST preserve m_live_3 AND merge m_leg_1 + m_leg_2 without losing any message!
        expect(persistedIds, containsAll(['m_leg_1', 'm_leg_2', 'm_live_3']));
        expect(canonicalDoc['lastMessage'], 'Brand new message written mid-migration!');
        // Client already read through t3+5s -> Device A's stale pre-migration unread count MUST NOT resurrect!
        expect(canonicalDoc['clientUnreadCount'], 0);
        expect(deviceADb.ruleViolations, isEmpty);
      },
    );

    test(
      'rapid-fire concurrent sends (10 burst messages from both sides) lose ZERO messages and track exact unread counts',
      () async {
        final db = AdversarialRuleFirestore(authUid: 'client_burst');
        const clientUid = 'client_burst';
        const artistUid = 'artist_burst';
        final threadId = MessageThread.canonicalThreadId(
          clientId: clientUid,
          artistId: artistUid,
        );

        final t0 = DateTime(2026, 11, 20, 9, 0);
        final seed = MessageThread(
          id: threadId,
          clientId: clientUid,
          artistId: artistUid,
          clientName: 'Burst Client',
          artistName: 'Burst Artist',
          artistAvatar: '',
          studioName: 'Burst Studio',
          lastMessage: 'Start',
          lastMessageTime: t0,
        );
        MessageThread.addThread(seed);
        AuthService.devMockUser = _mockDevUser(clientUid);
        await BookingSyncService.syncChatThreadToCloud(
          seed,
          clientId: clientUid,
          artistId: artistUid,
          firestore: db,
        );

        // Fire 5 concurrent client messages WITHOUT awaiting in between
        final clientFutures = <Future<void>>[];
        for (int i = 0; i < 5; i++) {
          clientFutures.add(
            BookingSyncService.appendAndSyncChatMessage(
              threadId: threadId,
              message: ChatMessage(
                id: 'burst_c_$i',
                senderId: clientUid,
                senderName: 'Burst Client',
                text: 'Client msg $i',
                timestamp: t0.add(Duration(milliseconds: 10 + i)),
                isFromArtist: false,
              ),
              firestore: db,
            ),
          );
        }
        await Future.wait(clientFutures);

        final afterClientBurst =
            (await db.inner.collection('chats').doc(threadId).get()).data()!;
        expect((afterClientBurst['messages'] as List).length, 5);
        expect(afterClientBurst['clientUnreadCount'], 0);
        expect(afterClientBurst['artistUnreadCount'], 5);

        // Switch auth to artist and fire 5 concurrent replies via syncChatThreadToCloud / appendAndSyncChatMessage
        db.authUid = artistUid;
        AuthService.devMockUser = _mockDevUser(artistUid);
        final artistFutures = <Future<void>>[];
        for (int i = 0; i < 5; i++) {
          artistFutures.add(
            BookingSyncService.appendAndSyncChatMessage(
              threadId: threadId,
              message: ChatMessage(
                id: 'burst_a_$i',
                senderId: artistUid,
                senderName: 'Burst Artist',
                text: 'Artist reply $i',
                timestamp: t0.add(Duration(milliseconds: 100 + i)),
                isFromArtist: true,
              ),
              firestore: db,
            ),
          );
        }
        await Future.wait(artistFutures);

        final afterArtistBurst =
            (await db.inner.collection('chats').doc(threadId).get()).data()!;
        expect((afterArtistBurst['messages'] as List).length, 10);
        expect(afterArtistBurst['artistUnreadCount'], 0);
        expect(afterArtistBurst['clientUnreadCount'], 5);
        expect(db.ruleViolations, isEmpty);
      },
    );

    test(
      'idempotent duplicate sends of the same message ID NEVER double-increment recipient unread counts',
      () async {
        final db = AdversarialRuleFirestore(authUid: 'client_dup');
        AuthService.devMockUser = _mockDevUser('client_dup');
        const clientUid = 'client_dup';
        const artistUid = 'artist_dup';
        final threadId = MessageThread.canonicalThreadId(
          clientId: clientUid,
          artistId: artistUid,
        );
        final t0 = DateTime(2026, 11, 20, 10, 0);

        final msg = ChatMessage(
          id: 'idempotent_msg_1',
          senderId: clientUid,
          senderName: 'Dup Client',
          text: 'Hello once!',
          timestamp: t0,
          isFromArtist: false,
        );

        // Post same message twice via postToCanonicalThread
        BookingSyncService.postToCanonicalThread(
          artistId: artistUid,
          clientId: clientUid,
          clientName: 'Dup Client',
          artistName: 'Dup Artist',
          artistAvatar: '',
          studioName: 'Dup Studio',
          messages: [msg],
          initiatedByArtist: false,
          firestore: db,
        );
        await Future<void>.delayed(const Duration(milliseconds: 20));

        BookingSyncService.postToCanonicalThread(
          artistId: artistUid,
          clientId: clientUid,
          clientName: 'Dup Client',
          artistName: 'Dup Artist',
          artistAvatar: '',
          studioName: 'Dup Studio',
          messages: [msg],
          initiatedByArtist: false,
          firestore: db,
        );
        await Future<void>.delayed(const Duration(milliseconds: 20));

        // Also retry via appendAndSyncChatMessage with the exact same ID
        await BookingSyncService.appendAndSyncChatMessage(
          threadId: threadId,
          message: msg,
          firestore: db,
        );

        expect(MessageThread.liveThreads.length, 1);
        expect(MessageThread.liveThreads.first.messages.length, 1);
        expect(MessageThread.liveThreads.first.artistUnreadCount, 1);
        expect(MessageThread.liveThreads.first.clientUnreadCount, 0);

        final doc =
            (await db.inner.collection('chats').doc(threadId).get()).data()!;
        expect((doc['messages'] as List).length, 1);
        expect(doc['artistUnreadCount'], 1);
        expect(doc['clientUnreadCount'], 0);
        expect(db.ruleViolations, isEmpty);
      },
    );

    test(
      'delayed markThreadAsRead(readAt: T1) NEVER erases unread count of a newer message arriving at T2 > T1',
      () async {
        final rawDb = FakeFirebaseFirestore();
        const clientUid = 'client_delay';
        const artistUid = 'artist_delay';
        final threadId = MessageThread.canonicalThreadId(
          clientId: clientUid,
          artistId: artistUid,
        );
        final t1 = DateTime(2026, 11, 20, 10, 0, 0);
        final readAtT1 = DateTime(2026, 11, 20, 10, 0, 10);
        final t2 = DateTime(2026, 11, 20, 10, 0, 20);

        await rawDb.collection('chats').doc(threadId).set({
          'id': threadId,
          'clientId': clientUid,
          'artistId': artistUid,
          'clientName': 'Delay Client',
          'artistName': 'Delay Artist',
          'studioName': 'Delay Studio',
          'participants': [clientUid, artistUid],
          'lastMessage': 'Msg 1',
          'lastMessageTime': t1.toIso8601String(),
          'unreadCount': 1,
          'clientUnreadCount': 1,
          'artistUnreadCount': 0,
          'createdAt': t1.toIso8601String(),
          'messages': [
            {
              'id': 'm1',
              'senderId': artistUid,
              'senderName': 'Delay Artist',
              'text': 'Msg 1',
              'timestamp': t1.toIso8601String(),
              'isFromArtist': true,
              'type': 'text',
            },
          ],
        });

        final gate = Completer<void>();
        final readStarted = Completer<void>();
        final delayedClientDb = AdversarialRuleFirestore(
          inner: rawDb,
          authUid: clientUid,
        );
        delayedClientDb.readGates['chats/$threadId'] = () async {
          if (!readStarted.isCompleted) readStarted.complete();
          await gate.future;
        };

        // Client starts slow markThreadAsRead at T1+10s
        final markReadFuture = BookingSyncService.markThreadAsRead(
          threadId: threadId,
          isArtistView: false,
          readAt: readAtT1,
          firestore: delayedClientDb,
        );
        await readStarted.future;

        // Before markThreadAsRead reaches Firestore, Artist sends a BRAND NEW message at T2 > readAtT1!
        await rawDb.collection('chats').doc(threadId).update({
          'lastMessage': 'Urgent update at T2!',
          'lastMessageTime': t2.toIso8601String(),
          'clientUnreadCount': 2,
          'unreadCount': 2,
          'messages': [
            {
              'id': 'm1',
              'senderId': artistUid,
              'senderName': 'Delay Artist',
              'text': 'Msg 1',
              'timestamp': t1.toIso8601String(),
              'isFromArtist': true,
              'type': 'text',
            },
            {
              'id': 'm2_after_read',
              'senderId': artistUid,
              'senderName': 'Delay Artist',
              'text': 'Urgent update at T2!',
              'timestamp': t2.toIso8601String(),
              'isFromArtist': true,
              'type': 'text',
            },
          ],
        });

        // Now delayed markThreadAsRead finishes
        gate.complete();
        await markReadFuture;

        final doc = (await rawDb.collection('chats').doc(threadId).get()).data()!;
        // m1 was read at readAtT1, but m2_after_read arrived AFTER readAtT1 -> unread MUST be 1, NOT 0!
        expect(doc['clientUnreadCount'], 1);
        expect(delayedClientDb.ruleViolations, isEmpty);
      },
    );

    test(
      'stale one-shot hydrateClientDataFromCloud finishing AFTER a live listener read NEVER resurrects unread counts',
      () async {
        final rawDb = FakeFirebaseFirestore();
        const clientUid = 'client_stale_hyd';
        const artistUid = 'artist_stale_hyd';
        final threadId = MessageThread.canonicalThreadId(
          clientId: clientUid,
          artistId: artistUid,
        );
        final t1 = DateTime(2026, 11, 20, 10, 0);

        await rawDb.collection('chats').doc(threadId).set({
          'id': threadId,
          'clientId': clientUid,
          'artistId': artistUid,
          'clientName': 'Stale Client',
          'artistName': 'Stale Artist',
          'studioName': 'Studio',
          'participants': [clientUid, artistUid],
          'lastMessage': 'Unread before hydrate',
          'lastMessageTime': t1.toIso8601String(),
          'unreadCount': 1,
          'clientUnreadCount': 1,
          'artistUnreadCount': 0,
          'createdAt': t1.toIso8601String(),
          'messages': [
            {
              'id': 'm1',
              'senderId': artistUid,
              'senderName': 'Stale Artist',
              'text': 'Unread before hydrate',
              'timestamp': t1.toIso8601String(),
              'isFromArtist': true,
              'type': 'text',
            },
          ],
        });

        // Start live listener first
        BookingSyncService.ensureUserChatsListener(clientUid, firestore: rawDb);
        await Future<void>.delayed(const Duration(milliseconds: 30));
        expect(MessageThread.totalUnreadCountForClient(clientUid), 1);

        // Start slow one-shot hydrate that pauses AFTER reading the pre-read snapshot
        final pauseAfterChatsRead = Completer<void>();
        final artistLookupReached = Completer<void>();
        final slowDb = AdversarialRuleFirestore(
          inner: rawDb,
          authUid: clientUid,
        );
        slowDb.readGates['artists/$artistUid'] = () async {
          if (!artistLookupReached.isCompleted) artistLookupReached.complete();
          await pauseAfterChatsRead.future;
        };

        final slowHydrate = BookingSyncService.hydrateClientDataFromCloud(
          clientUid,
          firestore: slowDb,
        );
        await artistLookupReached.future;

        // While slowHydrate is paused holding stale unread=1 data, client marks read AND
        // the live listener receives the settled unread=0 snapshot (clearing _pendingLocalReads!).
        await BookingSyncService.markThreadAsRead(
          threadId: threadId,
          isArtistView: false,
          firestore: rawDb,
        );
        await Future<void>.delayed(const Duration(milliseconds: 30));
        expect(MessageThread.totalUnreadCountForClient(clientUid), 0);

        // Now let slowHydrate finish!
        pauseAfterChatsRead.complete();
        await slowHydrate;

        // MUST remain 0 — stale one-shot hydration must NOT overwrite newer live listener state!
        expect(MessageThread.totalUnreadCountForClient(clientUid), 0);
        expect(MessageThread.liveThreads.first.clientUnreadCount, 0);
      },
    );

    test(
      'pending local read on a legacy thread ID protects against unread resurrection when consolidation merges into canonical ID',
      () async {
        final rawDb = FakeFirebaseFirestore();
        const clientUid = 'client_leg_pending';
        const artistUid = 'artist_leg_pending';
        final canonicalId = MessageThread.canonicalThreadId(
          clientId: clientUid,
          artistId: artistUid,
        );
        final t1 = DateTime(2026, 11, 20, 10, 0);

        // Seed legacy doc in Firestore (with unread=1)
        await rawDb.collection('chats').doc('thread_booking_PENDING').set({
          'id': 'thread_booking_PENDING',
          'clientId': clientUid,
          'artistId': artistUid,
          'clientName': 'Pending Client',
          'artistName': 'Pending Artist',
          'studioName': 'Studio',
          'participants': [clientUid, artistUid],
          'lastMessage': 'Hello from artist',
          'lastMessageTime': t1.toIso8601String(),
          'unreadCount': 1,
          'messages': [
            {
              'id': 'm1',
              'senderId': artistUid,
              'senderName': 'Pending Artist',
              'text': 'Hello from artist',
              'timestamp': t1.toIso8601String(),
              'isFromArtist': true,
              'type': 'text',
            },
          ],
        });

        // Client marks the LEGACY thread ID read locally offline BEFORE consolidation runs
        BookingSyncService.enableCloudWrites = false;
        await BookingSyncService.markThreadAsRead(
          threadId: 'thread_booking_PENDING',
          isArtistView: false,
          readAt: t1.add(const Duration(minutes: 5)),
        );

        // Now hydration runs (cloud still has unreadCount: 1 on the legacy doc!)
        await BookingSyncService.hydrateClientDataFromCloud(
          clientUid,
          firestore: rawDb,
        );

        expect(MessageThread.liveThreads.length, 1);
        expect(MessageThread.liveThreads.first.id, canonicalId);
        // Pending read recorded under 'thread_booking_PENDING' MUST protect the consolidated canonical thread!
        expect(MessageThread.liveThreads.first.clientUnreadCount, 0);
      },
    );
  });

  // ===========================================================================
  // B. RAPID ACCOUNT SWITCHES & LISTENER TEARDOWN
  // ===========================================================================
  group('B. Rapid Account Switches & Real-Time Listener Isolation', () {
    test(
      'rapid Account A -> Account B switch discards slow in-flight Account A hydration with ZERO cross-account leak',
      () async {
        final rawDb = FakeFirebaseFirestore();
        final t1 = DateTime(2026, 11, 20, 10, 0);

        // Seed Account A's private chat
        await rawDb.collection('chats').doc('dm_user_A_artist_X').set({
          'id': 'dm_user_A_artist_X',
          'clientId': 'user_A',
          'artistId': 'artist_X',
          'clientName': 'Alice Secret',
          'artistName': 'Artist X',
          'studioName': 'Secret Studio',
          'participants': ['user_A', 'artist_X'],
          'lastMessage': 'Top secret message for Alice',
          'lastMessageTime': t1.toIso8601String(),
          'clientUnreadCount': 4,
          'artistUnreadCount': 0,
          'createdAt': t1.toIso8601String(),
          'messages': [
            {
              'id': 'm_secret_A',
              'senderId': 'artist_X',
              'senderName': 'Artist X',
              'text': 'Top secret message for Alice',
              'timestamp': t1.toIso8601String(),
              'isFromArtist': true,
              'type': 'text',
            },
          ],
        });

        // Seed Account B's chat
        await rawDb.collection('chats').doc('dm_user_B_artist_Y').set({
          'id': 'dm_user_B_artist_Y',
          'clientId': 'user_B',
          'artistId': 'artist_Y',
          'clientName': 'Bob Normal',
          'artistName': 'Artist Y',
          'studioName': 'Normal Studio',
          'participants': ['user_B', 'artist_Y'],
          'lastMessage': 'Hello Bob!',
          'lastMessageTime': t1.toIso8601String(),
          'clientUnreadCount': 1,
          'artistUnreadCount': 0,
          'createdAt': t1.toIso8601String(),
          'messages': [
            {
              'id': 'm_B',
              'senderId': 'artist_Y',
              'senderName': 'Artist Y',
              'text': 'Hello Bob!',
              'timestamp': t1.toIso8601String(),
              'isFromArtist': true,
              'type': 'text',
            },
          ],
        });

        // Delay Account A's hydration on `chats` query
        final gateA = Completer<void>();
        final queryAStarted = Completer<void>();
        final slowDbA = AdversarialRuleFirestore(inner: rawDb, authUid: 'user_A');
        slowDbA.readGates['chats'] = () async {
          if (!queryAStarted.isCompleted) queryAStarted.complete();
          await gateA.future;
        };

        // 1. Account A logs in and starts slow hydration
        final hydrateAFuture = BookingSyncService.hydrateClientDataFromCloud(
          'user_A',
          firestore: slowDbA,
        );
        await queryAStarted.future;

        // 2. Rapidly switch to Account B (sign out + log in as B) BEFORE A finishes!
        BookingSyncService.resetSyncState();
        BookingSyncService.ensureUserChatsListener('user_B', firestore: rawDb);
        await BookingSyncService.hydrateClientDataFromCloud(
          'user_B',
          firestore: rawDb,
        );
        await Future<void>.delayed(const Duration(milliseconds: 30));

        expect(MessageThread.liveThreads.map((t) => t.id).toList(), [
          'dm_user_B_artist_Y',
        ]);

        // 3. Now Account A's delayed hydration completes!
        gateA.complete();
        await hydrateAFuture;

        // Account B MUST still see ONLY Account B's thread — ZERO leakage from Account A!
        expect(MessageThread.liveThreads.map((t) => t.id).toList(), [
          'dm_user_B_artist_Y',
        ]);
        expect(MessageThread.totalUnreadCountForClient('user_B'), 1);
      },
    );

    test(
      'switching rapidly through 5 accounts tears down old listeners so updates to old accounts never pollute the active session',
      () async {
        final rawDb = FakeFirebaseFirestore();
        final t1 = DateTime(2026, 11, 20, 10, 0);

        for (final uid in const ['u1', 'u2', 'u3', 'u4', 'u5']) {
          await rawDb.collection('chats').doc('dm_${uid}_art').set({
            'id': 'dm_${uid}_art',
            'clientId': uid,
            'artistId': 'art',
            'clientName': 'User $uid',
            'artistName': 'Artist',
            'studioName': 'Studio',
            'participants': [uid, 'art'],
            'lastMessage': 'Welcome $uid',
            'lastMessageTime': t1.toIso8601String(),
            'clientUnreadCount': 1,
            'artistUnreadCount': 0,
            'createdAt': t1.toIso8601String(),
            'messages': [],
          });
        }

        // Rapidly switch u1 -> u2 -> u3 -> u4 -> u5
        for (final uid in const ['u1', 'u2', 'u3', 'u4', 'u5']) {
          BookingSyncService.ensureUserChatsListener(uid, firestore: rawDb);
        }
        await Future<void>.delayed(const Duration(milliseconds: 60));

        expect(MessageThread.liveThreads.map((t) => t.id).toList(), ['dm_u5_art']);

        // Mutate u1, u2, u3, u4 docs in Firestore -> NONE of those listeners should still be alive!
        for (final uid in const ['u1', 'u2', 'u3', 'u4']) {
          await rawDb.collection('chats').doc('dm_${uid}_art').update({
            'lastMessage': 'Late ping for $uid',
            'clientUnreadCount': 9,
          });
        }
        await Future<void>.delayed(const Duration(milliseconds: 60));

        // Only u5's thread should exist in liveThreads!
        expect(MessageThread.liveThreads.map((t) => t.id).toList(), ['dm_u5_art']);
        expect(MessageThread.totalUnreadCountForClient('u5'), 1);

        // Hydrate an account with 0 chats -> purges u5 cleanly even if resetSyncState wasn't called!
        await BookingSyncService.hydrateClientDataFromCloud(
          'u_empty',
          firestore: rawDb,
        );
        expect(MessageThread.liveThreads, isEmpty);
      },
    );

    testWidgets(
      'MessagesScreen updates live listener when currentUidOverride switches while mounted',
      (tester) async {
        final rawDb = FakeFirebaseFirestore();
        final t1 = DateTime(2026, 11, 20, 10, 0);

        await rawDb.collection('chats').doc('dm_c1_a1').set({
          'id': 'dm_c1_a1',
          'clientId': 'c1',
          'artistId': 'a1',
          'clientName': 'Client One',
          'artistName': 'Artist Alpha',
          'studioName': 'Alpha Studio',
          'participants': ['c1', 'a1'],
          'lastMessage': 'Msg for c1',
          'lastMessageTime': t1.toIso8601String(),
          'clientUnreadCount': 2,
          'artistUnreadCount': 0,
          'createdAt': t1.toIso8601String(),
          'messages': [],
        });
        await rawDb.collection('chats').doc('dm_c2_a2').set({
          'id': 'dm_c2_a2',
          'clientId': 'c2',
          'artistId': 'a2',
          'clientName': 'Client Two',
          'artistName': 'Artist Beta',
          'studioName': 'Beta Studio',
          'participants': ['c2', 'a2'],
          'lastMessage': 'Msg for c2',
          'lastMessageTime': t1.toIso8601String(),
          'clientUnreadCount': 3,
          'artistUnreadCount': 0,
          'createdAt': t1.toIso8601String(),
          'messages': [],
        });

        await tester.pumpWidget(
          MaterialApp(
            home: MessagesScreen(
              isArtistView: false,
              currentUidOverride: 'c1',
              firestore: rawDb,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Artist Alpha'), findsOneWidget);
        expect(find.text('2 NEW'), findsOneWidget);
        expect(find.text('Artist Beta'), findsNothing);

        // Rebuild same MessagesScreen widget with new account c2!
        await tester.pumpWidget(
          MaterialApp(
            home: MessagesScreen(
              isArtistView: false,
              currentUidOverride: 'c2',
              firestore: rawDb,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Artist Beta'), findsOneWidget);
        expect(find.text('3 NEW'), findsOneWidget);
        expect(find.text('Artist Alpha'), findsNothing);
      },
    );

    testWidgets(
      'rapidly popping ChatConversationScreen before post-frame callback fires does NOT mark thread read or leak activeOpenThreadId',
      (tester) async {
        final rawDb = FakeFirebaseFirestore();
        const clientUid = 'client_pop';
        const artistUid = 'artist_pop';
        final threadId = MessageThread.canonicalThreadId(
          clientId: clientUid,
          artistId: artistUid,
        );
        final t1 = DateTime(2026, 11, 20, 10, 0);

        await rawDb.collection('chats').doc(threadId).set({
          'id': threadId,
          'clientId': clientUid,
          'artistId': artistUid,
          'clientName': 'Pop Client',
          'artistName': 'Pop Artist',
          'studioName': 'Studio',
          'participants': [clientUid, artistUid],
          'lastMessage': 'Unread ping',
          'lastMessageTime': t1.toIso8601String(),
          'clientUnreadCount': 2,
          'artistUnreadCount': 0,
          'createdAt': t1.toIso8601String(),
          'messages': [],
        });

        final thread = MessageThread(
          id: threadId,
          clientId: clientUid,
          artistId: artistUid,
          clientName: 'Pop Client',
          artistName: 'Pop Artist',
          artistAvatar: '',
          studioName: 'Studio',
          lastMessage: 'Unread ping',
          lastMessageTime: t1,
          clientUnreadCount: 2,
          artistUnreadCount: 0,
        );
        MessageThread.addThread(thread);

        // Attach & build ChatConversationScreen so initState() runs and queues
        // addPostFrameCallback, WITHOUT flushing post-frame callbacks yet...
        tester.binding.attachRootWidget(
          tester.binding.wrapWithDefaultView(
            MaterialApp(
              home: ChatConversationScreen(
                thread: thread,
                isArtistView: false,
                firestore: rawDb,
              ),
            ),
          ),
        );
        tester.binding.buildOwner!.buildScope(tester.binding.rootElement!);
        expect(MessageThread.activeOpenThreadId, threadId);

        // ...and IMMEDIATELY unmount it before the queued post-frame callback executes!
        await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));
        await tester.pumpAndSettle();

        expect(MessageThread.activeOpenThreadId, isNull);
        final doc = (await rawDb.collection('chats').doc(threadId).get()).data()!;
        expect(doc['clientUnreadCount'], 2);
      },
    );

    testWidgets(
      'overlapping ChatConversationScreen instances for the same thread do NOT clobber activeOpenThreadId when the older screen disposes',
      (tester) async {
        BookingSyncService.enableCloudWrites = false;
        final thread = MessageThread(
          id: 'dm_c_overlap_a_overlap',
          clientId: 'c_overlap',
          artistId: 'a_overlap',
          clientName: 'Overlap Client',
          artistName: 'Overlap Artist',
          artistAvatar: '',
          studioName: 'Studio',
          lastMessage: 'Hi',
          lastMessageTime: DateTime.now(),
        );
        MessageThread.addThread(thread);

        // Mount Screen 1 (Client Mode)
        await tester.pumpWidget(
          MaterialApp(
            home: ChatConversationScreen(
              key: const ValueKey('screen_1'),
              thread: thread,
              isArtistView: false,
            ),
          ),
        );
        await tester.pump();
        expect(MessageThread.activeOpenThreadId, thread.id);

        // Replace with Screen 2 (Artist Mode, different key -> Screen 2 initState runs before/around Screen 1 dispose)
        await tester.pumpWidget(
          MaterialApp(
            home: ChatConversationScreen(
              key: const ValueKey('screen_2'),
              thread: thread,
              isArtistView: true,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Screen 1's dispose MUST NOT have cleared Screen 2's activeOpenThreadId!
        expect(MessageThread.activeOpenThreadId, thread.id);
        expect(MessageThread.activeOpenThreadIsArtistView, isTrue);
      },
    );

    test(
      'postToCanonicalThread registers pending read protection and rapid same-ms reschedule+cancel never collide on message IDs',
      () async {
        final rawDb = FakeFirebaseFirestore();
        const clientUid = 'client_flicker';
        const artistUid = 'artist_flicker';
        final threadId = MessageThread.canonicalThreadId(
          clientId: clientUid,
          artistId: artistUid,
        );
        final t1 = DateTime(2026, 11, 20, 10, 0);

        // Seed Firestore with artist having 2 unread messages from client
        await rawDb.collection('chats').doc(threadId).set({
          'id': threadId,
          'clientId': clientUid,
          'artistId': artistUid,
          'clientName': 'Flicker Client',
          'artistName': 'Flicker Artist',
          'studioName': 'Studio',
          'participants': [clientUid, artistUid],
          'lastMessage': 'Hey artist!',
          'lastMessageTime': t1.toIso8601String(),
          'clientUnreadCount': 0,
          'artistUnreadCount': 2,
          'createdAt': t1.toIso8601String(),
          'messages': [
            {
              'id': 'm_c_old',
              'senderId': clientUid,
              'senderName': 'Flicker Client',
              'text': 'Hey artist!',
              'timestamp': t1.toIso8601String(),
              'isFromArtist': false,
              'type': 'text',
            },
          ],
        });

        // Artist posts via postToCanonicalThread WITHOUT syncing to cloud yet (simulating in-flight write)
        BookingSyncService.postToCanonicalThread(
          artistId: artistUid,
          clientId: clientUid,
          clientName: 'Flicker Client',
          artistName: 'Flicker Artist',
          artistAvatar: '',
          studioName: 'Studio',
          messages: [
            ChatMessage(
              id: MessageThread.generateMessageId('msg_reply'),
              senderId: artistUid,
              senderName: 'Flicker Artist',
              text: 'Got it!',
              timestamp: DateTime.now(),
              isFromArtist: true,
            ),
          ],
          initiatedByArtist: true,
          syncToCloud: false,
        );
        expect(MessageThread.liveThreads.first.artistUnreadCount, 0);

        // Stale hydration arrives BEFORE cloud write finishes (Firestore still says artistUnreadCount: 2!)
        BookingSyncService.enableCloudWrites = false;
        await BookingSyncService.hydrateArtistDataFromCloud(
          artistUid,
          firestore: rawDb,
        );

        // Pending read protection from postToCanonicalThread MUST prevent artistUnreadCount from flickering back to 2!
        expect(MessageThread.liveThreads.first.artistUnreadCount, 0);

        // Rapid same-millisecond generateMessageId burst produces 50 unique IDs
        final ids = List.generate(50, (_) => MessageThread.generateMessageId('burst')).toSet();
        expect(ids.length, 50);
      },
    );
  });

  // ===========================================================================
  // C. MESSY LEGACY DATA & CANONICAL CONSOLIDATION
  // ===========================================================================
  group('C. Messy Legacy Data & Consolidation Stress Tests', () {
    test(
      'consolidates 6 messy legacy variants: missing clientId recovered from participants, stringified/negative counts, corrupt timestamps, garbage messages, subcollection-only unread attribution, chained mergedInto',
      () async {
        final rawDb = FakeFirebaseFirestore();
        final db = AdversarialRuleFirestore(inner: rawDb, authUid: 'client_messy');
        AuthService.devMockUser = _mockDevUser('client_messy');

        const clientUid = 'client_messy';
        const artistUid = 'artist_messy';
        final canonicalId = MessageThread.canonicalThreadId(
          clientId: clientUid,
          artistId: artistUid,
        );

        final t1 = DateTime(2026, 11, 1, 9, 0);
        final t2 = DateTime(2026, 11, 2, 10, 0);
        final t3 = DateTime(2026, 11, 3, 11, 0);
        final t4 = DateTime(2026, 11, 4, 12, 0);
        final t5 = DateTime(2026, 11, 5, 13, 0);

        // 1. Legacy doc MISSING clientId (only in participants!), untrimmed artistId, stringified unreadCount, garbage in messages list
        await rawDb.collection('chats').doc('thread_booking_M1').set({
          'id': 'thread_booking_M1',
          'artistId': ' $artistUid ',
          'clientName': 'Messy Client',
          'artistName': 'Messy Artist',
          'clientAvatar': 'local://broken_client.jpg',
          'artistAvatar': 'https://cdn.flash.ink/artist_valid.jpg',
          'studioName': 'Messy Studio',
          'participants': [clientUid, artistUid],
          'lastMessage': '📷 image_picker_12345.jpg',
          'lastMessageTime': Timestamp.fromDate(t1),
          'unreadCount': '2', // stringified!
          'messages': [
            null,
            'corrupt_string_entry',
            12345,
            {
              'id': 'm1',
              'senderId': artistUid,
              'senderName': 'Messy Artist',
              'text': 'Welcome!',
              'timestamp': t1.millisecondsSinceEpoch, // epoch int!
              'isFromArtist': true,
              'type': 'text',
            },
          ],
        });

        // 2. Legacy doc with clientId == 'client_unknown', negative unreadCount, corrupt date string
        await rawDb.collection('chats').doc('thread_custom_M2').set({
          'id': 'thread_custom_M2',
          'clientId': 'client_unknown',
          'artistId': artistUid,
          'participants': [clientUid, artistUid],
          'lastMessage': 'Custom inquiry',
          'lastMessageTime': 'not-a-date',
          'clientUnreadCount': -5, // negative!
          'artistUnreadCount': '1', // stringified!
          'messages': [
            {
              'id': 'm2',
              'senderId': clientUid,
              'senderName': 'Messy Client',
              'text': 'Custom inquiry',
              'timestamp': t2.toIso8601String(),
              'isFromArtist': false,
              'type': 'text',
            },
          ],
        });

        // 3. Legacy doc with EMPTY inline messages[] + unreadCount: 1 + actual message ONLY in subcollection!
        //    Because the subcollection message is from CLIENT (isFromArtist: false), ONLY artistUnreadCount should be 1!
        await rawDb.collection('chats').doc('thread_subonly_M3').set({
          'id': 'thread_subonly_M3',
          'clientId': clientUid,
          'artistId': artistUid,
          'participants': [clientUid, artistUid],
          'lastMessage': '',
          'lastMessageTime': t3.toIso8601String(),
          'unreadCount': 1,
          'messages': [],
        });
        await rawDb
            .collection('chats')
            .doc('thread_subonly_M3')
            .collection('messages')
            .doc('m3_sub')
            .set({
          'id': 'm3_sub',
          'senderId': clientUid,
          'senderName': 'Messy Client',
          'text': 'Subcollection-only client message',
          'timestamp': t3.toIso8601String(),
          'isFromArtist': false,
          'type': 'text',
        });

        // 4. Chained legacy doc whose mergedInto points to another legacy doc (NOT canonicalId!)
        await rawDb.collection('chats').doc('thread_resched_M4').set({
          'id': 'thread_resched_M4',
          'clientId': clientUid,
          'artistId': artistUid,
          'participants': [clientUid, artistUid],
          'mergedInto': 'thread_booking_M1', // wrong target!
          'lastMessage': 'Rescheduled!',
          'lastMessageTime': t4.toIso8601String(),
          'unreadCount': 1,
          'messages': [
            {
              'id': 'm4',
              'senderId': artistUid,
              'senderName': 'Messy Artist',
              'text': 'Rescheduled!',
              'timestamp': t4.toIso8601String(),
              'isFromArtist': true,
              'type': 'text',
            },
          ],
        });

        // 5. Legacy doc already marked mergedInto: canonicalId, YET received a late message + unreadCount!
        await rawDb.collection('chats').doc('thread_cancel_M5').set({
          'id': 'thread_cancel_M5',
          'clientId': clientUid,
          'artistId': artistUid,
          'participants': [clientUid, artistUid],
          'mergedInto': canonicalId,
          'lastMessage': 'Late message on old device',
          'lastMessageTime': t5.toIso8601String(),
          'clientUnreadCount': 1,
          'artistUnreadCount': 0,
          'messages': [
            {
              'id': 'm5_late',
              'senderId': artistUid,
              'senderName': 'Messy Artist',
              'text': 'Late message on old device',
              'timestamp': t5.toIso8601String(),
              'isFromArtist': true,
              'type': 'text',
            },
          ],
        });

        // Hydrate as client through Rule-Enforcing Firestore!
        await BookingSyncService.hydrateClientDataFromCloud(
          clientUid,
          firestore: db,
        );

        // Strictly ONE canonical thread in memory!
        expect(MessageThread.liveThreads.length, 1);
        final consolidated = MessageThread.liveThreads.first;
        expect(consolidated.id, canonicalId);
        expect(consolidated.clientId, clientUid);
        expect(consolidated.artistId, artistUid);
        expect(consolidated.artistAvatar, 'https://cdn.flash.ink/artist_valid.jpg');
        expect(consolidated.clientAvatar, isNot(startsWith('local://')));
        expect(
          consolidated.messages.map((m) => m.id).toList(),
          ['m1', 'm2', 'm3_sub', 'm4', 'm5_late'],
        );
        expect(consolidated.lastMessage, 'Late message on old device');

        // Subcollection-only client message (m3_sub) MUST NOT inflate clientUnreadCount!
        // Artist messages unread: m1 (2) + m4 (1) + m5_late (1) = 4 (or at minimum m3_sub NOT counted for client!)
        // Client messages unread for artist: m2 (1) + m3_sub (1) = 2
        expect(consolidated.artistUnreadCount, 2);
        expect(consolidated.clientUnreadCount, 4);

        // Verify ALL 5 legacy docs were rewritten to mergedInto == canonicalId with 0 unread!
        for (final legacyId in const [
          'thread_booking_M1',
          'thread_custom_M2',
          'thread_subonly_M3',
          'thread_resched_M4',
          'thread_cancel_M5',
        ]) {
          final lData =
              (await rawDb.collection('chats').doc(legacyId).get()).data()!;
          expect(lData['mergedInto'], canonicalId, reason: '$legacyId mergedInto');
          expect(lData['clientUnreadCount'], 0, reason: '$legacyId clientUnread');
          expect(lData['artistUnreadCount'], 0, reason: '$legacyId artistUnread');
          expect(lData['unreadCount'], 0, reason: '$legacyId legacy unread');
        }

        // Verify canonical doc persisted cleanly with ZERO Firestore security rule violations!
        final canonicalData =
            (await rawDb.collection('chats').doc(canonicalId).get()).data()!;
        expect((canonicalData['messages'] as List).length, 5);
        expect(db.ruleViolations, isEmpty);
      },
    );

    test(
      'threadsForClient and threadsForArtist never expose mergedInto stubs or client_unknown leaks',
      () {
        const uid = 'client_filter_test';
        MessageThread.liveThreads.addAll([
          MessageThread(
            id: 'thread_legacy_stub',
            clientId: uid,
            artistId: 'artist_1',
            artistName: 'Merged Stub',
            artistAvatar: '',
            studioName: 'Studio',
            lastMessage: 'old',
            lastMessageTime: DateTime.now(),
            clientUnreadCount: 5,
            mergedInto: 'dm_${uid}_artist_1',
          ),
          MessageThread(
            id: 'dm_${uid}_artist_1',
            clientId: uid,
            artistId: 'artist_1',
            artistName: 'Real Canonical',
            artistAvatar: '',
            studioName: 'Studio',
            lastMessage: 'new',
            lastMessageTime: DateTime.now(),
            clientUnreadCount: 1,
          ),
          MessageThread(
            id: 'thread_unknown_client',
            clientId: 'client_unknown',
            artistId: 'artist_2',
            artistName: 'Fallback Client Thread',
            artistAvatar: '',
            studioName: 'Studio',
            lastMessage: 'legacy no clientId',
            lastMessageTime: DateTime.now(),
            clientUnreadCount: 1,
          ),
        ]);

        final clientVisible = MessageThread.threadsForClient(uid);
        expect(clientVisible.any((t) => t.id == 'thread_legacy_stub'), isFalse);
        expect(clientVisible.any((t) => t.id == 'dm_${uid}_artist_1'), isTrue);
        expect(clientVisible.any((t) => t.id == 'thread_unknown_client'), isTrue);
        expect(MessageThread.totalUnreadCountForClient(uid), 2);
      },
    );

    testWidgets(
      'ChatConversationScreen subcollection listener updates in-place proposal confirmation (same message ID) and syncs to activeThreads',
      (tester) async {
        final rawDb = FakeFirebaseFirestore();
        const clientUid = 'client_sub_upd';
        const artistUid = 'artist_sub_upd';
        final threadId = MessageThread.canonicalThreadId(
          clientId: clientUid,
          artistId: artistUid,
        );
        final t1 = DateTime(2026, 11, 20, 10, 0);

        final proposalMsg = ChatMessage(
          id: 'prop_1',
          senderId: artistUid,
          senderName: 'Artist Sub',
          text: 'Pick a slot',
          timestamp: t1,
          isFromArtist: true,
          type: ChatMessageType.proposal,
          proposedSlots: [
            ProposedTimeOption(date: DateTime(2026, 12, 15), timeSlot: '2:00 PM'),
          ],
        );

        await rawDb.collection('chats').doc(threadId).set({
          'id': threadId,
          'clientId': clientUid,
          'artistId': artistUid,
          'clientName': 'Sub Client',
          'artistName': 'Artist Sub',
          'studioName': 'Studio',
          'participants': [clientUid, artistUid],
          'lastMessage': 'Pick a slot',
          'lastMessageTime': t1.toIso8601String(),
          'clientUnreadCount': 0,
          'artistUnreadCount': 0,
          'createdAt': t1.toIso8601String(),
          'messages': [proposalMsg.toMap()],
        });
        await rawDb
            .collection('chats')
            .doc(threadId)
            .collection('messages')
            .doc('prop_1')
            .set(proposalMsg.toMap());

        final thread = MessageThread(
          id: threadId,
          clientId: clientUid,
          artistId: artistUid,
          clientName: 'Sub Client',
          artistName: 'Artist Sub',
          artistAvatar: '',
          studioName: 'Studio',
          lastMessage: 'Pick a slot',
          lastMessageTime: t1,
          messages: [proposalMsg],
        );
        MessageThread.addThread(thread);

        await tester.pumpWidget(
          MaterialApp(
            home: ChatConversationScreen(
              thread: thread,
              isArtistView: true,
              firestore: rawDb,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('PROPOSED SESSION TIMES'), findsOneWidget);

        // Update the SAME message ID in subcollection with selectedProposalIndex = 0
        await rawDb
            .collection('chats')
            .doc(threadId)
            .collection('messages')
            .doc('prop_1')
            .set(proposalMsg.copyWith(selectedProposalIndex: 0).toMap());
        await tester.pumpAndSettle();

        expect(find.text('SESSION TIME CONFIRMED'), findsOneWidget);
        expect(
          MessageThread.liveThreads.first.messages
              .firstWhere((m) => m.id == 'prop_1')
              .selectedProposalIndex,
          0,
        );
      },
    );
  });

  // ===========================================================================
  // D. DUAL-ROLE FILTERING & MUTUAL BOOKINGS (NO BADGE LEAKS!)
  // ===========================================================================
  group('D. Dual-Role Mutual Bookings & Nav/TopBar Badge Isolation', () {
    testWidgets(
      'mutual booking (Alice books Bob AND Bob books Alice): FlashBottomNavBar and ArtistTopBar NEVER leak unread dots across roles',
      (tester) async {
        BookingSyncService.enableCloudWrites = false;
        const aliceUid = 'dual_alice';
        const bobUid = 'dual_bob';
        AuthService.devMockUser = _mockDevUser(aliceUid, displayName: 'Alice');

        // Thread 1: Alice is CLIENT, Bob is ARTIST.
        // Alice just sent a message to Bob -> artistUnreadCount = 2 (for Bob!), clientUnreadCount = 0 (for Alice!).
        MessageThread.addThread(
          MessageThread(
            id: MessageThread.canonicalThreadId(
              clientId: aliceUid,
              artistId: bobUid,
            ),
            clientId: aliceUid,
            artistId: bobUid,
            clientName: 'Alice',
            artistName: 'Bob',
            artistAvatar: '',
            studioName: 'Bob Studio',
            lastMessage: 'Hey Bob, excited!',
            lastMessageTime: DateTime.now(),
            clientUnreadCount: 0,
            artistUnreadCount: 2,
          ),
        );

        // Thread 2: Bob is CLIENT, Alice is ARTIST.
        // Alice just sent a message to Bob -> clientUnreadCount = 3 (for Bob!), artistUnreadCount = 0 (for Alice!).
        MessageThread.addThread(
          MessageThread(
            id: MessageThread.canonicalThreadId(
              clientId: bobUid,
              artistId: aliceUid,
            ),
            clientId: bobUid,
            artistId: aliceUid,
            clientName: 'Bob',
            artistName: 'Alice',
            artistAvatar: '',
            studioName: 'Alice Studio',
            lastMessage: 'See you Friday Bob!',
            lastMessageTime: DateTime.now(),
            clientUnreadCount: 3,
            artistUnreadCount: 0,
          ),
        );

        // Alice has ZERO unread in Client Mode AND ZERO unread in Artist Mode!
        expect(MessageThread.totalUnreadCountForClient(aliceUid), 0);
        expect(MessageThread.totalUnreadCountForArtist(aliceUid), 0);

        // 1. Client Mode FlashBottomNavBar with hasNotificationBadge=true, badgeCount=null
        //    MUST NOT show a notification dot (must NOT count Thread 2's clientUnreadCount=3 meant for Bob!)
        final clientNavItems = NavDestinationItem.clientDestinations.map((item) {
          if (item.route == '/client/messages') {
            return item.copyWith(hasNotificationBadge: true, badgeCount: null);
          }
          return item;
        }).toList();

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: FlashBottomNavBar(
                currentIndex: 0,
                onTap: (_) {},
                items: clientNavItems,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final clientDotFinder = find.byWidgetPredicate((widget) {
          if (widget is Container && widget.decoration is BoxDecoration) {
            final box = widget.decoration as BoxDecoration;
            return box.shape == BoxShape.circle &&
                (widget.constraints?.maxWidth == 7 ||
                    widget.constraints?.minWidth == 7);
          }
          return false;
        });
        expect(
          clientDotFinder,
          findsNothing,
          reason: 'Client nav bar leaked artist-thread clientUnreadCount!',
        );

        // 2. ArtistTopBar WITHOUT explicit artistId (falling back to current user)
        //    MUST NOT show badge "2" from Thread 1's artistUnreadCount=2 meant for Bob!
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: ArtistTopBar(
                onMessagesTap: () {},
                onAvatarTap: () {},
                avatarChild: const CircleAvatar(),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.text('2'),
          findsNothing,
          reason: 'ArtistTopBar leaked client-thread artistUnreadCount!',
        );
      },
    );

    test(
      'confirmProposedTimeSlot writes to injected Firestore, sets pending read protection, and uses canonical thread',
      () async {
        final db = AdversarialRuleFirestore(authUid: 'client_prop');
        AuthService.devMockUser = _mockDevUser('client_prop', displayName: 'Prop Client');

        const clientUid = 'client_prop';
        const artistUid = 'artist_prop';
        final threadId = MessageThread.canonicalThreadId(
          clientId: clientUid,
          artistId: artistUid,
        );

        // Seed open artist schedule in Firestore
        await db.inner.collection('artist_schedules').doc(artistUid).set({
          'artistId': artistUid,
          'isBooksOpen': true,
          'hasBookingWindow': false,
          'workingDays': [1, 2, 3, 4, 5, 6, 7],
          'startHour': 10,
          'endHour': 19,
          'slotDurationMinutes': 120,
          'bufferDurationMinutes': 30,
          'bookedSlots': [],
          'heldSlots': [],
        });

        final futureDate = DateTime.now().add(const Duration(days: 10));
        final proposalMsg = ChatMessage(
          id: 'prop_msg_1',
          senderId: artistUid,
          senderName: 'Prop Artist',
          text: 'Proposed time',
          timestamp: DateTime.now().subtract(const Duration(minutes: 5)),
          isFromArtist: true,
          type: ChatMessageType.proposal,
          receiptAmount: 100,
          estimatedTotalPrice: 300,
          appointmentDurationMinutes: 120,
          artistName: 'Prop Artist',
          requestId: 'req_prop_1',
          proposedSlots: [
            ProposedTimeOption(date: futureDate, timeSlot: '2:00 PM'),
          ],
        );

        // Seed canonical chat doc as artist first
        db.authUid = artistUid;
        final seedThread = MessageThread(
          id: threadId,
          clientId: clientUid,
          artistId: artistUid,
          clientName: 'Prop Client',
          artistName: 'Prop Artist',
          artistAvatar: '',
          studioName: 'Prop Studio',
          lastMessage: 'Proposed time',
          lastMessageTime: proposalMsg.timestamp,
          clientUnreadCount: 1,
          artistUnreadCount: 0,
          messages: [proposalMsg],
        );
        MessageThread.addThread(seedThread);
        await BookingSyncService.syncChatThreadToCloud(
          seedThread,
          clientId: clientUid,
          artistId: artistUid,
          firestore: db,
        );

        // Now Client confirms the proposed slot
        db.authUid = clientUid;
        final result = await ArtistDashboardRepository.confirmProposedTimeSlot(
          proposalMessage: proposalMsg,
          optionIndex: 0,
          thread: seedThread,
          artistId: artistUid,
          firestore: db,
        );
        await Future<void>.delayed(const Duration(milliseconds: 50));

        expect(result.confirmed, isTrue);
        final doc = (await db.inner.collection('chats').doc(threadId).get()).data()!;
        expect(doc['clientUnreadCount'], 0);
        expect(doc['artistUnreadCount'], 1);
        final msgs = doc['messages'] as List;
        expect(msgs.length, 2);
        expect(db.ruleViolations, isEmpty);
      },
    );
  });

  // ===========================================================================
  // E. FIRESTORE SECURITY RULES ENFORCEMENT & ATTACK SIMULATIONS
  // ===========================================================================
  group('E. Firestore Security Rules Compliance & Red-Team Attacks', () {
    test('firebase/firestore.rules contains hardened chat security invariants', () {
      final rulesFile = File('firebase/firestore.rules');
      expect(rulesFile.existsSync(), isTrue);
      final rules = rulesFile.readAsStringSync();

      expect(rules, contains('match /chats/{threadId}'));
      final normalizedRules = rules.replaceAll(RegExp(r'\s+'), ' ');
      expect(
        normalizedRules,
        contains(
          "areImmutableFieldsUnchanged([ 'participants', 'clientId', 'artistId', 'bookingId', 'createdAt', 'depositConfirmed', 'status' ])",
        ),
      );
      expect(rules, contains('allow delete: if false;'));
      expect(rules, contains('isValidChatMessage(request.resource.data)'));
      expect(rules, contains('data.senderId == request.auth.uid'));
      expect(rules, contains('data.text.size() <= 2000'));
      expect(rules, contains('allow update, delete: if false;'));
      // Hardened non-anonymous auth, anti-hijacking, resource==null get-before-create,
      // confirmed-booking chat creation gate, integer unread & participant checks
      expect(rules, contains('allow get: if isAuthenticatedUser()'));
      expect(rules, contains('allow list: if isAuthenticatedUser()'));
      expect(rules, contains('isCanonicalParticipantThreadId(threadId)'));
      expect(rules, contains('isValidChatDoc(request.resource.data)'));
      expect(rules, contains('hasConfirmedBookingForChat(request.resource.data)'));
      expect(rules, contains('val is int && val >= 0'));
      expect(rules, contains('data.clientId != data.artistId'));
      expect(rules, contains('exists(/databases/\$(database)/documents/chats/\$(threadId))'));
      expect(rules, contains('data.clientId in data.participants'));
      expect(rules, contains('data.artistId in data.participants'));
      expect(rules, contains("'dm_' + request.resource.data.clientId + '_' + request.resource.data.artistId"));
    });

    test(
      'full messaging lifecycle (accept, proposal, send, markRead, reschedule, cancel) passes EVERY Firestore rule with zero violations',
      () async {
        final db = AdversarialRuleFirestore(authUid: 'artist_sec');
        const clientUid = 'client_sec';
        const artistUid = 'artist_sec';
        final threadId = MessageThread.canonicalThreadId(
          clientId: clientUid,
          artistId: artistUid,
        );

        AuthService.devMockUser = _mockDevUser(artistUid, displayName: 'Sec Artist');

        final request = BookingRequest(
          id: 'req_sec_1',
          clientId: clientUid,
          artistId: artistUid,
          clientName: 'Sec Client',
          artistName: 'Sec Artist',
          conceptDescription: 'Dagger & rose',
          placement: 'Arm',
          category: 'Traditional',
          estimatedPrice: 350,
          deposit: 100,
          timeAgo: 'now',
          sketchImageUrl: '',
        );

        // 1. Artist posts proposal via postToCanonicalThread (explicit firestore)
        final t1 = DateTime(2026, 11, 20, 10, 0);
        final propMsg = ChatMessage(
          id: 'msg_sec_prop',
          senderId: artistUid,
          senderName: 'Sec Artist',
          text: 'Proposed 2 PM',
          timestamp: t1,
          isFromArtist: true,
          type: ChatMessageType.proposal,
        );
        BookingSyncService.postToCanonicalThread(
          artistId: artistUid,
          clientId: clientUid,
          clientName: request.clientName,
          artistName: request.artistName,
          artistAvatar: '',
          studioName: 'Sec Studio',
          messages: [propMsg],
          initiatedByArtist: true,
          firestore: db,
        );
        await Future<void>.delayed(const Duration(milliseconds: 30));

        // 2. Client reads thread & replies
        db.authUid = clientUid;
        AuthService.devMockUser = _mockDevUser(clientUid, displayName: 'Sec Client');
        await BookingSyncService.markThreadAsRead(
          threadId: threadId,
          isArtistView: false,
          firestore: db,
        );
        await BookingSyncService.appendAndSyncChatMessage(
          threadId: threadId,
          message: ChatMessage(
            id: 'msg_sec_client_reply',
            senderId: clientUid,
            senderName: 'Sec Client',
            text: 'Sounds great!',
            timestamp: t1.add(const Duration(minutes: 2)),
            isFromArtist: false,
          ),
          firestore: db,
        );

        // 3. Artist reads & replies
        db.authUid = artistUid;
        AuthService.devMockUser = _mockDevUser(artistUid, displayName: 'Sec Artist');
        await BookingSyncService.markThreadAsRead(
          threadId: threadId,
          isArtistView: true,
          firestore: db,
        );
        await BookingSyncService.appendAndSyncChatMessage(
          threadId: threadId,
          message: ChatMessage(
            id: 'msg_sec_artist_reply',
            senderId: artistUid,
            senderName: 'Sec Artist',
            text: 'See you then!',
            timestamp: t1.add(const Duration(minutes: 4)),
            isFromArtist: true,
          ),
          firestore: db,
        );

        // Verify subcollection messages were created cleanly by their true senders
        final subSnap = await db.inner
            .collection('chats')
            .doc(threadId)
            .collection('messages')
            .get();
        expect(subSnap.docs.length, 3);
        expect(db.ruleViolations, isEmpty);
      },
    );

    test(
      'red-team attacks (canonical ID hijack, non-participant snooping, immutable field tamper, message spoofing, delete, negative unread) are ALL blocked',
      () async {
        final db = AdversarialRuleFirestore(authUid: 'mallory');

        // Attack 1: Mallory tries to squat/hijack canonical dm_alice_bob
        await expectLater(
          db.collection('chats').doc('dm_alice_bob').set({
            'id': 'dm_alice_bob',
            'clientId': 'alice',
            'artistId': 'bob',
            'participants': ['mallory', 'alice'],
            'createdAt': DateTime.now().toIso8601String(),
          }),
          throwsA(isA<FirebaseException>()),
        );

        // Legit creation by Alice
        db.authUid = 'alice';
        await db.collection('chats').doc('dm_alice_bob').set({
          'id': 'dm_alice_bob',
          'clientId': 'alice',
          'artistId': 'bob',
          'participants': ['alice', 'bob'],
          'clientUnreadCount': 0,
          'artistUnreadCount': 1,
          'createdAt': DateTime.now().toIso8601String(),
        });

        // Attack 2: Non-participant Mallory tries to read dm_alice_bob
        db.authUid = 'mallory';
        await expectLater(
          db.collection('chats').doc('dm_alice_bob').get(),
          throwsA(isA<FirebaseException>()),
        );

        // Attack 3: Unauthenticated read
        db.authUid = null;
        await expectLater(
          db.collection('chats').doc('dm_alice_bob').get(),
          throwsA(isA<FirebaseException>()),
        );

        // Attack 4: Participant Alice tries to tamper with immutable field `participants` or `clientId`
        db.authUid = 'alice';
        await expectLater(
          db.collection('chats').doc('dm_alice_bob').update({
            'participants': ['alice', 'mallory'],
          }),
          throwsA(isA<FirebaseException>()),
        );
        await expectLater(
          db.collection('chats').doc('dm_alice_bob').update({
            'createdAt': '1999-01-01T00:00:00Z',
          }),
          throwsA(isA<FirebaseException>()),
        );

        // Attack 5: Participant tries to set negative unread count
        await expectLater(
          db.collection('chats').doc('dm_alice_bob').update({
            'clientUnreadCount': -3,
          }),
          throwsA(isA<FirebaseException>()),
        );

        // Attack 6: Participant tries to spoof a subcollection message with senderId == 'bob'
        await expectLater(
          db
              .collection('chats')
              .doc('dm_alice_bob')
              .collection('messages')
              .doc('spoof_1')
              .set({
            'id': 'spoof_1',
            'senderId': 'bob',
            'text': 'Impersonation!',
          }),
          throwsA(isA<FirebaseException>()),
        );

        // Legit message create by Alice
        await db
            .collection('chats')
            .doc('dm_alice_bob')
            .collection('messages')
            .doc('legit_1')
            .set({
          'id': 'legit_1',
          'senderId': 'alice',
          'text': 'Hi Bob!',
        });

        // Attack 7: Alice tries to edit or delete a sent subcollection message, or delete the chat
        await expectLater(
          db
              .collection('chats')
              .doc('dm_alice_bob')
              .collection('messages')
              .doc('legit_1')
              .update({'text': 'Edited!'}),
          throwsA(isA<FirebaseException>()),
        );
        await expectLater(
          db
              .collection('chats')
              .doc('dm_alice_bob')
              .collection('messages')
              .doc('legit_1')
              .delete(),
          throwsA(isA<FirebaseException>()),
        );
        await expectLater(
          db.collection('chats').doc('dm_alice_bob').delete(),
          throwsA(isA<FirebaseException>()),
        );

        // Attack 8: Existence-oracle probe on a NON-EXISTENT canonical chat doc by non-participant Mallory
        db.authUid = 'mallory';
        await expectLater(
          db.collection('chats').doc('dm_charlie_dana').get(),
          throwsA(isA<FirebaseException>()),
        );

        // Legit pre-create tx.get() by Charlie on non-existent dm_charlie_dana MUST succeed!
        db.authUid = 'charlie';
        final preCreateSnap =
            await db.collection('chats').doc('dm_charlie_dana').get();
        expect(preCreateSnap.exists, isFalse);

        // Attack 9: Self-chat creation (clientId == artistId) is DENIED
        db.authUid = 'mallory';
        await expectLater(
          db.collection('chats').doc('dm_mallory_mallory').set({
            'id': 'dm_mallory_mallory',
            'clientId': 'mallory',
            'artistId': 'mallory',
            'participants': ['mallory', 'mallory'],
            'createdAt': DateTime.now().toIso8601String(),
          }),
          throwsA(isA<FirebaseException>()),
        );

        // Attack 10: Float / stringified unread count on update is DENIED
        db.authUid = 'alice';
        await expectLater(
          db.collection('chats').doc('dm_alice_bob').update({
            'clientUnreadCount': 1.5,
          }),
          throwsA(isA<FirebaseException>()),
        );
        await expectLater(
          db.collection('chats').doc('dm_alice_bob').update({
            'clientUnreadCount': '2',
          }),
          throwsA(isA<FirebaseException>()),
        );

        // Attack 11: dm_guest_* spoofing with real clientId is DENIED
        db.authUid = 'mallory';
        await expectLater(
          db.collection('chats').doc('dm_guest_fake_bob').set({
            'id': 'dm_guest_fake_bob',
            'clientId': 'mallory',
            'artistId': 'bob',
            'participants': ['mallory', 'bob'],
            'createdAt': DateTime.now().toIso8601String(),
          }),
          throwsA(isA<FirebaseException>()),
        );

        // Attack 12: Orphan subcollection message create on non-existent parent chat is DENIED
        await expectLater(
          db
              .collection('chats')
              .doc('dm_mallory_nonexistent')
              .collection('messages')
              .doc('orphan_1')
              .set({
            'id': 'orphan_1',
            'senderId': 'mallory',
            'text': 'Orphan message',
          }),
          throwsA(isA<FirebaseException>()),
        );
      },
    );
  });

  // ===========================================================================
  // F. DEEP ADVERSARIAL EDGE CASES (CLOCK SKEW, PRE-WATERMARK LEGACY, UNMERGED ISOLATION)
  // ===========================================================================
  group('F. Deep Adversarial Edge Cases (Clock Skew, Pre-Watermark Merge, Role Isolation)', () {
    testWidgets(
      'cross-device clock skew (+5 min ahead artist): opening chat clears unread to 0 with NO infinite write loop, persists across re-login, and monotonic reply stays after future message',
      (tester) async {
        final rawDb = FakeFirebaseFirestore();
        const clientUid = 'client_skew';
        const artistUid = 'artist_skew';
        final threadId = MessageThread.canonicalThreadId(
          clientId: clientUid,
          artistId: artistUid,
        );
        final db = AdversarialRuleFirestore(inner: rawDb, authUid: clientUid);
        AuthService.devMockUser = _mockDevUser(clientUid, displayName: 'Skew Client');

        // Artist's clock is 5 minutes ahead of client's clock!
        final futureArtistTs = DateTime.now().add(const Duration(minutes: 5));
        await rawDb.collection('chats').doc(threadId).set({
          'id': threadId,
          'clientId': clientUid,
          'artistId': artistUid,
          'clientName': 'Skew Client',
          'artistName': 'Skew Artist',
          'studioName': 'Clock Studio',
          'participants': [clientUid, artistUid],
          'lastMessage': 'From the future!',
          'lastMessageTime': futureArtistTs.toIso8601String(),
          'unreadCount': 1,
          'clientUnreadCount': 1,
          'artistUnreadCount': 0,
          'createdAt': futureArtistTs.toIso8601String(),
          'messages': [
            {
              'id': 'm_future_1',
              'senderId': artistUid,
              'senderName': 'Skew Artist',
              'text': 'From the future!',
              'timestamp': futureArtistTs.toIso8601String(),
              'isFromArtist': true,
              'type': 'text',
            },
          ],
        });

        // Attach live listener & hydrate
        BookingSyncService.ensureUserChatsListener(clientUid, firestore: db);
        await tester.pump(const Duration(milliseconds: 50));
        expect(MessageThread.totalUnreadCountForClient(clientUid), 1);

        // Open ChatConversationScreen -> must mark read cleanly (NO infinite write loop!)
        await tester.pumpWidget(
          MaterialApp(
            home: ChatConversationScreen(
              thread: MessageThread.liveThreads.first,
              isArtistView: false,
              firestore: db,
            ),
          ),
        );
        await tester.pumpAndSettle();

        final docAfterOpen =
            (await rawDb.collection('chats').doc(threadId).get()).data()!;
        expect(docAfterOpen['clientUnreadCount'], 0);
        expect(MessageThread.totalUnreadCountForClient(clientUid), 0);
        final writesAfterOpen = db.writeCountsByPath['chats/$threadId'] ?? 0;
        expect(writesAfterOpen, lessThanOrEqualTo(2));

        // Wait a beat to confirm ZERO runaway write loop!
        await tester.pump(const Duration(milliseconds: 100));
        expect(db.writeCountsByPath['chats/$threadId'], writesAfterOpen);

        // Client replies from ChatConversationScreen -> monotonic timestamp MUST stay AFTER futureArtistTs!
        await tester.enterText(find.byType(TextField), 'Got it, see you then!');
        await tester.pump();
        await tester.tap(find.byKey(const Key('chat_send_button')));
        await tester.pumpAndSettle();

        final docAfterReply =
            (await rawDb.collection('chats').doc(threadId).get()).data()!;
        final msgsAfterReply = (docAfterReply['messages'] as List)
            .map((m) => ChatMessage.fromMap(Map<String, dynamic>.from(m as Map)))
            .toList();
        expect(msgsAfterReply.length, 2);
        expect(msgsAfterReply.last.text, 'Got it, see you then!');
        expect(msgsAfterReply.last.timestamp.isAfter(futureArtistTs), isTrue);
        expect(docAfterReply['lastMessage'], 'Got it, see you then!');
        expect(docAfterReply['clientUnreadCount'], 0);
        expect(docAfterReply['artistUnreadCount'], 1);

        // Unmount, sign out, and re-login as client -> MUST remain 0 unread!
        await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));
        await tester.pumpAndSettle();
        BookingSyncService.resetSyncState();
        await BookingSyncService.hydrateClientDataFromCloud(
          clientUid,
          firestore: db,
        );
        expect(MessageThread.totalUnreadCountForClient(clientUid), 0);
        expect(MessageThread.liveThreads.first.messages.last.text, 'Got it, see you then!');
        expect(db.ruleViolations, isEmpty);
      },
    );

    test(
      'pre-watermark read legacy doc (unread=0, lastReadAt=null) merged with older watermarked doc NEVER resurrects unread, while preserving genuinely unread messages',
      () async {
        final rawDb = FakeFirebaseFirestore();
        const clientUid = 'client_prewm';
        const artistUid = 'artist_prewm';
        final canonicalId = MessageThread.canonicalThreadId(
          clientId: clientUid,
          artistId: artistUid,
        );
        final db = AdversarialRuleFirestore(inner: rawDb, authUid: clientUid);
        AuthService.devMockUser = _mockDevUser(clientUid);

        final t09 = DateTime(2026, 11, 10, 9, 0);
        final t10 = DateTime(2026, 11, 10, 10, 0);
        final t11 = DateTime(2026, 11, 10, 11, 0);

        // Doc 1: pre-watermark legacy doc ALREADY READ (unreadCount: 0, clientLastReadAt: null) with msg @ 11:00
        await rawDb.collection('chats').doc('thread_booking_prewm_read').set({
          'id': 'thread_booking_prewm_read',
          'clientId': clientUid,
          'artistId': artistUid,
          'clientName': 'PreWM Client',
          'artistName': 'PreWM Artist',
          'studioName': 'Studio',
          'participants': [clientUid, artistUid],
          'lastMessage': 'Already read in old app',
          'lastMessageTime': t11.toIso8601String(),
          'unreadCount': 0,
          'messages': [
            {
              'id': 'm_old_read',
              'senderId': artistUid,
              'senderName': 'PreWM Artist',
              'text': 'Already read in old app',
              'timestamp': t11.toIso8601String(),
              'isFromArtist': true,
              'type': 'text',
            },
          ],
        });

        // Doc 2: watermarked legacy doc with clientLastReadAt = 10:00 and unread = 0
        await rawDb.collection('chats').doc('thread_custom_watermarked').set({
          'id': 'thread_custom_watermarked',
          'clientId': clientUid,
          'artistId': artistUid,
          'clientName': 'PreWM Client',
          'artistName': 'PreWM Artist',
          'studioName': 'Studio',
          'participants': [clientUid, artistUid],
          'lastMessage': 'Earlier message',
          'lastMessageTime': t09.toIso8601String(),
          'clientUnreadCount': 0,
          'artistUnreadCount': 0,
          'clientLastReadAt': t10.toIso8601String(),
          'messages': [
            {
              'id': 'm_earlier',
              'senderId': artistUid,
              'senderName': 'PreWM Artist',
              'text': 'Earlier message',
              'timestamp': t09.toIso8601String(),
              'isFromArtist': true,
              'type': 'text',
            },
          ],
        });

        await BookingSyncService.hydrateClientDataFromCloud(
          clientUid,
          firestore: db,
        );

        expect(MessageThread.liveThreads.length, 1);
        expect(MessageThread.liveThreads.first.id, canonicalId);
        // BOTH docs had 0 unread -> MUST stay 0 (m_old_read MUST NOT resurrect!)
        expect(MessageThread.liveThreads.first.clientUnreadCount, 0);
        final cData = (await rawDb.collection('chats').doc(canonicalId).get()).data()!;
        expect(cData['clientUnreadCount'], 0);
        expect(db.ruleViolations, isEmpty);

        // Now verify Case 2: a 3rd doc WITH a real unread msg @ 10:30 STILL counts as 1 unread!
        final t1030 = DateTime(2026, 11, 10, 10, 30);
        await rawDb.collection('chats').doc('thread_resched_real_unread').set({
          'id': 'thread_resched_real_unread',
          'clientId': clientUid,
          'artistId': artistUid,
          'clientName': 'PreWM Client',
          'artistName': 'PreWM Artist',
          'studioName': 'Studio',
          'participants': [clientUid, artistUid],
          'lastMessage': 'Genuinely unread reschedule',
          'lastMessageTime': t1030.toIso8601String(),
          'clientUnreadCount': 1,
          'artistUnreadCount': 0,
          'messages': [
            {
              'id': 'm_real_unread',
              'senderId': artistUid,
              'senderName': 'PreWM Artist',
              'text': 'Genuinely unread reschedule',
              'timestamp': t1030.toIso8601String(),
              'isFromArtist': true,
              'type': 'text',
            },
          ],
        });

        BookingSyncService.resetSyncState();
        await BookingSyncService.hydrateClientDataFromCloud(
          clientUid,
          firestore: db,
        );
        expect(MessageThread.liveThreads.first.clientUnreadCount, 1);
        expect(db.ruleViolations, isEmpty);
      },
    );

    test(
      'concurrent migration with no lastReadAt preserves mid-migration message unread count (3, not 2) without double-counting on second device',
      () async {
        final rawDb = FakeFirebaseFirestore();
        const clientUid = 'client_concur_null';
        const artistUid = 'artist_concur_null';
        final canonicalId = MessageThread.canonicalThreadId(
          clientId: clientUid,
          artistId: artistUid,
        );
        final t1 = DateTime(2026, 11, 15, 9, 0);
        final t2 = DateTime(2026, 11, 15, 10, 0);
        final t3 = DateTime(2026, 11, 15, 11, 0);

        // Legacy doc with 1 unread artist message (no clientLastReadAt)
        await rawDb.collection('chats').doc('thread_booking_C1').set({
          'id': 'thread_booking_C1',
          'clientId': clientUid,
          'artistId': artistUid,
          'clientName': 'Concur Client',
          'artistName': 'Concur Artist',
          'studioName': 'Studio',
          'participants': [clientUid, artistUid],
          'lastMessage': 'Legacy unread',
          'lastMessageTime': t1.toIso8601String(),
          'unreadCount': 1,
          'messages': [
            {
              'id': 'm_leg',
              'senderId': artistUid,
              'senderName': 'Concur Artist',
              'text': 'Legacy unread',
              'timestamp': t1.toIso8601String(),
              'isFromArtist': true,
              'type': 'text',
            },
          ],
        });

        // Existing canonical doc with 1 unread artist message (no clientLastReadAt)
        await rawDb.collection('chats').doc(canonicalId).set({
          'id': canonicalId,
          'clientId': clientUid,
          'artistId': artistUid,
          'clientName': 'Concur Client',
          'artistName': 'Concur Artist',
          'studioName': 'Studio',
          'participants': [clientUid, artistUid],
          'lastMessage': 'Canonical msg 1',
          'lastMessageTime': t2.toIso8601String(),
          'unreadCount': 1,
          'clientUnreadCount': 1,
          'artistUnreadCount': 0,
          'createdAt': t2.toIso8601String(),
          'messages': [
            {
              'id': 'm_c1',
              'senderId': artistUid,
              'senderName': 'Concur Artist',
              'text': 'Canonical msg 1',
              'timestamp': t2.toIso8601String(),
              'isFromArtist': true,
              'type': 'text',
            },
          ],
        });

        final gate = Completer<void>();
        final paused = Completer<void>();
        final deviceADb = AdversarialRuleFirestore(inner: rawDb, authUid: clientUid);
        deviceADb.readGates['artists/$artistUid'] = () async {
          if (!paused.isCompleted) paused.complete();
          await gate.future;
        };

        AuthService.devMockUser = _mockDevUser(clientUid);
        final hydrateA = BookingSyncService.hydrateClientDataFromCloud(
          clientUid,
          firestore: deviceADb,
        );
        await paused.future;

        // While Device A is paused mid-migration, Artist sends m_c2 to canonical doc (clientUnreadCount -> 2)
        await rawDb.collection('chats').doc(canonicalId).update({
          'lastMessage': 'Canonical msg 2',
          'lastMessageTime': t3.toIso8601String(),
          'clientUnreadCount': 2,
          'unreadCount': 2,
          'messages': [
            {
              'id': 'm_c1',
              'senderId': artistUid,
              'senderName': 'Concur Artist',
              'text': 'Canonical msg 1',
              'timestamp': t2.toIso8601String(),
              'isFromArtist': true,
              'type': 'text',
            },
            {
              'id': 'm_c2',
              'senderId': artistUid,
              'senderName': 'Concur Artist',
              'text': 'Canonical msg 2',
              'timestamp': t3.toIso8601String(),
              'isFromArtist': true,
              'type': 'text',
            },
          ],
        });

        gate.complete();
        await hydrateA;

        final canonicalDoc =
            (await rawDb.collection('chats').doc(canonicalId).get()).data()!;
        expect((canonicalDoc['messages'] as List).length, 3);
        // m_leg + m_c1 + m_c2 = 3 unread!
        expect(canonicalDoc['clientUnreadCount'], 3);
        expect(deviceADb.ruleViolations, isEmpty);
      },
    );

    test(
      'marking an unmerged legacy doc read as client clears ONLY clientUnreadCount without wiping artistUnreadCount',
      () async {
        final rawDb = FakeFirebaseFirestore();
        const clientUid = 'client_iso';
        const artistUid = 'artist_iso';
        final canonicalId = MessageThread.canonicalThreadId(
          clientId: clientUid,
          artistId: artistUid,
        );
        final db = AdversarialRuleFirestore(inner: rawDb, authUid: clientUid);
        AuthService.devMockUser = _mockDevUser(clientUid);
        final t1 = DateTime(2026, 11, 15, 10, 0);

        await rawDb.collection('chats').doc(canonicalId).set({
          'id': canonicalId,
          'clientId': clientUid,
          'artistId': artistUid,
          'participants': [clientUid, artistUid],
          'clientUnreadCount': 1,
          'artistUnreadCount': 2,
          'createdAt': t1.toIso8601String(),
          'messages': [],
        });
        await rawDb.collection('chats').doc('thread_unmerged_legacy').set({
          'id': 'thread_unmerged_legacy',
          'clientId': clientUid,
          'artistId': artistUid,
          'participants': [clientUid, artistUid],
          'clientUnreadCount': 1,
          'artistUnreadCount': 3,
          'createdAt': t1.toIso8601String(),
          'messages': [],
        });

        await BookingSyncService.markThreadAsRead(
          threadId: canonicalId,
          isArtistView: false,
          legacyThreadIds: const ['thread_unmerged_legacy'],
          firestore: db,
        );

        final legacyDoc =
            (await rawDb.collection('chats').doc('thread_unmerged_legacy').get())
                .data()!;
        expect(legacyDoc['clientUnreadCount'], 0);
        // Unmerged legacy doc MUST NOT have artistUnreadCount wiped by client read!
        expect(legacyDoc['artistUnreadCount'], 3);
        expect(db.ruleViolations, isEmpty);
      },
    );

    test(
      'ensureUserChatsListener immediately purges foreign account threads even when no prior listener was attached',
      () {
        final rawDb = FakeFirebaseFirestore();
        // Seed Account A's thread directly (simulating prior one-shot hydration with no active listener)
        MessageThread.liveThreads.add(
          MessageThread(
            id: 'dm_foreign_A_artist_1',
            clientId: 'foreign_A',
            artistId: 'artist_1',
            clientName: 'Foreign A',
            artistName: 'Artist 1',
            artistAvatar: '',
            studioName: 'Studio',
            lastMessage: 'Private A',
            lastMessageTime: DateTime.now(),
            clientUnreadCount: 5,
          ),
        );

        // Attach listener for Account B directly (previousUid == null)
        BookingSyncService.ensureUserChatsListener('user_B', firestore: rawDb);

        // Foreign A's thread MUST be purged synchronously before any snapshot even arrives!
        expect(MessageThread.liveThreads, isEmpty);
      },
    );
  });
}
