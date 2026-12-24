import 'package:flash_ink/core/mock/mock_data_config.dart';
import 'package:flash_ink/core/utils/calendar_event_launcher.dart';
import 'package:flash_ink/core/utils/keyboard_focus_recovery.dart';
import 'package:flash_ink/features/messages/domain/models/message_thread.dart';
import 'package:flash_ink/features/messages/presentation/screens/chat_conversation_screen.dart';
import 'package:flash_ink/features/messages/presentation/screens/messages_screen.dart';
import 'package:flash_ink/repositories/artist_dashboard_repository.dart';
import 'package:flash_ink/services/stripe_service.dart';
import 'package:flash_ink/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_stripe/flutter_stripe.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  MessageThread buildSampleThread() {
    return MessageThread(
      id: 'thread_keyboard_test',
      artistId: 'artist_1',
      clientId: 'client_1',
      clientName: 'Maya Lin',
      artistName: 'Elena Vance',
      artistAvatar: '',
      studioName: 'Blackwork Studio',
      lastMessage: 'Looking forward to our session!',
      lastMessageTime: DateTime(2026, 11, 14, 15, 0),
      unreadCount: 0,
      flashTitleContext: 'Botanical Moth',
      messages: [
        ChatMessage(
          id: 'm_1',
          senderId: 'client_1',
          senderName: 'Maya Lin',
          text: 'Looking forward to our session!',
          timestamp: DateTime(2026, 11, 14, 15, 0),
          isFromArtist: false,
        ),
      ],
    );
  }

  bool isAnyEditableFocused(WidgetTester tester) {
    final editables = tester.widgetList<EditableText>(find.byType(EditableText));
    return editables.any((e) => e.focusNode.hasFocus);
  }

  group('Chat keyboard dismissal', () {
    setUp(() {
      MockDataConfig.debugOverride = false;
    });

    tearDown(() {
      MockDataConfig.resetDebugOverride();
      KeyboardFocusRecovery.resetDebugOverrides();
      CalendarEventLauncher.resetDebugOverrides();
    });

    testWidgets(
      'focusing artist chat shows collapse button and dismisses via button, tap outside, and pop',
      (tester) async {
        final thread = buildSampleThread();

        await tester.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (context) => Scaffold(
                body: Center(
                  child: ElevatedButton(
                    key: const Key('open_chat_btn'),
                    onPressed: () {
                      Navigator.push(
                        context,
                        MaterialPageRoute<void>(
                          builder: (_) => ChatConversationScreen(
                            thread: thread,
                            isArtistView: true,
                          ),
                        ),
                      );
                    },
                    child: const Text('Open Chat'),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('open_chat_btn')));
        await tester.pumpAndSettle();

        // Initially unfocused -> collapse button hidden.
        expect(find.byKey(const Key('chat_collapse_keyboard_button')), findsNothing);
        expect(isAnyEditableFocused(tester), isFalse);

        // Tap TextField -> becomes focused and collapse button appears.
        await tester.tap(find.byType(TextField));
        await tester.pumpAndSettle();

        expect(isAnyEditableFocused(tester), isTrue);
        expect(tester.testTextInput.isVisible, isTrue);
        expect(find.byKey(const Key('chat_collapse_keyboard_button')), findsOneWidget);

        // 1. Tap collapse button -> unfocuses and hides keyboard.
        await tester.tap(find.byKey(const Key('chat_collapse_keyboard_button')));
        await tester.pumpAndSettle();

        expect(isAnyEditableFocused(tester), isFalse);
        expect(tester.testTextInput.isVisible, isFalse);
        expect(find.byKey(const Key('chat_collapse_keyboard_button')), findsNothing);

        // Focus again, then 2. Tap outside on message list -> unfocuses and hides keyboard.
        await tester.tap(find.byType(TextField));
        await tester.pumpAndSettle();
        expect(isAnyEditableFocused(tester), isTrue);
        expect(tester.testTextInput.isVisible, isTrue);

        await tester.tap(find.text('Looking forward to our session!'));
        await tester.pumpAndSettle();

        expect(isAnyEditableFocused(tester), isFalse);
        expect(tester.testTextInput.isVisible, isFalse);

        // Focus again, then 3. Navigate back -> unfocuses and hides keyboard.
        await tester.tap(find.byType(TextField));
        await tester.pumpAndSettle();
        expect(isAnyEditableFocused(tester), isTrue);
        expect(tester.testTextInput.isVisible, isTrue);

        await tester.tap(find.byKey(const Key('chat_back_button')));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('open_chat_btn')), findsOneWidget);
        expect(isAnyEditableFocused(tester), isFalse);
        expect(tester.testTextInput.isVisible, isFalse);
        expect(
          FocusManager.instance.primaryFocus is FocusScopeNode ||
              FocusManager.instance.primaryFocus == null,
          isTrue,
        );
      },
    );

    testWidgets(
      'navigating MessagesScreen -> ChatConversationScreen and popping back leaves all fields unfocused',
      (tester) async {
        final thread = buildSampleThread();

        await tester.pumpWidget(
          MaterialApp(
            home: MessagesScreen(
              mockThreads: [thread],
              showBackButton: false,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Focus the search field on MessagesScreen before opening a thread.
        await tester.tap(find.byType(TextField));
        await tester.pumpAndSettle();
        expect(isAnyEditableFocused(tester), isTrue);
        expect(tester.testTextInput.isVisible, isTrue);

        // Tap the thread tile -> should unfocus search field and open ChatConversationScreen.
        await tester.tap(find.text('Elena Vance'));
        await tester.pumpAndSettle();

        expect(find.byType(ChatConversationScreen), findsOneWidget);
        expect(isAnyEditableFocused(tester), isFalse);
        expect(tester.testTextInput.isVisible, isFalse);

        // Focus chat TextField.
        await tester.tap(find.byType(TextField));
        await tester.pumpAndSettle();
        expect(isAnyEditableFocused(tester), isTrue);
        expect(tester.testTextInput.isVisible, isTrue);

        // Pop back to MessagesScreen.
        await tester.tap(find.byKey(const Key('chat_back_button')));
        await tester.pumpAndSettle();

        expect(find.byType(MessagesScreen), findsOneWidget);
        expect(find.byType(ChatConversationScreen), findsNothing);
        expect(isAnyEditableFocused(tester), isFalse);
        expect(tester.testTextInput.isVisible, isFalse);
      },
    );

    testWidgets(
      'floats chat message input bar transparently when keyboard is open and restores docked bar when closed',
      (tester) async {
        final thread = buildSampleThread();

        await tester.pumpWidget(
          MaterialApp(
            home: MediaQuery(
              data: const MediaQueryData(
                size: Size(390, 844),
                viewInsets: EdgeInsets.only(bottom: 300),
              ),
              child: ChatConversationScreen(
                thread: thread,
                isArtistView: false,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final openBar = tester.widget<Container>(
          find.byKey(const Key('chat_message_input_bar')),
        );
        expect(openBar.decoration, isNull);

        await tester.pumpWidget(
          MaterialApp(
            home: MediaQuery(
              data: const MediaQueryData(
                size: Size(390, 844),
                viewInsets: EdgeInsets.zero,
              ),
              child: ChatConversationScreen(
                thread: thread,
                isArtistView: false,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final closedBar = tester.widget<Container>(
          find.byKey(const Key('chat_message_input_bar')),
        );
        expect(closedBar.decoration, isA<BoxDecoration>());
        final box = closedBar.decoration! as BoxDecoration;
        expect(box.color, equals(AppTheme.onyxSurface));
      },
    );

    for (final isArtistView in [false, true]) {
      final roleLabel = isArtistView ? 'artist' : 'client';

      testWidgets(
        'tapping outer edge of chat input pill and recovering desynced focus opens keyboard ($roleLabel view)',
        (tester) async {
          final thread = buildSampleThread();

          await tester.pumpWidget(
            MaterialApp(
              theme: AppTheme.darkTheme(),
              home: ChatConversationScreen(
                thread: thread,
                isArtistView: isArtistView,
              ),
            ),
          );
          await tester.pumpAndSettle();

          // Tap near the very top edge of the 48px input tap area (outside the inner text line).
          final tapArea = find.byKey(const Key('chat_input_tap_area'));
          final rect = tester.getRect(tapArea);
          await tester.tapAt(Offset(rect.center.dx, rect.top + 2));
          await tester.pumpAndSettle();

          expect(isAnyEditableFocused(tester), isTrue);
          expect(tester.testTextInput.isVisible, isTrue);

          // Simulate OS / native modal hiding the keyboard while Flutter's FocusNode still holds focus.
          await SystemChannels.textInput.invokeMethod<void>('TextInput.hide');
          await tester.pump();
          expect(isAnyEditableFocused(tester), isTrue);
          expect(tester.testTextInput.isVisible, isFalse);

          // Tapping the message field again must explicitly re-show the keyboard.
          await tester.tap(find.byType(TextField));
          await tester.pumpAndSettle();

          expect(isAnyEditableFocused(tester), isTrue);
          expect(tester.testTextInput.isVisible, isTrue);
        },
      );

      testWidgets(
        'MessagesScreen search pill focuses on outer-edge tap ($roleLabel view)',
        (tester) async {
          final thread = buildSampleThread();

          await tester.pumpWidget(
            MaterialApp(
              theme: AppTheme.darkTheme(),
              home: MessagesScreen(
                mockThreads: [thread],
                showBackButton: false,
                isArtistView: isArtistView,
              ),
            ),
          );
          await tester.pumpAndSettle();

          final searchTapArea = find.byKey(const Key('messages_search_tap_area'));
          final rect = tester.getRect(searchTapArea);
          await tester.tapAt(Offset(rect.center.dx, rect.top + 2));
          await tester.pumpAndSettle();

          expect(isAnyEditableFocused(tester), isTrue);
          expect(tester.testTextInput.isVisible, isTrue);
        },
      );
    }

    testWidgets(
      'confirming a booking proposal in chat lifts toast above input bar and keeps keyboard immediately usable',
      (tester) async {
        MockDataConfig.debugOverride = true;
        // Pick a guaranteed bookable upcoming date (working day in default schedule).
        DateTime futureDate = DateTime.now().add(const Duration(days: 5));
        for (int i = 0; i < 14; i++) {
          final candidate = DateTime.now().add(Duration(days: 5 + i));
          if (ArtistDashboardRepository.isSlotBookable(
            date: candidate,
            timeSlot: '11:00 AM',
            startMinutes: 660,
            durationMinutes: 120,
          )) {
            futureDate = candidate;
            break;
          }
        }
        final proposalMsg = ChatMessage(
          id: 'msg_proposal_kb_test',
          senderId: 'artist_1',
          senderName: 'Elena Vance',
          text: 'Here are two open session times.',
          timestamp: DateTime.now().subtract(const Duration(minutes: 5)),
          isFromArtist: true,
          type: ChatMessageType.proposal,
          receiptAmount: 100,
          estimatedTotalPrice: 300,
          appointmentDurationMinutes: 120,
          flashTitle: 'Custom Botanical Moth',
          proposedSlots: [
            ProposedTimeOption(
              date: futureDate,
              timeSlot: '11:00 AM',
              startMinutes: 660,
              durationMinutes: 120,
            ),
          ],
        );
        final thread = MessageThread(
          id: 'thread_proposal_kb_test',
          artistId: 'artist_1',
          clientId: 'client_1',
          clientName: 'Maya Lin',
          artistName: 'Elena Vance',
          artistAvatar: '',
          studioName: 'Blackwork Studio',
          lastMessage: proposalMsg.text,
          lastMessageTime: proposalMsg.timestamp,
          unreadCount: 0,
          flashTitleContext: 'Custom Botanical Moth',
          messages: [proposalMsg],
        );
        final previousThreads = List<MessageThread>.from(MessageThread.mockThreads);
        final previousAppointments =
            List.of(ArtistDashboardRepository.calendarAppointments);
        MessageThread.mockThreads.add(thread);
        addTearDown(() {
          MessageThread.mockThreads
            ..clear()
            ..addAll(previousThreads);
          ArtistDashboardRepository.calendarAppointments
            ..clear()
            ..addAll(previousAppointments);
        });

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.darkTheme(),
            home: ChatConversationScreen(
              thread: thread,
              isArtistView: false,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Select the proposed slot and confirm the booking.
        await tester.tap(find.byKey(const Key('proposal_option_0')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('confirm_proposed_slot_button')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));

        // Confirmation snackbar card must float above the message input bar (never overlapping it).
        final snackBarFinder = find.byType(SnackBar);
        expect(snackBarFinder, findsOneWidget);
        final snackCardFinder = find.descendant(
          of: snackBarFinder,
          matching: find.byType(ClipRRect),
        );
        final snackRect = tester.getRect(snackCardFinder);
        final inputBarRect =
            tester.getRect(find.byKey(const Key('chat_message_input_bar')));
        expect(snackRect.bottom, lessThanOrEqualTo(inputBarRect.top + 1.0));

        // Immediately tapping the chat input must open the keyboard and allow sending a reply.
        await tester.tap(find.byKey(const Key('chat_input_tap_area')));
        await tester.pump();

        expect(isAnyEditableFocused(tester), isTrue);
        expect(tester.testTextInput.isVisible, isTrue);

        await tester.enterText(find.byType(TextField), 'See you then!');
        await tester.pump();
        await tester.tap(find.byKey(const Key('chat_send_button')));
        await tester.pumpAndSettle();

        expect(find.text('See you then!'), findsOneWidget);
      },
    );

    testWidgets(
      'Stripe PaymentSheet and Calendar sheet invoke KeyboardFocusRecovery after native modal dismissal',
      (tester) async {
        final recordedMethods = <String>[];
        KeyboardFocusRecovery.debugIsIOSOverride = true;
        KeyboardFocusRecovery.debugInvokeChannel = (method) async {
          recordedMethods.add(method);
        };

        // 1. Stripe success path.
        final stripeSuccess = StripeService(
          isProductionOverride: false,
          isStripeConfiguredOverride: true,
          paymentSheetPresenter: ({
            required String clientSecret,
            String? customerEmail,
            String? customerName,
          }) async {},
        );
        final okResp = await stripeSuccess.presentDepositPaymentSheet(
          amountInDollars: 50,
          flashTitle: 'Moth',
          clientSecret: 'pi_test_secret_123',
        );
        expect(okResp.isSuccess, isTrue);
        expect(recordedMethods, equals(['restoreKeyWindow']));

        // 2. Stripe canceled path still runs recovery in finally.
        recordedMethods.clear();
        final stripeCancel = StripeService(
          isProductionOverride: false,
          isStripeConfiguredOverride: true,
          paymentSheetPresenter: ({
            required String clientSecret,
            String? customerEmail,
            String? customerName,
          }) async {
            throw const StripeException(
              error: LocalizedErrorMessage(
                code: FailureCode.Canceled,
                message: 'Canceled',
              ),
            );
          },
        );
        final cancelResp = await stripeCancel.presentDepositPaymentSheet(
          amountInDollars: 50,
          flashTitle: 'Moth',
          clientSecret: 'pi_test_secret_456',
        );
        expect(cancelResp.isCanceled, isTrue);
        expect(recordedMethods, equals(['restoreKeyWindow']));

        // 3. Calendar sheet runs recovery after dismissal.
        recordedMethods.clear();
        CalendarEventLauncher.debugAddEventCallback = (_) async => true;
        await tester.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (context) => Scaffold(
                body: ElevatedButton(
                  onPressed: () {
                    final event = CalendarEventLauncher.buildTattooAppointmentEvent(
                      date: DateTime(2026, 12, 24),
                      timeSlot: '1:00 PM',
                      flashTitle: 'Moth',
                      artistName: 'Elena Vance',
                    );
                    CalendarEventLauncher.addEventToCalendar(context, event);
                  },
                  child: const Text('Add'),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Add'));
        await tester.pumpAndSettle();

        expect(recordedMethods, equals(['restoreKeyWindow']));
      },
    );
  });
}
