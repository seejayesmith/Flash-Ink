import 'package:firebase_core/firebase_core.dart';
// ignore: depend_on_referenced_packages
import 'package:firebase_core_platform_interface/test.dart';
import 'package:flash_ink/core/mock/mock_data_config.dart';
import 'package:flash_ink/features/messages/domain/models/message_thread.dart';
import 'package:flash_ink/features/messages/presentation/screens/chat_conversation_screen.dart';
import 'package:flash_ink/features/messages/presentation/screens/messages_screen.dart';
import 'package:flash_ink/features/messages/presentation/widgets/booking_receipt_message_tile.dart';
import 'package:flash_ink/features/referrals/domain/models/client_referral_summary.dart';
import 'package:flash_ink/features/referrals/presentation/screens/client_referral_hub_screen.dart';
import 'package:flash_ink/features/referrals/presentation/widgets/messages_referral_promo_card.dart';
import 'package:flash_ink/features/referrals/presentation/widgets/signup_referral_section.dart';
import 'package:flash_ink/models/artist.dart';
import 'package:flash_ink/models/user.dart';
import 'package:flash_ink/screens/account_creation_screen.dart';
import 'package:flash_ink/screens/booking/widgets/booking_step_payment.dart';
import 'package:flash_ink/services/auth_service.dart';
import 'package:flash_ink/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeNoOpAuthService extends AuthService {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setupFirebaseCoreMocks();

  setUpAll(() async {
    GoogleFonts.config.allowRuntimeFetching = false;
    await Firebase.initializeApp();
  });

  setUp(() {
    MockDataConfig.debugOverride = false;
    SharedPreferences.setMockInitialValues({});
  });

  tearDown(() {
    MockDataConfig.resetDebugOverride();
  });

  group('ClientReferralSummary unit tests', () {
    test('buildReferralCode derives clean uppercase code with fallbacks', () {
      expect(
        ClientReferralSummary.buildReferralCode(
          username: '@maya',
          uid: 'user_84',
        ),
        'MAYA-84',
      );
      expect(
        ClientReferralSummary.buildReferralCode(
          username: '  ',
          displayName: 'Elena Rivera',
          uid: 'abc19',
        ),
        'ELENARIV-19',
      );
      expect(
        ClientReferralSummary.buildReferralCode(),
        'FLASH-84',
      );
    });

    test('buildInviteUrl lowercases the normalized code', () {
      expect(
        ClientReferralSummary.buildInviteUrl('MAYA-84'),
        'https://flash.ink/i/maya-84',
      );
    });

    test('validateReferralCodeFormat validates length and characters', () {
      expect(
        ClientReferralSummary.validateReferralCodeFormat('  maya-84 '),
        'MAYA-84',
      );
      expect(
        ClientReferralSummary.validateReferralCodeFormat('FLASH_99'),
        'FLASH_99',
      );
      expect(ClientReferralSummary.validateReferralCodeFormat('ab'), isNull);
      expect(ClientReferralSummary.validateReferralCodeFormat('-BAD'), isNull);
      expect(
        ClientReferralSummary.validateReferralCodeFormat('A' * 25),
        isNull,
      );
      expect(
        ClientReferralSummary.validateReferralCodeFormat('BAD!CODE'),
        isNull,
      );
    });

    test('computeStandardPlatformFeeDollars mirrors backend fee math', () {
      expect(
        ClientReferralSummary.computeStandardPlatformFeeDollars(
          depositDollars: 60,
          feePercent: 20,
          feeFlatCents: 0,
        ),
        12,
      );
      expect(
        ClientReferralSummary.computeStandardPlatformFeeDollars(
          depositDollars: 75,
          feePercent: 10,
          feeFlatCents: 250,
        ),
        10,
      );
      expect(
        ClientReferralSummary.computeStandardPlatformFeeDollars(
          depositDollars: 0,
          feePercent: 20,
          feeFlatCents: 200,
        ),
        0,
      );
    });

    test('fromUserProfile reads profile values and falls back cleanly', () {
      final fallback = ClientReferralSummary.fromUserProfile(null);
      expect(fallback.referralCode, 'FLASH-84');
      expect(fallback.inviteUrl, 'https://flash.ink/i/flash-84');
      expect(fallback.freeBookingsRemaining, 2);
      expect(fallback.invites, isEmpty);

      final profile = UserProfile(
        uid: 'uid_92',
        email: 'maya@flash.ink',
        username: '@maya',
        createdAt: DateTime(2026, 12, 1),
        freeBookingsRemaining: 4,
      );
      final populated = ClientReferralSummary.fromUserProfile(profile);
      expect(populated.referralCode, 'MAYA-92');
      expect(populated.inviteUrl, 'https://flash.ink/i/maya-92');
      expect(populated.freeBookingsRemaining, 4);
    });
  });

  group('ClientReferralHubScreen widget tests', () {
    testWidgets('renders credit balance, copy feedback, share sheet, and recent invites',
        (tester) async {
      String? copiedClipboardText;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            final args = call.arguments as Map<dynamic, dynamic>;
            copiedClipboardText = args['text'] as String?;
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, null),
      );

      final summary = ClientReferralSummary(
        referralCode: 'MAYA-84',
        inviteUrl: 'https://flash.ink/i/maya-84',
        freeBookingsRemaining: 2,
        invites: const [
          ClientReferralInvite(
            id: 'inv_1',
            inviteeLabel: 'Elena R.',
            initials: 'ER',
            subtitle: 'Joined Dec 6',
            earnedCredit: true,
          ),
          ClientReferralInvite(
            id: 'inv_2',
            inviteeLabel: 'Marcus T.',
            initials: 'MT',
            subtitle: 'Invite sent Dec 8',
            earnedCredit: false,
          ),
        ],
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.darkTheme(),
          home: ClientReferralHubScreen(summaryOverride: summary),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Free bookings'), findsOneWidget);
      expect(
        tester
            .widget<Text>(find.byKey(const Key('referral_hub_credit_count')))
            .data,
        '2',
      );
      expect(find.text('free bookings ready'), findsOneWidget);
      expect(find.text('https://flash.ink/i/maya-84'), findsOneWidget);
      expect(find.text('Send your personal link'), findsOneWidget);
      expect(find.text('Your friend creates a Flash account'), findsOneWidget);
      expect(find.text('Book with \$0 platform fees'), findsOneWidget);
      expect(find.text('Recent invites'), findsNothing);

      await tester.tap(find.byKey(const Key('referral_hub_copy_button')));
      await tester.pumpAndSettle();
      expect(copiedClipboardText, 'https://flash.ink/i/maya-84');
      expect(find.text('Invite link copied to clipboard'), findsOneWidget);

      await tester.tap(find.byKey(const Key('referral_hub_share_button')));
      await tester.pumpAndSettle();
      expect(find.text('Share your Flash invite'), findsOneWidget);
      expect(find.byKey(const Key('referral_share_copy_button')), findsOneWidget);
      expect(
        find.byKey(const Key('referral_share_messages_button')),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const Key('referral_share_cancel_button')));
      await tester.pumpAndSettle();
      expect(find.text('Share your Flash invite'), findsNothing);
    });

    testWidgets('renders empty invite state cleanly when invites list is empty',
        (tester) async {
      const summary = ClientReferralSummary(
        referralCode: 'MAYA-84',
        inviteUrl: 'https://flash.ink/i/maya-84',
        freeBookingsRemaining: 1,
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.darkTheme(),
          home: const ClientReferralHubScreen(summaryOverride: summary),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        tester
            .widget<Text>(find.byKey(const Key('referral_hub_credit_count')))
            .data,
        '1',
      );
      expect(find.text('free booking ready'), findsOneWidget);
      expect(find.text('How it works'), findsOneWidget);
      expect(find.text('Recent invites'), findsNothing);
    });
  });

  group('ChatConversationScreen & MessagesScreen referral placement tests', () {
    MessageThread buildBookedThread() {
      return MessageThread(
        id: 'thread_ref_test',
        artistId: 'artist_1',
        clientId: 'client_1',
        clientName: 'Maya Lin',
        artistName: 'OddMaree',
        artistAvatar: '',
        studioName: 'Burnside Ink',
        lastMessage: 'Looking forward to your session!',
        lastMessageTime: DateTime(2026, 12, 9, 14, 5),
        isOnline: true,
        flashTitleContext: 'Botanical Moth',
        messages: [
          ChatMessage(
            id: 'msg_receipt_1',
            senderId: 'client_1',
            senderName: 'Maya Lin',
            text: 'Deposit confirmed',
            timestamp: DateTime(2026, 12, 9, 14, 0),
            isFromArtist: false,
            type: ChatMessageType.receipt,
            receiptAmount: 60,
            appointmentDate: DateTime(2026, 12, 17),
            appointmentTimeSlot: '2:00 PM',
            artistName: 'OddMaree',
            studioLocation: 'Burnside Ink, Portland',
            flashTitle: 'Botanical Moth',
            placement: 'Left Forearm',
          ),
          ChatMessage(
            id: 'msg_welcome_1',
            senderId: 'artist_1',
            senderName: 'OddMaree',
            text:
                'Hey! Thanks for claiming Botanical Moth. Message me here anytime.',
            timestamp: DateTime(2026, 12, 9, 14, 1),
            isFromArtist: true,
            type: ChatMessageType.text,
          ),
        ],
      );
    }

    const testSummary = ClientReferralSummary(
      referralCode: 'MAYA-84',
      inviteUrl: 'https://flash.ink/i/maya-84',
      freeBookingsRemaining: 2,
    );

    testWidgets(
        'ChatConversationScreen hides referral promo card in both client and artist views',
        (tester) async {
      tester.view.physicalSize = const Size(430, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      // Client view thread
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.darkTheme(),
          home: ChatConversationScreen(
            thread: buildBookedThread(),
            isArtistView: false,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Header shows studio name, never "Online now" or "Regarding: "
      expect(find.text('Burnside Ink'), findsOneWidget);
      expect(find.text('Online now'), findsNothing);
      expect(find.textContaining('Regarding: '), findsNothing);

      // BookingReceiptMessageTile has no shadow behind it
      final receiptContainer = tester.widget<Container>(
        find.descendant(
          of: find.byType(BookingReceiptMessageTile),
          matching: find.byType(Container),
        ).first,
      );
      final receiptDecoration = receiptContainer.decoration! as BoxDecoration;
      expect(receiptDecoration.boxShadow, isNull);

      // No referral promo card inside client message thread
      expect(find.byType(MessagesReferralPromoCard), findsNothing);
      expect(
        find.text('Spread the word and we’ll cover the booking fee.'),
        findsNothing,
      );
      expect(find.text('Invite a friend, skip the next fee'), findsNothing);

      // Artist view thread
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.darkTheme(),
          home: ChatConversationScreen(
            thread: buildBookedThread(),
            isArtistView: true,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(MessagesReferralPromoCard), findsNothing);
      expect(find.text('Invite a friend, skip the next fee'), findsNothing);
    });

    testWidgets(
        'MessagesScreen shows minimal referral promo with collapsible code copy and share on client side',
        (tester) async {
      String? copiedClipboardText;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            final args = call.arguments as Map<dynamic, dynamic>;
            copiedClipboardText = args['text'] as String?;
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, null),
      );

      tester.view.physicalSize = const Size(430, 932);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.darkTheme(),
          home: MessagesScreen(
            mockThreads: [buildBookedThread()],
            isArtistView: false,
            referralSummaryOverride: testSummary,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Promo card is visible and code section is collapsed by default
      expect(find.byType(MessagesReferralPromoCard), findsOneWidget);
      expect(find.text('Invite a friend, skip the next fee'), findsOneWidget);
      expect(find.text('Referral code'), findsOneWidget);
      expect(
        find.byKey(const Key('messages_referral_code_container')),
        findsNothing,
      );
      expect(find.text('MAYA-84'), findsNothing);

      // Expand collapsible referral code
      await tester.tap(
        find.byKey(const Key('messages_referral_toggle_code_button')),
      );
      await tester.pumpAndSettle();

      expect(find.text('Hide code'), findsOneWidget);
      expect(
        find.byKey(const Key('messages_referral_code_container')),
        findsOneWidget,
      );
      expect(find.text('MAYA-84'), findsOneWidget);

      // Copy copies the referral code itself (not the full URL)
      await tester.tap(
        find.byKey(const Key('messages_referral_copy_code_button')),
      );
      await tester.pumpAndSettle();

      expect(copiedClipboardText, 'MAYA-84');
      expect(find.text('Referral code copied to clipboard'), findsOneWidget);

      // Collapse code again
      await tester.tap(
        find.byKey(const Key('messages_referral_toggle_code_button')),
      );
      await tester.pumpAndSettle();

      expect(find.text('Referral code'), findsOneWidget);
      expect(
        find.byKey(const Key('messages_referral_code_container')),
        findsNothing,
      );

      // Share button opens ReferralShareSheet
      await tester.tap(
        find.byKey(const Key('messages_referral_share_button')),
      );
      await tester.pumpAndSettle();

      expect(find.text('Share your Flash invite'), findsOneWidget);
      await tester.tap(find.byKey(const Key('referral_share_cancel_button')));
      await tester.pumpAndSettle();
      expect(find.text('Share your Flash invite'), findsNothing);
    });

    testWidgets(
        'MessagesScreen shows referral promo on empty client inbox and hides it on artist view',
        (tester) async {
      tester.view.physicalSize = const Size(430, 932);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      // Client empty inbox still shows the promo card
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.darkTheme(),
          home: const MessagesScreen(
            mockThreads: [],
            isArtistView: false,
            referralSummaryOverride: testSummary,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(MessagesReferralPromoCard), findsOneWidget);
      expect(find.text('No Conversations Yet'), findsOneWidget);

      // Artist inbox hides the promo card completely
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.darkTheme(),
          home: MessagesScreen(
            mockThreads: [buildBookedThread()],
            isArtistView: true,
            referralSummaryOverride: testSummary,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(MessagesReferralPromoCard), findsNothing);
      expect(find.text('Invite a friend, skip the next fee'), findsNothing);
    });

    testWidgets(
        'MessagesReferralPromoCard meets tap target, semantic label, and compact 1.5x text scale checks (collapsed & expanded)',
        (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.reset());

      final semanticsHandle = tester.ensureSemantics();
      try {
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.darkTheme(),
            builder: (context, child) {
              final media = MediaQuery.of(context);
              return MediaQuery(
                data: media.copyWith(textScaler: const TextScaler.linear(1.5)),
                child: child!,
              );
            },
            home: const Scaffold(
              body: SafeArea(
                child: Padding(
                  padding: EdgeInsets.all(16),
                  child: MessagesReferralPromoCard(summary: testSummary),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));

        // Expand referral code and re-verify guidelines + zero overflow
        await tester.tap(
          find.byKey(const Key('messages_referral_toggle_code_button')),
        );
        await tester.pumpAndSettle();

        expect(find.text('MAYA-84'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      } finally {
        semanticsHandle.dispose();
      }
    });
  });

  group('AccountCreationScreen & SignupReferralSection tests', () {
    testWidgets(
        'renders deep-link banner when initialReferralCode is provided and switches to manual input on Change',
        (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.darkTheme(),
          home: AccountCreationScreen(
            role: 'client',
            authService: _FakeNoOpAuthService(),
            initialReferralCode: 'maya-84',
            initialReferrerLabel: 'Maya (@maya_ink)',
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('signup_referral_deeplink_banner')),
        findsOneWidget,
      );
      expect(find.text('Invited by Maya (@maya_ink)'), findsOneWidget);
      expect(
        find.text('Code MAYA-84 is attached to your sign-up.'),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const Key('signup_referral_change_button')));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('signup_referral_deeplink_banner')),
        findsNothing,
      );
      expect(
        find.byKey(const Key('signup_referral_code_input')),
        findsOneWidget,
      );
    });

    testWidgets(
        'organic client mode collapses code field until tapped and validates MAYA-84 vs invalid code',
        (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.darkTheme(),
          home: AccountCreationScreen(
            role: 'client',
            authService: _FakeNoOpAuthService(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Have a referral code?'), findsOneWidget);
      expect(find.byKey(const Key('signup_referral_code_input')), findsNothing);

      await tester.tap(find.byKey(const Key('signup_referral_toggle_button')));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('signup_referral_code_input')),
        findsOneWidget,
      );

      // Invalid short code
      await tester.enterText(
        find.byKey(const Key('signup_referral_code_input')),
        'ab',
      );
      await tester.tap(find.byKey(const Key('signup_referral_apply_button')));
      await tester.pumpAndSettle();
      expect(
        find.text('Enter a valid referral code (4 to 24 letters or numbers).'),
        findsOneWidget,
      );

      // Valid code
      await tester.enterText(
        find.byKey(const Key('signup_referral_code_input')),
        'maya-84',
      );
      await tester.tap(find.byKey(const Key('signup_referral_apply_button')));
      await tester.pumpAndSettle();
      expect(find.text('Referral code MAYA-84 applied.'), findsOneWidget);
    });

    testWidgets('does not render SignupReferralSection when role is artist',
        (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.darkTheme(),
          home: AccountCreationScreen(
            role: 'artist',
            authService: _FakeNoOpAuthService(),
            initialReferralCode: 'MAYA-84',
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(SignupReferralSection), findsNothing);
      expect(find.text('Have a referral code?'), findsNothing);
    });
  });

  group('BookingStepPayment credit redemption tests', () {
    const testFlash = FlashArtwork(
      id: 'flash_moth',
      artistId: 'artist_1',
      artistName: 'OddMaree',
      title: 'Botanical Moth',
      imageUrl: '',
      price: 240,
      deposit: 60,
      dimensions: '5" x 7"',
      estimatedTime: '2 hrs',
      location: 'Left Forearm',
      status: FlashStatus.available,
    );

    testWidgets(
        'shows strikethrough fee and applied credit banner when freeBookingsRemaining > 0',
        (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.darkTheme(),
          home: const Scaffold(
            body: SingleChildScrollView(
              padding: EdgeInsets.all(16),
              child: BookingStepPayment(
                flash: testFlash,
                artistName: 'OddMaree',
                artistLocation: 'Burnside Ink, Portland',
                formattedDate: 'Thu, Dec 17',
                selectedTimeSlot: '2:00 PM',
                selectedPlacement: 'Left Forearm',
                isSilentSession: false,
                freeBookingsRemaining: 2,
                standardPlatformFeeDollars: 12,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Platform Booking Fee'), findsOneWidget);
      expect(find.text('\$12'), findsOneWidget);
      expect(find.text('\$0'), findsOneWidget);
      expect(find.text('1 of 2 free bookings applied'), findsOneWidget);
      expect(find.text('Total Due Today'), findsNothing);
    });

    testWidgets(
        'shows full fee, Total Due Today, and invite nudge when freeBookingsRemaining == 0',
        (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.darkTheme(),
          home: const Scaffold(
            body: SingleChildScrollView(
              padding: EdgeInsets.all(16),
              child: BookingStepPayment(
                flash: testFlash,
                artistName: 'OddMaree',
                artistLocation: 'Burnside Ink, Portland',
                formattedDate: 'Thu, Dec 17',
                selectedTimeSlot: '2:00 PM',
                selectedPlacement: 'Left Forearm',
                isSilentSession: false,
                freeBookingsRemaining: 0,
                standardPlatformFeeDollars: 12,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Platform Booking Fee'), findsOneWidget);
      expect(find.text('\$12'), findsOneWidget);
      expect(find.text('Total Due Today'), findsOneWidget);
      expect(find.text('\$72'), findsOneWidget);
      expect(
        find.text(
          'No free bookings left. Invite a friend after checkout to waive this \$12 fee next time.',
        ),
        findsOneWidget,
      );
    });
  });
}
