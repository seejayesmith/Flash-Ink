import 'package:add_2_calendar/add_2_calendar.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flash_ink/core/mock/mock_data_config.dart';
import 'package:flash_ink/core/utils/calendar_event_launcher.dart';
import 'package:flash_ink/features/appointments/domain/models/appointment_item.dart';
import 'package:flash_ink/features/messages/domain/models/message_thread.dart';
import 'package:flash_ink/features/messages/presentation/screens/chat_conversation_screen.dart';
import 'package:flash_ink/features/messages/presentation/widgets/booking_receipt_message_tile.dart';
import 'package:flash_ink/models/artist.dart';
import 'package:flash_ink/models/artist_dashboard/booking_request.dart';
import 'package:flash_ink/models/artist_dashboard/dashboard_appointment.dart';
import 'package:flash_ink/repositories/artist_dashboard_repository.dart';
import 'package:flash_ink/screens/artist_dashboard/appointment_detail_screen.dart';
import 'package:flash_ink/screens/artist_dashboard/booking_request_detail_screen.dart';
import 'package:flash_ink/screens/booking/flash_booking_screen.dart';
import 'package:flash_ink/screens/flash_details_screen.dart';
import 'package:flash_ink/screens/profile_setup_screen.dart';
import 'package:flash_ink/services/auth_service.dart';
import 'package:flash_ink/services/booking_sync_service.dart';
import 'package:flash_ink/services/stripe_service.dart';
import 'package:flash_ink/theme/app_theme.dart';
import 'package:flash_ink/widgets/flash_switch.dart';
import 'package:flash_ink/theme/app_icons.dart';

class _BookingFlowFakeUser extends Fake implements User {
  @override
  final String uid;
  @override
  final String? email;
  @override
  final String? phoneNumber;
  @override
  final String? displayName;
  @override
  final bool isAnonymous;
  @override
  final bool emailVerified;
  @override
  final List<UserInfo> providerData = const [];

  _BookingFlowFakeUser({
    required this.uid,
    this.email = 'client@flash.ink',
    this.phoneNumber = '+15552345678',
    this.displayName,
  })  : isAnonymous = false,
        emailVerified = true;

  @override
  Future<void> reload() async {}
}

class _BookingFlowFakeAuth extends AuthService {
  final User? _user;

  _BookingFlowFakeAuth(this._user);

  @override
  User? get currentUser => _user;
}

void main() {
  group('Flash Booking Flow Tests', () {
    setUp(() {
      MockDataConfig.debugOverride = true;
      ArtistDashboardRepository.resetMockData();
    });

    tearDown(() {
      CalendarEventLauncher.resetDebugOverrides();
      ArtistDashboardRepository.resetMockData();
      MockDataConfig.resetDebugOverride();
    });

    const testFlash = FlashArtwork(
      id: 'flash_test_101',
      artistId: 'artist_1',
      artistName: 'Maree Raven',
      title: 'Obsidian Serpent & Peony',
      imageUrl: 'https://images.unsplash.com/photo-1598371839696-5c5bb00bdc28',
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
      avatarUrl: 'https://images.unsplash.com/photo-1534528741775-53994a69daeb',
      location: 'Downtown Arts District, LA',
      studioType: 'Private Studio',
      rating: 4.9,
      minDeposit: 75,
      availablePieces: 8,
      images: [],
    );

    testWidgets('Renders FlashBookingScreen Step 1 (Schedule) with calendar, time slots, and artwork recap',
        (tester) async {
      tester.view.physicalSize = const Size(800, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(
        const MaterialApp(
          home: FlashBookingScreen(
            flash: testFlash,
            artist: testArtist,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Top Header & Stepper
      expect(find.text('Claim & Book Flash'), findsOneWidget);
      expect(find.text('Date & Time'), findsOneWidget);
      expect(find.text('Details'), findsOneWidget);
      expect(find.text('Payment'), findsOneWidget);
      expect(find.text('Confirmed'), findsOneWidget);

      // Verify header and stepper share the exact same background color
      final appBar = tester.widget<AppBar>(find.byType(AppBar));
      final stepperContainer = tester.widget<Container>(find.byKey(const Key('booking_progress_stepper')));
      final stepperDecoration = stepperContainer.decoration as BoxDecoration;
      expect(appBar.backgroundColor, AppTheme.onyxBackground);
      expect(stepperDecoration.color, AppTheme.onyxBackground);
      expect(stepperDecoration.color, appBar.backgroundColor);
      expect(stepperDecoration.border?.bottom.color, const Color(0xFF262929));

      // Artwork recap
      expect(find.text('Obsidian Serpent & Peony'), findsOneWidget);
      expect(find.text('by Maree Raven'), findsOneWidget);
      expect(find.text('Deposit: \$75 • Full: \$250'), findsOneWidget);

      // Calendar & Time slots (hourly grid with smart dead-gap filtering)
      expect(find.text('SELECT DATE'), findsOneWidget);
      expect(find.text('SELECT TIME SLOT'), findsOneWidget);
      expect(find.text('Session Est. 3.0 hrs'), findsOneWidget);
      expect(find.text('11:00 AM'), findsOneWidget);
      expect(find.text('1:00 PM'), findsOneWidget);
      expect(find.text('3:00 PM'), findsOneWidget);

      // Placement & Silent appointment toggle
      expect(find.text('BODY PLACEMENT'), findsOneWidget);
      expect(find.text('Silent Appointment'), findsOneWidget);
      expect(find.text('Continue to Details'), findsOneWidget);
    });

    testWidgets('Selecting time slot, toggling silent appointment, and proceeding to Step 2 (Details)',
        (tester) async {
      tester.view.physicalSize = const Size(800, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(
        const MaterialApp(
          home: FlashBookingScreen(
            flash: testFlash,
            artist: testArtist,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Tap different time slot
      await tester.tap(find.text('3:00 PM'));
      await tester.pumpAndSettle();

      // Toggle silent appointment switch
      await tester.tap(find.byType(FlashSwitch));
      await tester.pumpAndSettle();

      // Tap CONTINUE TO DETAILS
      await tester.tap(find.text('Continue to Details'));
      await tester.pumpAndSettle();

      // Verify Step 2 rendered
      expect(find.text('CLIENT INFORMATION'), findsOneWidget);
      expect(find.text('STUDIO POLICIES & TERMS'), findsOneWidget);
      expect(find.text('Continue to Payment'), findsOneWidget);
      expect(find.text('Alex Rivers'), findsOneWidget);
    });

    testWidgets('Step 2: Policy checkbox controls proceed button to Step 3 (Payment)',
        (tester) async {
      tester.view.physicalSize = const Size(800, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(
        const MaterialApp(
          home: FlashBookingScreen(
            flash: testFlash,
            artist: testArtist,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Go to Step 2
      await tester.tap(find.text('Continue to Details'));
      await tester.pumpAndSettle();

      // Policy/18+ checkbox starts unchecked by default
      expect(tester.widget<Checkbox>(find.byType(Checkbox)).value, isFalse);

      // Attempt tapping Continue To Payment while unchecked (disabled)
      await tester.tap(find.text('Continue to Payment'));
      await tester.pumpAndSettle();

      // Still on step 2
      expect(find.text('CLIENT INFORMATION'), findsOneWidget);

      // Explicitly check policies/18+ confirmation
      await tester.tap(find.byType(Checkbox));
      await tester.pumpAndSettle();

      // Tap Continue to payment
      await tester.tap(find.text('Continue to Payment'));
      await tester.pumpAndSettle();

      // Verify Step 3 Payment Breakdown
      expect(find.text('PAYMENT BREAKDOWN'), findsOneWidget);
      expect(find.text('Total Flash Price'), findsOneWidget);
      expect(find.text('\$250'), findsOneWidget);
      expect(find.text('Deposit Due Today'), findsOneWidget);
      expect(find.text('\$75'), findsOneWidget);
      expect(find.text('Balance Due at Studio'), findsOneWidget);
      expect(find.text('\$175'), findsOneWidget);
      expect(find.text('Pay \$75 Deposit & Confirm'), findsOneWidget);
    });

    testWidgets('Step 3: Processing payment transitions to Step 4 (Confirmation screen)',
        (tester) async {
      tester.view.physicalSize = const Size(800, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(
        const MaterialApp(
          home: FlashBookingScreen(
            flash: testFlash,
            artist: testArtist,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Step 1 -> Step 2
      await tester.tap(find.text('Continue to Details'));
      await tester.pumpAndSettle();

      // Step 2 -> Step 3 (explicitly agree to 18+ & studio policies)
      await tester.tap(find.byType(Checkbox));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Continue to Payment'));
      await tester.pumpAndSettle();

      // Tap PAY DEPOSIT & CONFIRM
      await tester.tap(find.text('Pay \$75 Deposit & Confirm'));
      await tester.pump(); // Starts loading

      // Wait for simulated payment processing
      await tester.pump(const Duration(milliseconds: 1000));
      await tester.pumpAndSettle();

      // Verify Step 4 Confirmation
      expect(find.text('Flash Claimed & Booked!'), findsOneWidget);
      expect(find.textContaining('Ref: INK-'), findsOneWidget);
      expect(find.text('Add to Calendar'), findsOneWidget);
      expect(find.text('SESSION PREPARATION TIPS'), findsOneWidget);
      expect(find.text('Done'), findsOneWidget);

      // Verify End-to-End Persistence to Artist Calendar and Client Appointments
      final artistApt = ArtistDashboardRepository.calendarAppointments.firstWhere(
        (apt) => apt.serviceType.contains('Obsidian Serpent & Peony'),
      );
      expect(artistApt.clientName, 'Alex Rivers');
      expect(artistApt.depositPaid, 75);
      expect(artistApt.fullPrice, 250);

      final clientApt = ClientAppointment.mockUpcoming.firstWhere(
        (apt) => apt.flashTitle == 'Obsidian Serpent & Peony',
      );
      expect(clientApt.status, AppointmentStatus.confirmed);
      expect(clientApt.depositAmount, 75);
      expect(clientApt.totalPrice, 250);
    });

    testWidgets('End-to-End: Tapping CLAIM & BOOK FLASH in FlashDetailsScreen opens booking flow and marks artwork as claimed',
        (tester) async {
      tester.view.physicalSize = const Size(800, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(
        const MaterialApp(
          home: FlashDetailsScreen(
            flash: testFlash,
            artist: testArtist,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Verify initial state
      expect(find.text('Claim & Book Flash'), findsOneWidget);
      expect(find.text('1 of 1'), findsOneWidget);
      expect(find.text('AVAILABLE'), findsNothing);

      // Tap CLAIM & BOOK FLASH to launch flow
      await tester.tap(find.text('Claim & Book Flash'));
      await tester.pumpAndSettle();

      // We are in FlashBookingScreen Step 1
      expect(find.text('SELECT DATE'), findsOneWidget);

      // Progress through flow: Step 1 -> Step 2
      await tester.tap(find.text('Continue to Details'));
      await tester.pumpAndSettle();

      // Step 2 -> Step 3 (explicitly agree to 18+ & studio policies)
      await tester.tap(find.byType(Checkbox));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Continue to Payment'));
      await tester.pumpAndSettle();

      // Step 3 -> Pay
      await tester.tap(find.text('Pay \$75 Deposit & Confirm'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 1000));
      await tester.pumpAndSettle();

      // We are on Confirmation screen
      expect(find.text('Flash Claimed & Booked!'), findsOneWidget);

      // Tap DONE -> opens auto-populated confirmation DM -> tap back to return
      await tester.ensureVisible(find.text('Done'));
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      expect(find.byType(ChatConversationScreen), findsOneWidget);

      await tester.tap(find.byKey(const Key('chat_back_button')));
      await tester.pumpAndSettle();

      // Back on FlashDetailsScreen: verify artwork is now claimed!
      expect(find.text('Piece Already Claimed'), findsOneWidget);
      expect(find.text('CLAIMED'), findsOneWidget);
      expect(find.textContaining('Deposit \$75 confirmed'), findsOneWidget);
    });

    testWidgets('FlashDetailsScreen renders title and price with AppSpacing.spaceXl gap and maxLines: 2',
        (tester) async {
      tester.view.physicalSize = const Size(800, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(
        const MaterialApp(
          home: FlashDetailsScreen(
            flash: testFlash,
            artist: testArtist,
          ),
        ),
      );
      await tester.pumpAndSettle();

      final titleFinder = find.text(testFlash.title);
      expect(titleFinder, findsOneWidget);

      final Text titleWidget = tester.widget<Text>(titleFinder);
      expect(titleWidget.maxLines, 2);
      expect(titleWidget.overflow, TextOverflow.ellipsis);

      // Verify price is rendered
      expect(find.text('\$${testFlash.fullPrice}'), findsOneWidget);

      // Verify the 32px (AppSpacing.spaceXl) spacing SizedBox exists
      final sizedBoxes = tester.widgetList<SizedBox>(find.byType(SizedBox));
      final has32pxGap = sizedBoxes.any((box) => box.width == 32.0);
      expect(has32pxGap, isTrue);
    });

    testWidgets('Placement selector opens glassmorphic bottom sheet, selects preset or custom placement',
        (tester) async {
      tester.view.physicalSize = const Size(800, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(
        const MaterialApp(
          home: FlashBookingScreen(
            flash: testFlash,
            artist: testArtist,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Trigger is initially 'Forearm'
      expect(find.byKey(const Key('placement_selector_trigger')), findsOneWidget);
      expect(find.text('Forearm'), findsOneWidget);

      // Tap trigger to open bottom sheet
      await tester.tap(find.byKey(const Key('placement_selector_trigger')));
      await tester.pumpAndSettle();

      // Bottom sheet is displayed
      expect(find.text('Select Body Placement'), findsOneWidget);
      expect(find.text('Choose where you want this flash piece tattooed'), findsOneWidget);
      expect(find.byKey(const Key('placement_option_Thigh')), findsOneWidget);

      // Select 'Thigh'
      await tester.tap(find.byKey(const Key('placement_option_Thigh')));
      await tester.pumpAndSettle();

      // Bottom sheet dismissed, trigger updated
      expect(find.text('Select Body Placement'), findsNothing);
      expect(find.text('Thigh'), findsOneWidget);

      // Reopen sheet to select 'Other' with custom input
      await tester.tap(find.byKey(const Key('placement_selector_trigger')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('placement_option_Other')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('custom_placement_field')), findsOneWidget);
      await tester.enterText(find.byKey(const Key('custom_placement_field')), 'Collarbone');
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('confirm_custom_placement_btn')));
      await tester.pumpAndSettle();

      // Sheet dismissed, trigger displays custom placement
      expect(find.text('Select Body Placement'), findsNothing);
      expect(find.text('Collarbone'), findsOneWidget);
    });

    testWidgets('ArtistBooksSchedule dynamically generates time slots when working hours or durations are customized',
        (tester) async {
      tester.view.physicalSize = const Size(800, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      // Clear seeded mock appointments/holds so slot generation is deterministic on any date
      ArtistDashboardRepository.calendarAppointments.clear();
      ArtistDashboardRepository.customHolds = [];

      // Customize artist working hours: 10:00 AM to 5:00 PM, hourly grid
      ArtistDashboardRepository.updateBooksSchedule(
        ArtistDashboardRepository.booksSchedule.copyWith(
          startTime: const TimeOfDay(hour: 10, minute: 0),
          endTime: const TimeOfDay(hour: 17, minute: 0),
          slotDurationMinutes: 120,
          bufferDurationMinutes: 60,
          minLeadTimeHours: 0,
        ),
        artistId: testArtist.id,
      );

      final generated = ArtistDashboardRepository.booksSchedule.generateTimeSlots();
      expect(
        generated.map((s) => s.time).toList(),
        ['10:00 AM', '11:00 AM', '12:00 PM', '1:00 PM', '2:00 PM', '3:00 PM'],
      );

      await tester.pumpWidget(
        const MaterialApp(
          home: FlashBookingScreen(
            flash: testFlash,
            artist: testArtist,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // For a 3.0-hr piece on 10:00 AM – 5:00 PM, 10:00 AM, 12:00 PM, 1:00 PM, 2:00 PM are shown
      // while 11:00 AM is hidden by dead-gap protection!
      expect(find.text('10:00 AM'), findsOneWidget);
      expect(find.text('11:00 AM'), findsNothing);
      expect(find.text('1:00 PM'), findsOneWidget);
      expect(find.text('2:00 PM'), findsOneWidget);
    });

    testWidgets('End-to-End Custom Request Flow: submitting brief, proposing time, and artist acceptance syncs calendar, client appointments, and chat receipt',
        (tester) async {
      tester.view.physicalSize = const Size(800, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      const customReq = BookingRequest(
        id: 'req_custom_e2e_99',
        clientName: 'Jordan Blake',
        timeAgo: 'Just now',
        conceptDescription: 'Custom geometric raven across shoulder blade.',
        placement: 'Shoulder / Back',
        category: 'Blackwork',
        sketchImageUrl: 'assets/images/flash_traditional_panther.jpg',
        estimatedPrice: 550,
        deposit: 120,
        artistName: 'OddMaree',
      );

      ArtistDashboardRepository.addPendingRequest(customReq);
      expect(
        ArtistDashboardRepository.pendingRequests.any((r) => r.id == 'req_custom_e2e_99'),
        isTrue,
      );

      await tester.pumpWidget(
        const MaterialApp(
          home: BookingRequestDetailScreen(request: customReq),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Jordan Blake'), findsOneWidget);
      expect(find.text('\$550'), findsOneWidget);
      expect(find.text('\$120'), findsOneWidget);

      // Open Propose New Time modal and apply a proposed slot
      await tester.tap(find.byKey(const Key('propose_time_button')));
      await tester.pumpAndSettle();
      expect(find.text('Propose Session Time & Quote'), findsOneWidget);

      await tester.tap(find.byKey(const Key('confirm_proposal_button')));
      await tester.pumpAndSettle();
      ScaffoldMessenger.of(
        tester.element(find.byType(BookingRequestDetailScreen)),
      ).clearSnackBars();
      await tester.pumpAndSettle();

      // Accept the custom request
      await tester.tap(find.byKey(const Key('accept_request_button')));
      await tester.pumpAndSettle();

      // Verify request was removed from pendingRequests
      expect(
        ArtistDashboardRepository.pendingRequests.any((r) => r.id == 'req_custom_e2e_99'),
        isFalse,
      );

      // Verify appointment added to Artist Calendar
      final calApt = ArtistDashboardRepository.calendarAppointments.firstWhere(
        (a) => a.id == 'cal_custom_req_custom_e2e_99',
      );
      expect(calApt.clientName, 'Jordan Blake');
      expect(calApt.fullPrice, 550);
      expect(calApt.depositPaid, 120);

      // Verify appointment added to Client Upcoming Appointments
      final clientApt = ClientAppointment.mockUpcoming.firstWhere(
        (a) => a.notes == 'Custom geometric raven across shoulder blade.',
      );
      expect(clientApt.status, AppointmentStatus.confirmed);
      expect(clientApt.totalPrice, 550);

      // Verify receipt message posted in canonical MessageThread
      final thread = MessageThread.mockThreads.firstWhere(
        (t) => t.messages.any(
          (m) => m.id == 'receipt_req_custom_e2e_99',
        ),
      );
      expect(
        thread.messages.any((m) => m.type == ChatMessageType.receipt && m.receiptAmount == 120.0),
        isTrue,
      );

      // Verify BookingSyncService recorded custom_request and booking_confirmed notifications
      expect(
        BookingSyncService.sentNotifications.any((n) => n.category == 'custom_request'),
        isTrue,
      );
      expect(
        BookingSyncService.sentNotifications.any((n) => n.category == 'booking_confirmed'),
        isTrue,
      );
    });

    testWidgets('End-to-End Reschedule & Cancellation Flow: AppointmentDetailScreen reschedules and cancels appointments across calendar, client list, chat, and BookingSyncService',
        (tester) async {
      tester.view.physicalSize = const Size(800, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      final testApt = DashboardAppointment(
        id: 'cal_resched_test_1',
        clientName: 'Taylor Swift',
        serviceType: 'Flash: Lunar Moth',
        duration: '2.5 hrs',
        time: '11:00 AM',
        scheduledDate: DateTime(2026, 10, 15),
        date: 'Oct 15, 2026',
        placement: 'Upper Arm / Bicep',
        notes: 'Fine line lunar moth.',
        depositPaid: 80,
        fullPrice: 280,
        artworkImageUrl: 'assets/images/flash_fineline_flora.jpg',
        visitType: 'Flash Tattoo',
      );
      ArtistDashboardRepository.addCalendarAppointment(testApt);

      await tester.pumpWidget(
        MaterialApp(
          home: AppointmentDetailScreen(appointment: testApt),
        ),
      );
      await tester.pumpAndSettle();

      // 1. Open Reschedule sheet
      await tester.ensureVisible(find.byKey(const Key('reschedule_appointment_button')));
      await tester.tap(find.byKey(const Key('reschedule_appointment_button')));
      await tester.pumpAndSettle();

      expect(find.text('SELECT WORKING DAY'), findsOneWidget);
      expect(find.text('SELECT TIME SLOT'), findsOneWidget);

      // Select '3:00 PM' slot and confirm reschedule
      await tester.tap(find.text('3:00 PM'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('confirm_reschedule_button')));
      await tester.pumpAndSettle();

      // Verify AppointmentDetailScreen header updated to 3:00 PM
      expect(find.text('3:00 PM'), findsOneWidget);

      // Verify ArtistDashboardRepository.calendarAppointments updated
      final updatedCalApt = ArtistDashboardRepository.calendarAppointments.firstWhere(
        (a) => a.id == 'cal_resched_test_1',
      );
      expect(updatedCalApt.time, '3:00 PM');

      // Verify BookingSyncService dispatched a 'rescheduled' notification
      expect(
        BookingSyncService.sentNotifications.any(
          (n) => n.appointmentId == 'cal_resched_test_1' && n.category == 'rescheduled',
        ),
        isTrue,
      );

      // 2. Open Cancel Confirmation sheet and cancel the appointment
      await tester.ensureVisible(find.byKey(const Key('cancel_appointment_button')));
      await tester.tap(find.byKey(const Key('cancel_appointment_button')));
      await tester.pumpAndSettle();

      expect(find.text('Cancel Appointment?'), findsOneWidget);
      await tester.tap(find.byKey(const Key('confirm_cancel_appointment_button')));
      await tester.pumpAndSettle();

      // Verify appointment was removed from calendarAppointments
      expect(
        ArtistDashboardRepository.calendarAppointments.any((a) => a.id == 'cal_resched_test_1'),
        isFalse,
      );

      // Verify BookingSyncService dispatched a 'cancelled' notification
      expect(
        BookingSyncService.sentNotifications.any(
          (n) => n.appointmentId == 'cal_resched_test_1' && n.category == 'cancelled',
        ),
        isTrue,
      );
    });

    testWidgets('Step 3: Displays secure Stripe checkout card and processes payment',
        (tester) async {
      tester.view.physicalSize = const Size(800, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(
        const MaterialApp(
          home: FlashBookingScreen(
            flash: testFlash,
            artist: testArtist,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Navigate to Step 2
      await tester.tap(find.text('Continue to Details'));
      await tester.pumpAndSettle();

      // Navigate to Step 3 (explicitly agree to 18+ & studio policies)
      await tester.tap(find.byType(Checkbox));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Continue to Payment'));
      await tester.pumpAndSettle();

      // Verify Stripe checkout card
      expect(find.text('SECURE CHECKOUT VIA STRIPE'), findsOneWidget);
      expect(find.text('Supports Apple Pay, Cards & Link'), findsOneWidget);

      // Verify payment button is enabled and can process purchase
      expect(find.text('Pay \$75 Deposit & Confirm'), findsOneWidget);
      await tester.tap(find.text('Pay \$75 Deposit & Confirm'));
      await tester.pump(const Duration(milliseconds: 1000));
      await tester.pumpAndSettle();

      // Successfully reaches Step 4 Confirmation
      expect(find.text('Flash Claimed & Booked!'), findsOneWidget);
    });

    test('CalendarEventLauncher builds event with real session details, parsed start time, and duration', () {
      final event = CalendarEventLauncher.buildTattooAppointmentEvent(
        date: DateTime(2026, 12, 10),
        timeSlot: '2:30 PM',
        durationLabel: '3.0 hrs',
        flashTitle: 'Obsidian Serpent',
        artistName: 'Maree Raven',
        studioName: 'Obsidian Atelier',
        studioAddress: '123 Ink St, Portland, OR',
        placement: 'Forearm',
        depositAmount: 80,
        totalPrice: 280,
      );

      expect(event.title, 'Tattoo Session: Obsidian Serpent with Maree Raven');
      expect(event.location, 'Obsidian Atelier — 123 Ink St, Portland, OR');
      expect(event.startDate, DateTime(2026, 12, 10, 14, 30));
      expect(event.endDate, DateTime(2026, 12, 10, 17, 30));
      expect(event.description, contains('Piece: Obsidian Serpent'));
      expect(event.description, contains('Artist: Maree Raven'));
      expect(event.description, contains('Placement: Forearm'));
      expect(event.description, contains('Deposit Paid: \$80'));
      expect(event.description, contains('Remaining Balance at Studio: \$200'));
    });

    testWidgets('Step 4 Confirmation: tapping Add to Calendar saves real event and shows Added to Calendar confirmation',
        (tester) async {
      tester.view.physicalSize = const Size(800, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      Event? capturedEvent;
      CalendarEventLauncher.debugAddEventCallback = (event) async {
        capturedEvent = event;
        return true;
      };

      await tester.pumpWidget(
        const MaterialApp(
          home: FlashBookingScreen(
            flash: testFlash,
            artist: testArtist,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('3:00 PM'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Continue to Details'));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(Checkbox));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Continue to Payment'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Pay \$75 Deposit & Confirm'));
      await tester.pump(const Duration(milliseconds: 1000));
      await tester.pumpAndSettle();

      expect(find.text('Add to Calendar'), findsOneWidget);

      await tester.ensureVisible(
        find.byKey(const Key('confirmation_add_to_calendar_button')),
      );
      await tester.tap(
        find.byKey(const Key('confirmation_add_to_calendar_button')),
      );
      await tester.pumpAndSettle();

      expect(capturedEvent, isNotNull);
      expect(
        capturedEvent!.title,
        'Tattoo Session: Obsidian Serpent & Peony with Maree Raven',
      );
      expect(capturedEvent!.location, 'Private Studio — Downtown Arts District, LA');
      expect(capturedEvent!.startDate.hour, 15);
      expect(capturedEvent!.startDate.minute, 0);
      expect(
        capturedEvent!.endDate.difference(capturedEvent!.startDate),
        const Duration(minutes: 180),
      );

      expect(
        find.text('Appointment saved to your device calendar!'),
        findsOneWidget,
      );
      expect(find.text('Added to Calendar'), findsOneWidget);
      expect(find.text('Add to Calendar'), findsNothing);
      expect(find.byIcon(AppIcons.checkCircleFilled), findsOneWidget);
    });

    testWidgets('BookingReceiptMessageTile shows visual confirmation on save and preserves Add to Calendar on cancel',
        (tester) async {
      Event? capturedEvent;
      bool shouldSucceed = false;
      CalendarEventLauncher.debugAddEventCallback = (event) async {
        capturedEvent = event;
        return shouldSucceed;
      };

      final msg = ChatMessage(
        id: 'receipt_cal_test_1',
        senderId: 'system',
        senderName: 'System',
        text: 'Deposit Paid',
        timestamp: DateTime(2026, 12, 1, 10, 0),
        isFromArtist: true,
        type: ChatMessageType.receipt,
        receiptAmount: 75.0,
        appointmentDate: DateTime(2026, 12, 18),
        appointmentTimeSlot: '1:30 PM',
        appointmentDurationMinutes: 150,
        artistName: 'Sera Fox',
        studioLocation: 'Foxglove Studio, Seattle',
        flashTitle: 'Midnight Fox',
        placement: 'Calf',
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: BookingReceiptMessageTile(message: msg),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Dec 18, 2026 • 1:30 PM'), findsOneWidget);
      expect(find.text('Add to Calendar'), findsOneWidget);

      // Cancelled / denied by user -> stays 'Add to Calendar', no success snackbar
      await tester.tap(find.byKey(const Key('receipt_add_to_calendar_button')));
      await tester.pumpAndSettle();

      expect(capturedEvent, isNotNull);
      expect(find.text('Add to Calendar'), findsOneWidget);
      expect(find.text('Added to Calendar'), findsNothing);
      expect(
        find.text('Appointment saved to your device calendar!'),
        findsNothing,
      );

      // Confirmed save -> snackbar + button transitions to 'Added to Calendar'
      shouldSucceed = true;
      await tester.tap(find.byKey(const Key('receipt_add_to_calendar_button')));
      await tester.pumpAndSettle();

      expect(capturedEvent!.title, 'Tattoo Session: Midnight Fox with Sera Fox');
      expect(capturedEvent!.location, 'Foxglove Studio, Seattle');
      expect(capturedEvent!.startDate, DateTime(2026, 12, 18, 13, 30));
      expect(
        capturedEvent!.endDate.difference(capturedEvent!.startDate),
        const Duration(minutes: 150),
      );
      expect(
        find.text('Appointment saved to your device calendar!'),
        findsOneWidget,
      );
      expect(find.text('Added to Calendar'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const Key('receipt_add_to_calendar_button')),
          matching: find.byIcon(AppIcons.checkCircleFilled),
        ),
        findsOneWidget,
      );
    });

    testWidgets(
        'Step 3: Failed payment never confirms booking and surfaces server error',
        (tester) async {
      tester.view.physicalSize = const Size(800, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      final failingStripe = StripeService(
        isProductionOverride: true,
        isStripeConfiguredOverride: false,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: FlashBookingScreen(
            flash: testFlash,
            artist: testArtist,
            stripeService: failingStripe,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Continue to Details'));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(Checkbox));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Continue to Payment'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Pay \$75 Deposit & Confirm'));
      await tester.pumpAndSettle();

      // Must NOT advance to Confirmation when payment fails
      expect(find.text('Flash Claimed & Booked!'), findsNothing);
      expect(find.text('PAYMENT BREAKDOWN'), findsOneWidget);
      expect(find.textContaining('temporarily unavailable'), findsOneWidget);
    });

    testWidgets(
        'Step 2 displays artist custom enabled cancellation and refund policies and hides disabled policies',
        (tester) async {
      tester.view.physicalSize = const Size(800, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      final customPolicyArtist = testArtist.copyWith(
        policies: const [
          StudioPolicy(
            title: '72-Hour Cancellation Rule',
            description: 'Reschedules require 72 hours notice before the session.',
            iconKey: 'cancellation',
            isEnabled: true,
          ),
          StudioPolicy(
            title: 'Refund Policy',
            description: 'Full refund only if the artist cancels.',
            iconKey: 'refund',
            isEnabled: true,
          ),
          StudioPolicy(
            title: 'Hidden Draft Policy',
            description: 'This disabled policy should not show in checkout.',
            iconKey: 'general',
            isEnabled: false,
          ),
        ],
      );

      await tester.pumpWidget(
        MaterialApp(
          home: FlashBookingScreen(
            flash: testFlash,
            artist: customPolicyArtist,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Continue to Details'));
      await tester.pumpAndSettle();

      expect(find.text('72-Hour Cancellation Rule'), findsOneWidget);
      expect(
        find.text('Reschedules require 72 hours notice before the session.'),
        findsOneWidget,
      );
      expect(find.text('Refund Policy'), findsOneWidget);
      expect(
        find.text('Full refund only if the artist cancels.'),
        findsOneWidget,
      );
      expect(find.byIcon(AppIcons.eventBusy), findsOneWidget);
      expect(find.byIcon(AppIcons.currencyExchange), findsOneWidget);
      expect(find.text('Hidden Draft Policy'), findsNothing);
    });

    testWidgets(
      'Exiting confirmation DM routes newly created client with incomplete profile to ProfileSetupScreen pre-filled with booking name',
      (tester) async {
        tester.view.physicalSize = const Size(800, 1400);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() => tester.view.resetPhysicalSize());

        final fakeFirestore = FakeFirebaseFirestore();
        const clientUid = 'new_booked_client_1';
        await fakeFirestore.collection('users').doc(clientUid).set({
          'uid': clientUid,
          'role': 'client',
          'email': 'jordan@flash.ink',
          'phoneNumber': '+15552345678',
          'phoneVerified': true,
          'profileCompleted': false,
        });
        final fakeAuth = _BookingFlowFakeAuth(
          _BookingFlowFakeUser(
            uid: clientUid,
            email: 'jordan@flash.ink',
            phoneNumber: '+15552345678',
          ),
        );

        await tester.pumpWidget(
          MaterialApp(
            home: FlashBookingScreen(
              flash: testFlash,
              artist: testArtist,
              firestore: fakeFirestore,
              authService: fakeAuth,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Step 1 -> Step 2
        await tester.tap(find.text('Continue to Details'));
        await tester.pumpAndSettle();

        // Enter booking name Jordan Taylor
        await tester.enterText(
          find.byType(TextField).first,
          'Jordan Taylor',
        );
        await tester.tap(find.byType(Checkbox));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Continue to Payment'));
        await tester.pumpAndSettle();

        // Step 3 -> Step 4
        await tester.tap(find.text('Pay \$75 Deposit & Confirm'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 1000));
        await tester.pumpAndSettle();
        expect(find.text('Flash Claimed & Booked!'), findsOneWidget);

        // Tap Done -> opens auto-populated confirmation DM
        await tester.ensureVisible(find.text('Done'));
        await tester.tap(find.text('Done'));
        await tester.pumpAndSettle();
        expect(find.byType(ChatConversationScreen), findsOneWidget);

        // Exit DM -> navigates to ProfileSetupScreen with pre-filled name
        await tester.tap(find.byKey(const Key('chat_back_button')));
        await tester.pumpAndSettle();

        expect(find.byType(ProfileSetupScreen), findsOneWidget);
        final firstField = tester.widget<TextField>(
          find.byKey(const Key('first_name_input_field')),
        );
        final lastField = tester.widget<TextField>(
          find.byKey(const Key('last_name_input_field')),
        );
        expect(firstField.controller?.text, 'Jordan');
        expect(lastField.controller?.text, 'Taylor');
      },
    );

    testWidgets(
      'Exiting confirmation DM pops cleanly without ProfileSetupScreen when client profile is already complete',
      (tester) async {
        tester.view.physicalSize = const Size(800, 1400);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() => tester.view.resetPhysicalSize());

        final fakeFirestore = FakeFirebaseFirestore();
        const clientUid = 'complete_booked_client_1';
        await fakeFirestore.collection('users').doc(clientUid).set({
          'uid': clientUid,
          'role': 'client',
          'email': 'alex@flash.ink',
          'phoneNumber': '+15552345678',
          'phoneVerified': true,
          'profileCompleted': true,
        });
        final fakeAuth = _BookingFlowFakeAuth(
          _BookingFlowFakeUser(
            uid: clientUid,
            email: 'alex@flash.ink',
            phoneNumber: '+15552345678',
            displayName: 'Alex Rivers',
          ),
        );

        await tester.pumpWidget(
          MaterialApp(
            home: FlashDetailsScreen(
              flash: testFlash,
              artist: testArtist,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Launch FlashBookingScreen directly with injected Firestore + Auth
        final navigator = tester.state<NavigatorState>(find.byType(Navigator));
        navigator.push(
          MaterialPageRoute<bool>(
            builder: (_) => FlashBookingScreen(
              flash: testFlash,
              artist: testArtist,
              firestore: fakeFirestore,
              authService: fakeAuth,
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Continue to Details'));
        await tester.pumpAndSettle();
        await tester.tap(find.byType(Checkbox));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Continue to Payment'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Pay \$75 Deposit & Confirm'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 1000));
        await tester.pumpAndSettle();

        await tester.ensureVisible(find.text('Done'));
        await tester.tap(find.text('Done'));
        await tester.pumpAndSettle();
        expect(find.byType(ChatConversationScreen), findsOneWidget);

        await tester.tap(find.byKey(const Key('chat_back_button')));
        await tester.pumpAndSettle();

        expect(find.byType(ProfileSetupScreen), findsNothing);
        expect(find.byType(FlashDetailsScreen), findsOneWidget);
      },
    );
  });
}

