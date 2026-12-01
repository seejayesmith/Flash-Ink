import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:firebase_core/firebase_core.dart';
// ignore: depend_on_referenced_packages
import 'package:firebase_core_platform_interface/test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flash_ink/core/mock/mock_data_config.dart';
import 'package:flash_ink/features/messages/domain/models/message_thread.dart';
import 'package:flash_ink/features/messages/presentation/screens/chat_conversation_screen.dart';
import 'package:flash_ink/features/messages/presentation/screens/messages_screen.dart';
import 'package:flash_ink/models/artist_dashboard/booking_request.dart';
import 'package:flash_ink/repositories/artist_dashboard_repository.dart';
import 'package:flash_ink/services/booking_sync_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setupFirebaseCoreMocks();

  setUpAll(() async {
    await Firebase.initializeApp();
  });

  setUp(() {
    MockDataConfig.debugOverride = false;
    BookingSyncService.enableCloudWrites = true;
    BookingSyncService.resetSyncState();
    ArtistDashboardRepository.resetMockData();
  });

  tearDown(() {
    BookingSyncService.resetSyncState();
    BookingSyncService.enableCloudWrites = true;
    MockDataConfig.resetDebugOverride();
  });

  group('Persistent per-role read state across account switches', () {
    test('reading a thread persists to Firestore and stays read after sign-out and re-login', () async {
      final fakeDb = FakeFirebaseFirestore();
      const clientUid = 'client_alex';
      const artistUid = 'artist_maya';
      final threadId = MessageThread.canonicalThreadId(
        clientId: clientUid,
        artistId: artistUid,
      );

      final t1 = DateTime(2026, 11, 20, 10, 0);
      await fakeDb.collection('chats').doc(threadId).set({
        'id': threadId,
        'clientId': clientUid,
        'artistId': artistUid,
        'clientName': 'Alex',
        'artistName': 'Maya Ink',
        'studioName': 'Obsidian Atelier',
        'participants': [clientUid, artistUid],
        'lastMessage': 'Hey Alex, excited for Friday!',
        'lastMessageTime': t1.toIso8601String(),
        'unreadCount': 1,
        'clientUnreadCount': 1,
        'artistUnreadCount': 2,
        'createdAt': t1.toIso8601String(),
        'messages': [
          {
            'id': 'm_artist_1',
            'senderId': artistUid,
            'senderName': 'Maya Ink',
            'text': 'Hey Alex, excited for Friday!',
            'timestamp': t1.toIso8601String(),
            'isFromArtist': true,
            'type': 'text',
          },
        ],
      });

      // 1. Client logs in and sees 1 unread message
      await BookingSyncService.hydrateClientDataFromCloud(
        clientUid,
        firestore: fakeDb,
      );
      expect(MessageThread.totalUnreadCountForClient(clientUid), 1);
      expect(MessageThread.liveThreads.first.artistUnreadCount, 2);

      // 2. Client opens and reads the thread -> clears ONLY clientUnreadCount in Firestore
      await BookingSyncService.markThreadAsRead(
        threadId: threadId,
        isArtistView: false,
        firestore: fakeDb,
      );
      expect(MessageThread.totalUnreadCountForClient(clientUid), 0);

      final afterClientRead =
          (await fakeDb.collection('chats').doc(threadId).get()).data()!;
      expect(afterClientRead['clientUnreadCount'], 0);
      expect(afterClientRead['clientLastReadAt'], isNotNull);
      // Artist's unread count must NOT be wiped by the client reading
      expect(afterClientRead['artistUnreadCount'], 2);

      // 3. Switch to Artist account (sign out + hydrate as artist)
      BookingSyncService.resetSyncState();
      expect(MessageThread.liveThreads, isEmpty);

      await BookingSyncService.hydrateArtistDataFromCloud(
        artistUid,
        firestore: fakeDb,
      );
      expect(MessageThread.totalUnreadCountForArtist(artistUid), 2);
      expect(MessageThread.liveThreads.first.clientUnreadCount, 0);

      // Artist reads their side
      await BookingSyncService.markThreadAsRead(
        threadId: threadId,
        isArtistView: true,
        firestore: fakeDb,
      );
      expect(MessageThread.totalUnreadCountForArtist(artistUid), 0);

      // 4. Switch BACK to Client account -> messages MUST stay read (0 unread)!
      BookingSyncService.resetSyncState();
      await BookingSyncService.hydrateClientDataFromCloud(
        clientUid,
        firestore: fakeDb,
      );
      expect(MessageThread.totalUnreadCountForClient(clientUid), 0);
      expect(MessageThread.liveThreads.first.clientUnreadCount, 0);
      expect(MessageThread.liveThreads.first.artistUnreadCount, 0);
    });

    test('sending a message clears sender unread count and increments only recipient unread count in Firestore', () async {
      final fakeDb = FakeFirebaseFirestore();
      const clientUid = 'client_alex';
      const artistUid = 'artist_maya';
      final threadId = MessageThread.canonicalThreadId(
        clientId: clientUid,
        artistId: artistUid,
      );

      final t0 = DateTime(2026, 11, 20, 9, 0);
      final initialThread = MessageThread(
        id: threadId,
        clientId: clientUid,
        artistId: artistUid,
        clientName: 'Alex',
        artistName: 'Maya Ink',
        artistAvatar: '',
        studioName: 'Obsidian Atelier',
        lastMessage: 'Booked!',
        lastMessageTime: t0,
        clientUnreadCount: 0,
        artistUnreadCount: 0,
      );
      MessageThread.addThread(initialThread);
      await BookingSyncService.syncChatThreadToCloud(
        initialThread,
        clientId: clientUid,
        artistId: artistUid,
        firestore: fakeDb,
      );

      // Client sends a message -> artistUnreadCount becomes 1, clientUnreadCount stays 0
      final clientMsg = ChatMessage(
        id: 'm_c_1',
        senderId: clientUid,
        senderName: 'Alex',
        text: 'Can we make it 30 minutes later?',
        timestamp: t0.add(const Duration(minutes: 5)),
        isFromArtist: false,
      );
      await BookingSyncService.appendAndSyncChatMessage(
        threadId: threadId,
        message: clientMsg,
        firestore: fakeDb,
      );

      final afterClientSend =
          (await fakeDb.collection('chats').doc(threadId).get()).data()!;
      expect(afterClientSend['clientUnreadCount'], 0);
      expect(afterClientSend['artistUnreadCount'], 1);

      // Artist replies -> clientUnreadCount becomes 1, artistUnreadCount clears to 0
      final artistReply = ChatMessage(
        id: 'm_a_1',
        senderId: artistUid,
        senderName: 'Maya Ink',
        text: 'Yes, 3:30 PM works great!',
        timestamp: t0.add(const Duration(minutes: 10)),
        isFromArtist: true,
      );
      await BookingSyncService.appendAndSyncChatMessage(
        threadId: threadId,
        message: artistReply,
        firestore: fakeDb,
      );

      final afterArtistReply =
          (await fakeDb.collection('chats').doc(threadId).get()).data()!;
      expect(afterArtistReply['artistUnreadCount'], 0);
      expect(afterArtistReply['clientUnreadCount'], 1);
    });
  });

  group('Canonical thread consolidation & legacy duplicate auto-merge', () {
    test('legacy booking, reschedule, and cancel threads auto-merge into one canonical thread and never resurrect unread counts', () async {
      final fakeDb = FakeFirebaseFirestore();
      const clientUid = 'client_sam';
      const artistUid = 'artist_kora';
      final canonicalId = MessageThread.canonicalThreadId(
        clientId: clientUid,
        artistId: artistUid,
      );

      final t1 = DateTime(2026, 11, 10, 12, 0);
      final t2 = DateTime(2026, 11, 11, 14, 0);
      final t3 = DateTime(2026, 11, 12, 16, 0);

      await fakeDb.collection('chats').doc('thread_booking_B1').set({
        'id': 'thread_booking_B1',
        'clientId': clientUid,
        'artistId': artistUid,
        'clientName': 'Sam',
        'artistName': 'Kora Sol',
        'studioName': 'Velvet Needle',
        'participants': [clientUid, artistUid],
        'lastMessage': 'Flash claimed!',
        'lastMessageTime': t1.toIso8601String(),
        'unreadCount': 1,
        'messages': [
          {
            'id': 'm1',
            'senderId': clientUid,
            'senderName': 'Sam',
            'text': 'Flash claimed!',
            'timestamp': t1.toIso8601String(),
            'isFromArtist': false,
            'type': 'receipt',
          },
        ],
      });

      await fakeDb.collection('chats').doc('thread_resched_A1').set({
        'id': 'thread_resched_A1',
        'clientId': clientUid,
        'artistId': artistUid,
        'clientName': 'Sam',
        'artistName': 'Kora Sol',
        'studioName': 'Velvet Needle',
        'participants': [clientUid, artistUid],
        'lastMessage': 'Rescheduled to Saturday',
        'lastMessageTime': t2.toIso8601String(),
        'unreadCount': 1,
        'messages': [
          {
            'id': 'm2',
            'senderId': artistUid,
            'senderName': 'Kora Sol',
            'text': 'Rescheduled to Saturday',
            'timestamp': t2.toIso8601String(),
            'isFromArtist': true,
            'type': 'text',
          },
        ],
      });

      await fakeDb.collection('chats').doc('thread_cancel_A1').set({
        'id': 'thread_cancel_A1',
        'clientId': clientUid,
        'artistId': artistUid,
        'clientName': 'Sam',
        'artistName': 'Kora Sol',
        'studioName': 'Velvet Needle',
        'participants': [clientUid, artistUid],
        'lastMessage': 'See you next week instead!',
        'lastMessageTime': t3.toIso8601String(),
        'unreadCount': 1,
        'messages': [
          {
            'id': 'm3',
            'senderId': artistUid,
            'senderName': 'Kora Sol',
            'text': 'See you next week instead!',
            'timestamp': t3.toIso8601String(),
            'isFromArtist': true,
            'type': 'text',
          },
        ],
      });

      // Hydrate as client -> merges all 3 legacy docs into ONE canonical thread
      await BookingSyncService.hydrateClientDataFromCloud(
        clientUid,
        firestore: fakeDb,
      );

      expect(MessageThread.liveThreads.length, 1);
      final merged = MessageThread.liveThreads.first;
      expect(merged.id, canonicalId);
      expect(merged.messages.map((m) => m.id).toList(), ['m1', 'm2', 'm3']);
      expect(merged.lastMessage, 'See you next week instead!');
      // m2 & m3 came from artist -> clientUnreadCount == 2; m1 from client -> artistUnreadCount == 1
      expect(merged.clientUnreadCount, 2);
      expect(merged.artistUnreadCount, 1);

      // Verify canonical doc was backfilled and legacy docs were marked merged + zeroed
      final canonicalSnap =
          await fakeDb.collection('chats').doc(canonicalId).get();
      expect(canonicalSnap.exists, isTrue);
      expect((canonicalSnap.data()?['messages'] as List).length, 3);

      for (final legacyId in const [
        'thread_booking_B1',
        'thread_resched_A1',
        'thread_cancel_A1',
      ]) {
        final legacyData =
            (await fakeDb.collection('chats').doc(legacyId).get()).data()!;
        expect(legacyData['mergedInto'], canonicalId);
        expect(legacyData['unreadCount'], 0);
        expect(legacyData['clientUnreadCount'], 0);
        expect(legacyData['artistUnreadCount'], 0);
      }

      // Client reads canonical thread -> sign out -> re-hydrate -> stays 0 and still 1 thread
      await BookingSyncService.markThreadAsRead(
        threadId: canonicalId,
        isArtistView: false,
        firestore: fakeDb,
      );
      BookingSyncService.resetSyncState();
      await BookingSyncService.hydrateClientDataFromCloud(
        clientUid,
        firestore: fakeDb,
      );
      expect(MessageThread.liveThreads.length, 1);
      expect(MessageThread.liveThreads.first.id, canonicalId);
      expect(MessageThread.liveThreads.first.clientUnreadCount, 0);
      expect(MessageThread.liveThreads.first.artistUnreadCount, 1);
    });

    test('proposal, accept, reschedule, and cancel all append to one canonical thread for the same pair', () {
      BookingSyncService.enableCloudWrites = false;
      const clientUid = 'client_taylor';
      const artistUid = 'artist_nova';
      final expectedId = MessageThread.canonicalThreadId(
        clientId: clientUid,
        artistId: artistUid,
      );

      final request = BookingRequest(
        id: 'req_1',
        clientId: clientUid,
        artistId: artistUid,
        clientName: 'Taylor',
        artistName: 'Nova Ink',
        conceptDescription: 'Botanical snake',
        placement: 'Forearm',
        category: 'Fine Line',
        estimatedPrice: 400,
        deposit: 100,
        timeAgo: 'now',
        sketchImageUrl: '',
      );

      ArtistDashboardRepository.sendCustomTimeProposal(
        request,
        proposedSlots: [
          ProposedTimeOption(
            date: DateTime(2026, 12, 10),
            timeSlot: '2:00 PM',
          ),
        ],
      );
      final apt = ArtistDashboardRepository.acceptBookingRequest(
        request,
        scheduledDate: DateTime(2026, 12, 10),
        timeSlot: '2:00 PM',
      );
      ArtistDashboardRepository.rescheduleAppointment(
        apt.id,
        newDate: DateTime(2026, 12, 12),
        newTimeSlot: '4:00 PM',
      );
      ArtistDashboardRepository.cancelAppointment(apt.id, reason: 'Studio shift');

      // Still strictly ONE thread for (client_taylor, artist_nova)!
      expect(MessageThread.liveThreads.length, 1);
      final thread = MessageThread.liveThreads.first;
      expect(thread.id, expectedId);
      // Proposal + receipt + accept msg + reschedule + cancel = 5 messages in one timeline
      expect(thread.messages.length, 5);
      // All initiated by artist -> artist stays at 0, client accumulated unread
      expect(thread.artistUnreadCount, 0);
      expect(thread.clientUnreadCount, 4);
    });
  });

  group('Dual-role inbox filtering & real-time listeners', () {
    testWidgets('Client Mode and Artist Mode show strictly their own role threads and unread badges', (tester) async {
      BookingSyncService.enableCloudWrites = false;
      const dualUid = 'dual_user_1';

      // Thread 1: dual_user_1 is the CLIENT booking artist_other
      MessageThread.addThread(
        MessageThread(
          id: MessageThread.canonicalThreadId(
            clientId: dualUid,
            artistId: 'artist_other',
          ),
          clientId: dualUid,
          artistId: 'artist_other',
          clientName: 'Dual User',
          artistName: 'Sera Fox',
          artistAvatar: '',
          studioName: 'Foxglove Studio',
          lastMessage: 'See you at Foxglove!',
          lastMessageTime: DateTime.now(),
          clientUnreadCount: 2,
          artistUnreadCount: 0,
        ),
      );

      // Thread 2: dual_user_1 is the ARTIST booked by client_other
      MessageThread.addThread(
        MessageThread(
          id: MessageThread.canonicalThreadId(
            clientId: 'client_other',
            artistId: dualUid,
          ),
          clientId: 'client_other',
          artistId: dualUid,
          clientName: 'Jamie Cole',
          artistName: 'Dual User',
          artistAvatar: '',
          studioName: 'Dual Studio',
          lastMessage: 'Just paid my deposit!',
          lastMessageTime: DateTime.now(),
          clientUnreadCount: 0,
          artistUnreadCount: 3,
          flashTitleContext: 'Lunar Moth',
        ),
      );

      expect(MessageThread.threadsForClient(dualUid).length, 1);
      expect(MessageThread.totalUnreadCountForClient(dualUid), 2);
      expect(MessageThread.threadsForArtist(dualUid).length, 1);
      expect(MessageThread.totalUnreadCountForArtist(dualUid), 3);

      // Render Client Mode inbox -> sees ONLY Sera Fox + "2 NEW"
      await tester.pumpWidget(
        const MaterialApp(
          home: MessagesScreen(
            isArtistView: false,
            currentUidOverride: dualUid,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Sera Fox'), findsOneWidget);
      expect(find.text('2 NEW'), findsOneWidget);
      expect(find.text('Jamie Cole'), findsNothing);
      expect(find.text('3 NEW'), findsNothing);

      // Render Artist Mode inbox -> sees ONLY Jamie Cole + "3 NEW"
      await tester.pumpWidget(
        const MaterialApp(
          home: MessagesScreen(
            isArtistView: true,
            currentUidOverride: dualUid,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Jamie Cole'), findsOneWidget);
      expect(find.text('3 NEW'), findsOneWidget);
      expect(find.text('Sera Fox'), findsNothing);
      expect(find.text('2 NEW'), findsNothing);
    });

    testWidgets('real-time listener streams new messages into open ChatConversationScreen and auto-marks them read', (tester) async {
      final fakeDb = FakeFirebaseFirestore();
      const clientUid = 'client_live';
      const artistUid = 'artist_live';
      final threadId = MessageThread.canonicalThreadId(
        clientId: clientUid,
        artistId: artistUid,
      );
      final t1 = DateTime(2026, 11, 20, 10, 0);

      await fakeDb.collection('chats').doc(threadId).set({
        'id': threadId,
        'clientId': clientUid,
        'artistId': artistUid,
        'clientName': 'Live Client',
        'artistName': 'Live Artist',
        'studioName': 'Live Studio',
        'participants': [clientUid, artistUid],
        'lastMessage': 'First hello',
        'lastMessageTime': t1.toIso8601String(),
        'unreadCount': 1,
        'clientUnreadCount': 1,
        'artistUnreadCount': 0,
        'createdAt': t1.toIso8601String(),
        'messages': [
          {
            'id': 'm1',
            'senderId': artistUid,
            'senderName': 'Live Artist',
            'text': 'First hello',
            'timestamp': t1.toIso8601String(),
            'isFromArtist': true,
            'type': 'text',
          },
        ],
      });

      BookingSyncService.ensureUserChatsListener(
        clientUid,
        firestore: fakeDb,
      );
      await tester.pump(const Duration(milliseconds: 50));

      expect(MessageThread.liveThreads.length, 1);
      expect(MessageThread.totalUnreadCountForClient(clientUid), 1);

      // Open the chat screen as client -> marks read in Firestore
      await tester.pumpWidget(
        MaterialApp(
          home: ChatConversationScreen(
            thread: MessageThread.liveThreads.first,
            isArtistView: false,
            firestore: fakeDb,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('First hello'), findsOneWidget);
      expect(MessageThread.totalUnreadCountForClient(clientUid), 0);

      // Artist sends a second live message while client has the chat open
      final t2 = t1.add(const Duration(minutes: 2));
      final incomingMsg = {
        'id': 'm2',
        'senderId': artistUid,
        'senderName': 'Live Artist',
        'text': 'Incoming live reply!',
        'timestamp': t2.toIso8601String(),
        'isFromArtist': true,
        'type': 'text',
      };
      await fakeDb.collection('chats').doc(threadId).update({
        'lastMessage': 'Incoming live reply!',
        'lastMessageTime': t2.toIso8601String(),
        'clientUnreadCount': 1,
        'unreadCount': 1,
        'messages': [
          {
            'id': 'm1',
            'senderId': artistUid,
            'senderName': 'Live Artist',
            'text': 'First hello',
            'timestamp': t1.toIso8601String(),
            'isFromArtist': true,
            'type': 'text',
          },
          incomingMsg,
        ],
      });
      await fakeDb
          .collection('chats')
          .doc(threadId)
          .collection('messages')
          .doc('m2')
          .set(incomingMsg);

      await tester.pumpAndSettle();

      // Message appeared live AND was auto-marked read in Firestore!
      expect(find.text('Incoming live reply!'), findsOneWidget);
      final chatDoc =
          (await fakeDb.collection('chats').doc(threadId).get()).data()!;
      expect(chatDoc['clientUnreadCount'], 0);
      expect(MessageThread.totalUnreadCountForClient(clientUid), 0);
    });
  });
}
