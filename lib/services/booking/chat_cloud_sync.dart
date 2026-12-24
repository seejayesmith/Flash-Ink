import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import '../../features/messages/domain/models/message_thread.dart';
import '../../repositories/artist_dashboard_repository.dart';

/// Handles Cloud Firestore persistence for direct-message threads, per-role
/// unread counters/read watermarks, and canonical thread updates.
class ChatCloudSync {
  const ChatCloudSync._();

  static final Map<String, DateTime> _pendingLocalReads = <String, DateTime>{};
  static final Set<String> _migratingCanonicalIds = <String>{};
  static final Map<String, Future<void>> _threadLocks = <String, Future<void>>{};

  static String _pendingReadKey(String threadId, bool isArtistView) =>
      '${threadId.trim()}:${isArtistView ? 'artist' : 'client'}';

  /// Serializes concurrent async mutations targeting the same [threadId]
  /// in-process (complementing Firestore server-side transactions).
  static Future<T> withThreadLock<T>(
    String threadId,
    Future<T> Function() action,
  ) async {
    final key = threadId.trim();
    if (key.isEmpty) return action();

    final prev = _threadLocks[key] ?? Future<void>.value();
    final completer = Completer<void>();
    final nextTail = prev.catchError((_) {}).whenComplete(() => completer.future);
    _threadLocks[key] = nextTail;

    try {
      await prev.catchError((_) {});
      return await action();
    } finally {
      completer.complete();
      if (identical(_threadLocks[key], nextTail)) {
        _threadLocks.remove(key);
      }
    }
  }

  /// Clears transient in-flight read and migration guards (called on sign-out).
  static void clearTransientState() {
    _pendingLocalReads.clear();
    _migratingCanonicalIds.clear();
  }

  /// Records a monotonic optimistic local read timestamp for [threadId] and any
  /// merged legacy IDs so stale in-flight snapshots cannot resurrect unread badges.
  static void registerPendingLocalRead(
    String threadId, {
    required bool isArtistView,
    DateTime? readAt,
    List<String> legacyThreadIds = const [],
  }) {
    final now = readAt ?? DateTime.now();
    final keys = <String>{
      if (threadId.trim().isNotEmpty) _pendingReadKey(threadId, isArtistView),
      for (final legacyId in legacyThreadIds)
        if (legacyId.trim().isNotEmpty) _pendingReadKey(legacyId, isArtistView),
    };
    for (final key in keys) {
      final existing = _pendingLocalReads[key];
      if (existing == null || now.isAfter(existing)) {
        _pendingLocalReads[key] = now;
      }
    }
  }

  /// Tracks whether [canonicalId] currently has an active legacy backfill write.
  static bool tryBeginMigration(String canonicalId) =>
      _migratingCanonicalIds.add(canonicalId);

  static void endMigration(String canonicalId) {
    _migratingCanonicalIds.remove(canonicalId);
  }

  /// Protects optimistic local reads from being reverted by stale in-flight
  /// Firestore snapshots before the cloud write settles — checking both the
  /// canonical thread ID and any [MessageThread.mergedLegacyIds].
  static MessageThread applyPendingReadProtection(MessageThread thread) {
    var resolved = thread;

    DateTime? resolveLatestPending(bool isArtistView, List<String> matchedKeys) {
      DateTime? latest;
      final candidates = <String>{
        thread.id.trim(),
        ...thread.mergedLegacyIds.map((id) => id.trim()),
      }.where((id) => id.isNotEmpty);

      for (final id in candidates) {
        final key = _pendingReadKey(id, isArtistView);
        final ts = _pendingLocalReads[key];
        if (ts != null) {
          matchedKeys.add(key);
          if (latest == null || ts.isAfter(latest)) {
            latest = ts;
          }
        }
      }
      return latest;
    }

    final clientKeys = <String>[];
    final pendingClientRead = resolveLatestPending(false, clientKeys);
    if (pendingClientRead != null) {
      final remoteRead = resolved.clientLastReadAt;
      if (remoteRead != null && !remoteRead.isBefore(pendingClientRead)) {
        for (final k in clientKeys) {
          _pendingLocalReads.remove(k);
        }
      } else {
        final hasNewerArtistMsg = resolved.messages.any(
          (m) => m.isFromArtist && m.timestamp.isAfter(pendingClientRead),
        );
        if (!hasNewerArtistMsg) {
          resolved = resolved.copyWith(
            clientUnreadCount: 0,
            clientLastReadAt: pendingClientRead,
          );
        } else {
          for (final k in clientKeys) {
            _pendingLocalReads.remove(k);
          }
        }
      }
    }

    final artistKeys = <String>[];
    final pendingArtistRead = resolveLatestPending(true, artistKeys);
    if (pendingArtistRead != null) {
      final remoteRead = resolved.artistLastReadAt;
      if (remoteRead != null && !remoteRead.isBefore(pendingArtistRead)) {
        for (final k in artistKeys) {
          _pendingLocalReads.remove(k);
        }
      } else {
        final hasNewerClientMsg = resolved.messages.any(
          (m) => !m.isFromArtist && m.timestamp.isAfter(pendingArtistRead),
        );
        if (!hasNewerClientMsg) {
          resolved = resolved.copyWith(
            artistUnreadCount: 0,
            artistLastReadAt: pendingArtistRead,
          );
        } else {
          for (final k in artistKeys) {
            _pendingLocalReads.remove(k);
          }
        }
      }
    }

    return resolved;
  }

  static String _sanitizeAvatar(String? primary, String fallback) {
    if (primary != null &&
        primary.trim().isNotEmpty &&
        !primary.trim().startsWith('local://')) {
      return primary.trim();
    }
    if (fallback.trim().isNotEmpty && !fallback.trim().startsWith('local://')) {
      return fallback.trim();
    }
    return '';
  }

  static FirebaseFirestore? _resolveDb(FirebaseFirestore? firestore) {
    if (firestore != null) return firestore;
    try {
      return FirebaseFirestore.instance;
    } catch (_) {
      return null;
    }
  }

  static DateTime? _latestDateTime(Iterable<DateTime?> dates) {
    DateTime? best;
    for (final d in dates) {
      if (d == null) continue;
      if (best == null || d.isAfter(best)) best = d;
    }
    return best;
  }

  static DateTime? _latestMessageTimestamp(Iterable<ChatMessage> messages) {
    DateTime? best;
    for (final m in messages) {
      if (best == null || m.timestamp.isAfter(best)) {
        best = m.timestamp;
      }
    }
    return best;
  }

  static List<ChatMessage> _appendOrReplaceMessage(
    List<ChatMessage> existing,
    ChatMessage incoming,
  ) {
    final idx = existing.indexWhere((m) => m.id == incoming.id);
    if (idx == -1) {
      return <ChatMessage>[...existing, incoming];
    }
    final updated = List<ChatMessage>.from(existing);
    updated[idx] = incoming;
    return updated;
  }

  /// Marks [threadId] as read for either Artist Mode or Client Mode both locally
  /// and in Cloud Firestore so the read state persists across account switches.
  static Future<void> markThreadAsRead({
    required String threadId,
    required bool isArtistView,
    required List<Map<String, dynamic>> syncedPayloads,
    required bool enableCloudWrites,
    List<String> legacyThreadIds = const [],
    DateTime? readAt,
    DateTime? seenThrough,
    FirebaseFirestore? firestore,
  }) async {
    final cleanId = threadId.trim();
    if (cleanId.isEmpty) return;

    final existing = MessageThread.findExistingThread(threadId: cleanId);
    final resolvedCanonicalId = existing?.id ?? cleanId;

    // When no explicit readAt is provided, advance the watermark to at least the
    // latest message timestamp already visible to the reader so cross-device clock
    // skew (e.g., sender clock ahead by several minutes) never leaves viewed
    // messages permanently unread or causes snapshot write loops.
    final now = readAt ??
        _latestDateTime([
          DateTime.now(),
          seenThrough,
          if (existing != null) _latestMessageTimestamp(existing.messages),
        ])!;
    final nowIso = now.toIso8601String();
    final allLegacyIds = <String>{
      ...legacyThreadIds
          .map((id) => id.trim())
          .where((id) => id.isNotEmpty && id != resolvedCanonicalId),
      if (existing != null)
        ...existing.mergedLegacyIds
            .map((id) => id.trim())
            .where((id) => id.isNotEmpty && id != resolvedCanonicalId),
      if (cleanId != resolvedCanonicalId) cleanId,
    };

    registerPendingLocalRead(
      resolvedCanonicalId,
      isArtistView: isArtistView,
      readAt: now,
      legacyThreadIds: allLegacyIds.toList(growable: false),
    );

    MessageThread.markThreadAsRead(
      resolvedCanonicalId,
      isArtistView: isArtistView,
      readAt: now,
    );

    // Strictly mutable keys so Firestore rules `areImmutableFieldsUnchanged` always passes.
    final updatePayload = <String, dynamic>{
      if (isArtistView) ...{
        'artistUnreadCount': 0,
        'artistLastReadAt': nowIso,
      } else ...{
        'clientUnreadCount': 0,
        'clientLastReadAt': nowIso,
        'unreadCount': 0,
      },
      'updatedAt': nowIso,
    };

    syncedPayloads.add({
      'collection': 'chats',
      'threadId': resolvedCanonicalId,
      'action': 'mark_read',
      'data': updatePayload,
    });

    if (!enableCloudWrites && firestore == null) return;
    final db = _resolveDb(firestore);
    if (db == null) return;

    await withThreadLock(resolvedCanonicalId, () async {
      try {
        final docRef = db.collection('chats').doc(resolvedCanonicalId);
        await db.runTransaction((tx) async {
          final snap = await tx.get(docRef);
          if (!snap.exists) return;

          final data = snap.data() ?? const <String, dynamic>{};
          final parsed = MessageThread.fromMap(data, resolvedCanonicalId);
          final existingReadAt = parsed.lastReadAtFor(isArtistView: isArtistView);

          // Never let a delayed/older readAt regress a newer read watermark.
          if (existingReadAt != null && now.isBefore(existingReadAt)) {
            return;
          }

          final effectiveReadAt = existingReadAt != null &&
                  existingReadAt.isAfter(now)
              ? existingReadAt
              : now;
          final effectiveReadIso = effectiveReadAt.toIso8601String();

          // If a newer message from the other party arrived strictly AFTER `now`
          // while this read was in-flight, keep those newer messages unread!
          final newerFromOtherCount = parsed.messages
              .where((m) =>
                  (isArtistView ? !m.isFromArtist : m.isFromArtist) &&
                  m.timestamp.isAfter(effectiveReadAt))
              .length;

          final resolvedUnread = newerFromOtherCount;
          final currentUnread = parsed.unreadCountFor(isArtistView: isArtistView);
          if (existingReadAt != null &&
              !effectiveReadAt.isAfter(existingReadAt) &&
              currentUnread == resolvedUnread) {
            return;
          }

          final txUpdate = <String, dynamic>{
            if (isArtistView) ...{
              'artistUnreadCount': resolvedUnread,
              'artistLastReadAt': effectiveReadIso,
            } else ...{
              'clientUnreadCount': resolvedUnread,
              'clientLastReadAt': effectiveReadIso,
              'unreadCount': resolvedUnread,
            },
            'updatedAt': DateTime.now().toIso8601String(),
          };
          tx.update(docRef, txUpdate);
        });

        for (final legacyId in allLegacyIds) {
          try {
            final legacyRef = db.collection('chats').doc(legacyId);
            final legacySnap = await legacyRef.get();
            if (legacySnap.exists) {
              final legacyData = legacySnap.data() ?? const <String, dynamic>{};
              final isAlreadyMerged =
                  (legacyData['mergedInto']?.toString().trim() ?? '').isNotEmpty;
              await legacyRef.update({
                if (isAlreadyMerged) ...{
                  'clientUnreadCount': 0,
                  'artistUnreadCount': 0,
                  'unreadCount': 0,
                } else if (isArtistView) ...{
                  'artistUnreadCount': 0,
                } else ...{
                  'clientUnreadCount': 0,
                  'unreadCount': 0,
                },
                if (isArtistView)
                  'artistLastReadAt': nowIso
                else
                  'clientLastReadAt': nowIso,
                'updatedAt': nowIso,
              });
            }
          } catch (_) {}
        }
      } catch (e) {
        debugPrint(
          '[BookingSyncService] Offline/local fallback for markThreadAsRead $resolvedCanonicalId: $e',
        );
      }
    });
  }

  /// Lightweight avatar-only patch that never touches `messages` or unread counters.
  static Future<void> syncAvatarMetadataOnly({
    required String threadId,
    String? clientAvatar,
    String? artistAvatar,
    required bool enableCloudWrites,
    FirebaseFirestore? firestore,
  }) async {
    final cleanId = threadId.trim();
    if (cleanId.isEmpty) return;
    if (!enableCloudWrites && firestore == null) return;
    final db = _resolveDb(firestore);
    if (db == null) return;

    final safeClient = _sanitizeAvatar(clientAvatar, '');
    final safeArtist = _sanitizeAvatar(artistAvatar, '');
    if (safeClient.isEmpty && safeArtist.isEmpty) return;

    await withThreadLock(cleanId, () async {
      try {
        final docRef = db.collection('chats').doc(cleanId);
        final snap = await docRef.get();
        if (!snap.exists) return;
        await docRef.update({
          if (safeClient.isNotEmpty) 'clientAvatar': safeClient,
          if (safeArtist.isNotEmpty) 'artistAvatar': safeArtist,
          'updatedAt': DateTime.now().toIso8601String(),
        });
      } catch (e) {
        debugPrint(
          '[BookingSyncService] Offline/local fallback for avatar backfill $cleanId: $e',
        );
      }
    });
  }

  /// Persists a thread to Cloud Firestore safely inside a transaction, creating
  /// it with immutable fields on first write and updating only mutable fields on
  /// subsequent writes without losing concurrent messages or double-incrementing.
  static Future<void> syncChatThreadToCloud(
    MessageThread thread, {
    required String artistId,
    required String Function([String fallback]) resolveCurrentUid,
    required List<Map<String, dynamic>> syncedPayloads,
    required bool enableCloudWrites,
    String? clientId,
    String? clientName,
    String? clientAvatar,
    String? artistAvatar,
    bool syncSubcollectionMessages = true,
    List<ChatMessage>? newMessagesForSubcollection,
    bool? incrementRecipientFromArtist,
    FirebaseFirestore? firestore,
  }) async {
    final effectiveArtistId = artistId.trim().isNotEmpty
        ? artistId.trim()
        : (thread.artistId.trim().isNotEmpty
            ? thread.artistId.trim()
            : resolveCurrentUid('artist_unknown'));
    final effectiveClientId = (clientId != null && clientId.trim().isNotEmpty)
        ? clientId.trim()
        : (thread.clientId != null && thread.clientId!.trim().isNotEmpty
            ? thread.clientId!.trim()
            : resolveCurrentUid('client_unknown'));
    final participants = <String>[effectiveClientId, effectiveArtistId];

    final resolvedClientAvatar =
        _sanitizeAvatar(clientAvatar, thread.clientAvatar);
    final resolvedArtistAvatar =
        _sanitizeAvatar(artistAvatar, thread.artistAvatar);

    final now = DateTime.now();
    final nowIso = now.toIso8601String();
    final earliestMsgTime = thread.messages.isNotEmpty
        ? thread.messages
            .map((m) => m.timestamp)
            .reduce((a, b) => a.isBefore(b) ? a : b)
        : thread.lastMessageTime;

    final threadMap = thread.toMap();
    if (resolvedClientAvatar.isEmpty) {
      threadMap.remove('clientAvatar');
    } else {
      threadMap['clientAvatar'] = resolvedClientAvatar;
    }
    if (resolvedArtistAvatar.isEmpty) {
      threadMap.remove('artistAvatar');
    } else {
      threadMap['artistAvatar'] = resolvedArtistAvatar;
    }
    if (clientName != null && clientName.isNotEmpty) {
      threadMap['clientName'] = clientName;
    }

    // Mutable-only payload (omits immutable keys: participants, clientId, artistId, bookingId, createdAt, depositConfirmed, status).
    final mutablePayload = Map<String, dynamic>.from(threadMap)
      ..remove('participants')
      ..remove('clientId')
      ..remove('artistId')
      ..remove('bookingId')
      ..remove('createdAt')
      ..remove('depositConfirmed')
      ..remove('status');
    mutablePayload['updatedAt'] = nowIso;

    final createPayload = <String, dynamic>{
      ...threadMap,
      'clientId': effectiveClientId,
      'artistId': effectiveArtistId,
      'participants': participants,
      'createdAt': earliestMsgTime.toIso8601String(),
      'updatedAt': nowIso,
    };

    syncedPayloads.add({'collection': 'chats', 'data': createPayload});

    if (!enableCloudWrites && firestore == null) return;
    final db = _resolveDb(firestore);
    if (db == null) return;

    await withThreadLock(thread.id, () async {
      try {
        final docRef = db.collection('chats').doc(thread.id);
        await db.runTransaction((tx) async {
          final existingSnap = await tx.get(docRef);
          if (!existingSnap.exists) {
            tx.set(docRef, createPayload);
            return;
          }

          final existingData = existingSnap.data() ?? const <String, dynamic>{};
          final existingParsed = MessageThread.fromMap(existingData, thread.id);
          final existingIds = existingParsed.messages.map((m) => m.id).toSet();
          final candidateNewMsgs = newMessagesForSubcollection ?? thread.messages;
          final hasBrandNewMessage = candidateNewMsgs.any(
            (m) => !existingIds.contains(m.id),
          );

          final mergedMessages = MessageThread.mergeMessages(
            existingParsed.messages,
            thread.messages,
          );
          final latestMessage =
              mergedMessages.isNotEmpty ? mergedMessages.last : null;
          DateTime latestTime = thread.lastMessageTime;
          String latestPreview = thread.lastMessage;
          if (existingParsed.lastMessageTime.isAfter(latestTime)) {
            latestTime = existingParsed.lastMessageTime;
            latestPreview = existingParsed.lastMessage;
          }
          if (latestMessage != null &&
              (latestMessage.timestamp.isAfter(latestTime) ||
                  latestPreview.trim().isEmpty)) {
            latestTime = latestMessage.timestamp;
            latestPreview = latestMessage.previewText;
          }

          final updatePayload = Map<String, dynamic>.from(mutablePayload)
            ..['messages'] = mergedMessages.map((m) => m.toMap()).toList()
            ..['lastMessage'] = latestPreview
            ..['lastMessageTime'] = latestTime.toIso8601String()
            ..['updatedAt'] = nowIso;

          if (incrementRecipientFromArtist == true) {
            final nextClientUnread = hasBrandNewMessage
                ? existingParsed.clientUnreadCount + 1
                : existingParsed.clientUnreadCount;
            final senderReadAt = _latestDateTime([
              now,
              existingParsed.artistLastReadAt,
              thread.artistLastReadAt,
              latestTime,
            ])!;
            updatePayload['artistUnreadCount'] = 0;
            updatePayload['artistLastReadAt'] = senderReadAt.toIso8601String();
            updatePayload['clientUnreadCount'] = nextClientUnread;
            updatePayload['unreadCount'] = nextClientUnread;
          } else if (incrementRecipientFromArtist == false) {
            final nextArtistUnread = hasBrandNewMessage
                ? existingParsed.artistUnreadCount + 1
                : existingParsed.artistUnreadCount;
            final senderReadAt = _latestDateTime([
              now,
              existingParsed.clientLastReadAt,
              thread.clientLastReadAt,
              latestTime,
            ])!;
            updatePayload['clientUnreadCount'] = 0;
            updatePayload['clientLastReadAt'] = senderReadAt.toIso8601String();
            updatePayload['unreadCount'] = 0;
            updatePayload['artistUnreadCount'] = nextArtistUnread;
          } else {
            // Metadata/avatar-only update: never clobber unread counts in Firestore.
            updatePayload.remove('clientUnreadCount');
            updatePayload.remove('artistUnreadCount');
            updatePayload.remove('unreadCount');
          }

          // Keep any existing read watermarks if incoming thread doesn't have newer ones.
          if (incrementRecipientFromArtist != false &&
              existingParsed.clientLastReadAt != null &&
              (thread.clientLastReadAt == null ||
                  existingParsed.clientLastReadAt!
                      .isAfter(thread.clientLastReadAt!))) {
            updatePayload['clientLastReadAt'] =
                existingParsed.clientLastReadAt!.toIso8601String();
          }
          if (incrementRecipientFromArtist != true &&
              existingParsed.artistLastReadAt != null &&
              (thread.artistLastReadAt == null ||
                  existingParsed.artistLastReadAt!
                      .isAfter(thread.artistLastReadAt!))) {
            updatePayload['artistLastReadAt'] =
                existingParsed.artistLastReadAt!.toIso8601String();
          }

          tx.update(docRef, updatePayload);
        });

        if (syncSubcollectionMessages) {
          final currentUid = resolveCurrentUid('');
          final toWrite = newMessagesForSubcollection ?? thread.messages;
          for (final msg in toWrite) {
            // Firestore rules require senderId == request.auth.uid on message create
            // and disallow updates on existing message docs.
            if (currentUid.isNotEmpty && msg.senderId != currentUid) {
              continue;
            }
            try {
              final msgRef = docRef.collection('messages').doc(msg.id);
              final msgSnap = await msgRef.get();
              if (!msgSnap.exists) {
                await msgRef.set(msg.toMap());
              }
            } catch (_) {}
          }
        }
      } catch (e) {
        debugPrint(
          '[BookingSyncService] Offline/local fallback for chat thread ${thread.id}: $e',
        );
      }
    });
  }

  /// Appends [message] to an existing thread (or creates the canonical thread),
  /// clears ONLY the sender's unread count, and increments ONLY the recipient's
  /// unread count in both local memory and Cloud Firestore (idempotently by message ID).
  static Future<void> appendAndSyncChatMessage({
    required String threadId,
    required ChatMessage message,
    required List<Map<String, dynamic>> syncedPayloads,
    required bool enableCloudWrites,
    String Function([String fallback])? resolveCurrentUid,
    FirebaseFirestore? firestore,
  }) async {
    final now = DateTime.now();
    final nowIso = now.toIso8601String();
    final senderIsArtist = message.isFromArtist;

    final threads = MessageThread.activeThreads;
    final idx = threads.indexWhere(
      (t) => t.id == threadId || t.mergedLegacyIds.contains(threadId),
    );

    MessageThread? updatedLocalThread;
    var effectiveThreadId = threadId;

    if (idx != -1) {
      final existing = threads[idx];
      effectiveThreadId = existing.id;
      final alreadyExists = existing.messages.any((m) => m.id == message.id);
      final updatedMessages = _appendOrReplaceMessage(
        existing.messages,
        message,
      );
      final nextLastTime = message.timestamp.isAfter(existing.lastMessageTime)
          ? message.timestamp
          : existing.lastMessageTime;
      final nextLastPreview = !alreadyExists ||
              message.timestamp.isAfter(existing.lastMessageTime) ||
              existing.lastMessage.trim().isEmpty
          ? message.previewText
          : existing.lastMessage;
      final nextClientUnread = senderIsArtist
          ? (alreadyExists
              ? existing.clientUnreadCount
              : existing.clientUnreadCount + 1)
          : 0;
      final nextArtistUnread = senderIsArtist
          ? 0
          : (alreadyExists
              ? existing.artistUnreadCount
              : existing.artistUnreadCount + 1);
      final senderReadAt = _latestDateTime([
        now,
        senderIsArtist ? existing.artistLastReadAt : existing.clientLastReadAt,
        nextLastTime,
        _latestMessageTimestamp(updatedMessages),
      ])!;

      updatedLocalThread = existing.copyWith(
        lastMessage: nextLastPreview,
        lastMessageTime: nextLastTime,
        clientUnreadCount: nextClientUnread,
        artistUnreadCount: nextArtistUnread,
        clientLastReadAt: senderIsArtist ? existing.clientLastReadAt : senderReadAt,
        artistLastReadAt: senderIsArtist ? senderReadAt : existing.artistLastReadAt,
        messages: updatedMessages,
      );
      threads.removeAt(idx);
      threads.insert(0, updatedLocalThread);

      registerPendingLocalRead(
        effectiveThreadId,
        isArtistView: senderIsArtist,
        readAt: senderReadAt,
        legacyThreadIds: existing.mergedLegacyIds,
      );
      MessageThread.unreadUpdateNotifier.value++;
      ArtistDashboardRepository.notifyPendingRequestsChanged();
    }

    syncedPayloads.add({'collection': 'messages', 'data': message.toMap()});

    if (!enableCloudWrites && firestore == null) return;
    final db = _resolveDb(firestore);
    if (db == null) return;

    await withThreadLock(effectiveThreadId, () async {
      try {
        final docRef = db.collection('chats').doc(effectiveThreadId);
        await db.runTransaction((tx) async {
          final existingSnap = await tx.get(docRef);
          if (existingSnap.exists) {
            final existingData =
                existingSnap.data() ?? const <String, dynamic>{};
            final existingParsed =
                MessageThread.fromMap(existingData, effectiveThreadId);
            final alreadyExists =
                existingParsed.messages.any((m) => m.id == message.id);
            final mergedMsgs = _appendOrReplaceMessage(
              existingParsed.messages,
              message,
            );
            final nextLastTime =
                message.timestamp.isAfter(existingParsed.lastMessageTime)
                    ? message.timestamp
                    : existingParsed.lastMessageTime;
            final nextLastPreview = !alreadyExists ||
                    message.timestamp.isAfter(existingParsed.lastMessageTime) ||
                    existingParsed.lastMessage.trim().isEmpty
                ? message.previewText
                : existingParsed.lastMessage;

            final nextClientUnread = senderIsArtist
                ? (alreadyExists
                    ? existingParsed.clientUnreadCount
                    : existingParsed.clientUnreadCount + 1)
                : 0;
            final nextArtistUnread = senderIsArtist
                ? 0
                : (alreadyExists
                    ? existingParsed.artistUnreadCount
                    : existingParsed.artistUnreadCount + 1);
            final senderReadAt = _latestDateTime([
              now,
              senderIsArtist
                  ? existingParsed.artistLastReadAt
                  : existingParsed.clientLastReadAt,
              nextLastTime,
              _latestMessageTimestamp(mergedMsgs),
            ])!;
            final senderReadIso = senderReadAt.toIso8601String();

            final updatePayload = <String, dynamic>{
              'lastMessage': nextLastPreview,
              'lastMessageTime': nextLastTime.toIso8601String(),
              'updatedAt': nowIso,
              'messages': mergedMsgs.map((m) => m.toMap()).toList(),
              if (senderIsArtist) ...{
                'artistUnreadCount': 0,
                'artistLastReadAt': senderReadIso,
                'clientUnreadCount': nextClientUnread,
                'unreadCount': nextClientUnread,
              } else ...{
                'clientUnreadCount': 0,
                'clientLastReadAt': senderReadIso,
                'unreadCount': 0,
                'artistUnreadCount': nextArtistUnread,
              },
            };
            tx.update(docRef, updatePayload);
          } else if (updatedLocalThread != null) {
            final effectiveArtistId = updatedLocalThread.artistId.trim().isNotEmpty
                ? updatedLocalThread.artistId.trim()
                : (resolveCurrentUid?.call('artist_unknown') ?? 'artist_unknown');
            final effectiveClientId =
                (updatedLocalThread.clientId != null &&
                        updatedLocalThread.clientId!.trim().isNotEmpty)
                    ? updatedLocalThread.clientId!.trim()
                    : (resolveCurrentUid?.call('client_unknown') ?? 'client_unknown');
            final baseMap = updatedLocalThread.toMap()
              ..remove('participants')
              ..remove('clientId')
              ..remove('artistId')
              ..remove('bookingId')
              ..remove('createdAt');
            final safeClientAvatar =
                _sanitizeAvatar(updatedLocalThread.clientAvatar, '');
            final safeArtistAvatar =
                _sanitizeAvatar(updatedLocalThread.artistAvatar, '');
            if (safeClientAvatar.isEmpty) {
              baseMap.remove('clientAvatar');
            } else {
              baseMap['clientAvatar'] = safeClientAvatar;
            }
            if (safeArtistAvatar.isEmpty) {
              baseMap.remove('artistAvatar');
            } else {
              baseMap['artistAvatar'] = safeArtistAvatar;
            }
            tx.set(docRef, {
              ...baseMap,
              'clientId': effectiveClientId,
              'artistId': effectiveArtistId,
              'participants': [effectiveClientId, effectiveArtistId],
              'createdAt': message.timestamp.toIso8601String(),
              'updatedAt': nowIso,
            });
          }
        });

        final currentUid = resolveCurrentUid?.call('') ?? '';
        if (currentUid.isEmpty || message.senderId == currentUid) {
          try {
            final msgRef = docRef.collection('messages').doc(message.id);
            final msgSnap = await msgRef.get();
            if (!msgSnap.exists) {
              await msgRef.set(message.toMap());
            }
          } catch (_) {}
        }
      } catch (e) {
        debugPrint(
          '[BookingSyncService] Offline/local fallback for chat message ${message.id}: $e',
        );
      }
    });
  }
}
