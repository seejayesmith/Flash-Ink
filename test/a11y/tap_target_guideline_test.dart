import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
// ignore: depend_on_referenced_packages
import 'package:firebase_core_platform_interface/test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flash_ink/core/mock/mock_data_config.dart';
import 'package:flash_ink/features/appointments/domain/models/appointment_item.dart';
import 'package:flash_ink/features/messages/domain/models/message_thread.dart';
import 'package:flash_ink/features/messages/presentation/screens/chat_conversation_screen.dart';
import 'package:flash_ink/features/messages/presentation/screens/messages_screen.dart';
import 'package:flash_ink/models/artist.dart';
import 'package:flash_ink/repositories/artist_dashboard_repository.dart';
import 'package:flash_ink/screens/artist_dashboard/artist_dashboard_screen.dart';
import 'package:flash_ink/screens/booking/flash_booking_screen.dart';
import 'package:flash_ink/services/auth_service.dart';
import 'package:flash_ink/theme/app_theme.dart';

class _MockFirebaseUser extends Fake implements User {
  @override
  final String uid;
  @override
  final String? displayName;
  @override
  final String? email;

  _MockFirebaseUser({
    required this.uid,
    this.displayName,
    this.email,
  });
}

class _FakeAuthService extends AuthService {
  final _MockFirebaseUser _user = _MockFirebaseUser(
    uid: 'artist_oddmaree',
    displayName: 'OddMaree',
    email: 'artist@test.com',
  );

  @override
  User? get currentUser => _user;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setupFirebaseCoreMocks();

  setUpAll(() async {
    await Firebase.initializeApp();
  });

  setUp(() {
    MockDataConfig.debugOverride = true;
    MessageThread.liveThreads.clear();
    ArtistDashboardRepository.liveTodaySchedule.clear();
    ArtistDashboardRepository.livePendingRequests.clear();
    ArtistDashboardRepository.liveCalendarAppointments.clear();
    ArtistDashboardRepository.resetMockData();
  });

  tearDown(() {
    MessageThread.liveThreads.clear();
    ArtistDashboardRepository.liveTodaySchedule.clear();
    ArtistDashboardRepository.livePendingRequests.clear();
    ArtistDashboardRepository.liveCalendarAppointments.clear();
    ArtistDashboardRepository.resetMockData();
    MockDataConfig.resetDebugOverride();
  });

  const testFlash = FlashArtwork(
    id: 'flash_a11y_101',
    artistId: 'artist_1',
    artistName: 'Maree Raven',
    title: 'Obsidian Serpent & Peony',
    imageUrl: 'assets/images/flash_butterfly.jpg',
    price: 250,
    deposit: 75,
    dimensions: '6" x 9"',
    estimatedTime: '3.0 hrs',
    location: 'Forearm / Calf',
    status: FlashStatus.available,
  );

  const testArtist = Artist(
    id: 'artist_1',
    name: 'Maree Raven',
    avatarUrl: '',
    location: 'Downtown Arts District, LA',
    studioType: 'Private Studio',
    rating: 4.9,
    minDeposit: 75,
    availablePieces: 8,
    images: [],
  );

  MessageThread buildSampleThread() {
    final now = DateTime(2026, 11, 20, 14, 30);
    return MessageThread(
      id: 'thread_a11y_1',
      artistId: 'artist_1',
      clientId: 'client_1',
      clientName: 'Maya Lin',
      artistName: 'Maree Raven',
      artistAvatar: '',
      studioName: 'Obsidian Atelier',
      lastMessage: 'Here are the proposed times for your session!',
      lastMessageTime: now,
      unreadCount: 2,
      clientUnreadCount: 2,
      isOnline: true,
      flashTitleContext: 'Obsidian Serpent & Peony',
      messages: [
        ChatMessage(
          id: 'msg_1',
          senderId: 'client_1',
          senderName: 'Maya Lin',
          text: 'Hi! Looking forward to booking this piece.',
          timestamp: now.subtract(const Duration(minutes: 20)),
          isFromArtist: false,
        ),
        ChatMessage(
          id: 'msg_2',
          senderId: 'artist_1',
          senderName: 'Maree Raven',
          text: 'Here is the stencil prep PDF.',
          timestamp: now.subtract(const Duration(minutes: 10)),
          isFromArtist: true,
          type: ChatMessageType.file,
          attachmentUrl: 'local://stencil_prep.pdf',
          attachmentName: 'stencil_prep.pdf',
          attachmentSizeBytes: 245760,
        ),
        ChatMessage(
          id: 'msg_3',
          senderId: 'artist_1',
          senderName: 'Maree Raven',
          text: 'Deposit confirmed for your appointment.',
          timestamp: now.subtract(const Duration(minutes: 5)),
          isFromArtist: true,
          type: ChatMessageType.receipt,
          receiptAmount: 75,
          appointmentDate: DateTime(2026, 12, 10),
          appointmentTimeSlot: '1:00 PM',
          appointmentDurationMinutes: 180,
          artistName: 'Maree Raven',
          studioLocation: 'Obsidian Atelier',
          flashTitle: 'Obsidian Serpent & Peony',
          placement: 'Forearm',
        ),
        ChatMessage(
          id: 'msg_4',
          senderId: 'artist_1',
          senderName: 'Maree Raven',
          text: 'Please choose a slot:',
          timestamp: now,
          isFromArtist: true,
          type: ChatMessageType.proposal,
          requestId: 'req_a11y_1',
          estimatedTotalPrice: 250,
          proposedSlots: [
            ProposedTimeOption(
              date: DateTime(2026, 12, 15),
              timeSlot: '11:00 AM',
              durationMinutes: 180,
            ),
            ProposedTimeOption(
              date: DateTime(2026, 12, 16),
              timeSlot: '2:00 PM',
              durationMinutes: 180,
            ),
          ],
        ),
      ],
    );
  }

  List<ClientAppointment> buildCompletedAppointments() {
    return [
      ClientAppointment(
        id: 'apt_completed_1',
        artistId: 'artist_1',
        artistName: 'Maree Raven',
        artistAvatar: '',
        studioName: 'Obsidian Atelier',
        studioAddress: '123 Ink St, LA',
        flashTitle: 'Botanical Moth',
        flashImageUrl: 'assets/images/flash_butterfly.jpg',
        dateTime: DateTime.now().subtract(const Duration(days: 20)),
        timeSlot: '1:00 PM',
        placement: 'Forearm',
        depositAmount: 75,
        totalPrice: 250,
        status: AppointmentStatus.completed,
      ),
    ];
  }

  Widget wrapWithApp(
    Widget child, {
    double textScale = 1.0,
  }) {
    return MaterialApp(
      theme: AppTheme.darkTheme(),
      builder: (context, innerChild) {
        final media = MediaQuery.of(context);
        return MediaQuery(
          data: media.copyWith(textScaler: TextScaler.linear(textScale)),
          child: innerChild!,
        );
      },
      home: child,
    );
  }

  Future<void> verifyGuidelines(
    WidgetTester tester,
    Widget screen, {
    Future<void> Function(WidgetTester tester)? afterPump,
  }) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final SemanticsHandle handle = tester.ensureSemantics();
    try {
      await tester.pumpWidget(wrapWithApp(screen));
      await tester.pumpAndSettle();
      if (afterPump != null) {
        await afterPump(tester);
      }
      await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
    } finally {
      handle.dispose();
    }
  }

  Future<void> verifyNoOverflowAtCompactTextScale(
    WidgetTester tester,
    Widget screen, {
    Future<void> Function(WidgetTester tester)? afterPump,
  }) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final capturedErrors = <FlutterErrorDetails>[];
    final previousOnError = FlutterError.onError;
    FlutterError.onError = (details) {
      capturedErrors.add(details);
    };

    try {
      await tester.pumpWidget(wrapWithApp(screen, textScale: 1.5));
      await tester.pumpAndSettle();
      if (afterPump != null) {
        await afterPump(tester);
      }
      final dynamic takeErr = tester.takeException();
      expect(takeErr, isNull, reason: 'Unexpected widget exception: $takeErr');
    } finally {
      FlutterError.onError = previousOnError;
    }

    final overflowErrors = capturedErrors.where((d) {
      final msg = d.exceptionAsString();
      return msg.contains('RenderFlex overflowed') || msg.contains('overflowed by');
    }).toList();

    expect(
      overflowErrors,
      isEmpty,
      reason: overflowErrors.map((e) => e.exceptionAsString()).join('\n'),
    );
    expect(
      capturedErrors,
      isEmpty,
      reason: capturedErrors.map((e) => e.exceptionAsString()).join('\n'),
    );
  }

  Future<void> navigateToPaymentStep(WidgetTester tester) async {
    final toDetails = find.text('Continue to Details');
    await tester.ensureVisible(toDetails);
    await tester.pumpAndSettle();
    await tester.tap(toDetails);
    await tester.pumpAndSettle();

    final policyCheckbox = find.byType(Checkbox);
    await tester.ensureVisible(policyCheckbox.first);
    await tester.pumpAndSettle();
    await tester.tap(policyCheckbox.first);
    await tester.pumpAndSettle();

    final toPayment = find.text('Continue to Payment');
    await tester.ensureVisible(toPayment);
    await tester.pumpAndSettle();
    await tester.tap(toPayment);
    await tester.pumpAndSettle();
  }

  group('Accessibility tap target & label guidelines', () {
    testWidgets('1. Booking Schedule meets tap target and label guidelines (412x915)',
        (tester) async {
      await verifyGuidelines(
        tester,
        const FlashBookingScreen(
          flash: testFlash,
          artist: testArtist,
        ),
      );
    });

    testWidgets('1b. Booking Schedule has zero overflows at 360x800 @ 1.5x text scale',
        (tester) async {
      await verifyNoOverflowAtCompactTextScale(
        tester,
        const FlashBookingScreen(
          flash: testFlash,
          artist: testArtist,
        ),
      );
    });

    testWidgets('2. Payment step meets tap target and label guidelines (412x915)',
        (tester) async {
      await verifyGuidelines(
        tester,
        const FlashBookingScreen(
          flash: testFlash,
          artist: testArtist,
        ),
        afterPump: navigateToPaymentStep,
      );
    });

    testWidgets('2b. Payment step has zero overflows at 360x800 @ 1.5x text scale',
        (tester) async {
      await verifyNoOverflowAtCompactTextScale(
        tester,
        const FlashBookingScreen(
          flash: testFlash,
          artist: testArtist,
        ),
        afterPump: navigateToPaymentStep,
      );
    });

    testWidgets('3. Chat Conversation meets tap target and label guidelines (412x915)',
        (tester) async {
      await verifyGuidelines(
        tester,
        ChatConversationScreen(
          thread: buildSampleThread(),
          isArtistView: false,
          allAppointmentsOverride: buildCompletedAppointments(),
        ),
      );
    });

    testWidgets('3b. Chat Conversation has zero overflows at 360x800 @ 1.5x text scale',
        (tester) async {
      await verifyNoOverflowAtCompactTextScale(
        tester,
        ChatConversationScreen(
          thread: buildSampleThread(),
          isArtistView: false,
          allAppointmentsOverride: buildCompletedAppointments(),
        ),
      );
    });

    testWidgets(
        '3c. Chat Conversation focused composer (collapse + active send) passes guidelines and has zero overflows',
        (tester) async {
      Future<void> focusAndType(WidgetTester tester) async {
        await tester.tap(find.byType(TextField));
        await tester.enterText(find.byType(TextField), 'See you soon!');
        await tester.pumpAndSettle();
      }

      await verifyGuidelines(
        tester,
        ChatConversationScreen(
          thread: buildSampleThread(),
          isArtistView: false,
          allAppointmentsOverride: buildCompletedAppointments(),
        ),
        afterPump: focusAndType,
      );

      await verifyNoOverflowAtCompactTextScale(
        tester,
        ChatConversationScreen(
          thread: buildSampleThread(),
          isArtistView: false,
          allAppointmentsOverride: buildCompletedAppointments(),
        ),
        afterPump: focusAndType,
      );
    });

    testWidgets('4. Messages List meets tap target and label guidelines (412x915)',
        (tester) async {
      final thread1 = buildSampleThread();
      final thread2 = MessageThread(
        id: 'thread_a11y_2',
        artistId: 'artist_2',
        clientId: 'client_1',
        clientName: 'Maya Lin',
        artistName: 'Sera Fox',
        artistAvatar: '',
        studioName: 'Golden Needle Studio',
        lastMessage: 'See you next Tuesday at 2 PM!',
        lastMessageTime: DateTime(2026, 11, 19, 10, 15),
        unreadCount: 0,
        clientUnreadCount: 0,
      );

      await verifyGuidelines(
        tester,
        MessagesScreen(
          mockThreads: [thread1, thread2],
          showBackButton: true,
        ),
      );
    });

    testWidgets('4b. Messages List has zero overflows at 360x800 @ 1.5x text scale',
        (tester) async {
      final thread1 = buildSampleThread();
      final thread2 = MessageThread(
        id: 'thread_a11y_2',
        artistId: 'artist_2',
        clientId: 'client_1',
        clientName: 'Maya Lin',
        artistName: 'Sera Fox',
        artistAvatar: '',
        studioName: 'Golden Needle Studio',
        lastMessage: 'See you next Tuesday at 2 PM!',
        lastMessageTime: DateTime(2026, 11, 19, 10, 15),
        unreadCount: 0,
        clientUnreadCount: 0,
      );

      await verifyNoOverflowAtCompactTextScale(
        tester,
        MessagesScreen(
          mockThreads: [thread1, thread2],
          showBackButton: true,
        ),
      );
    });

    testWidgets('5. Artist Dashboard meets tap target and label guidelines (412x915)',
        (tester) async {
      await verifyGuidelines(
        tester,
        ArtistDashboardScreen(
          authService: _FakeAuthService(),
        ),
      );
    });

    testWidgets('5b. Artist Dashboard has zero overflows at 360x800 @ 1.5x text scale',
        (tester) async {
      await verifyNoOverflowAtCompactTextScale(
        tester,
        ArtistDashboardScreen(
          authService: _FakeAuthService(),
        ),
      );
    });
  });
}
