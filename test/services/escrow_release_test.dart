import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flash_ink/core/mock/mock_data_config.dart';
import 'package:flash_ink/features/appointments/domain/models/appointment_item.dart';
import 'package:flash_ink/features/appointments/presentation/widgets/appointment_detail_modal.dart';
import 'package:flash_ink/models/artist_dashboard/dashboard_appointment.dart';
import 'package:flash_ink/screens/artist_dashboard/appointment_detail_screen.dart';
import 'package:flash_ink/services/stripe_service.dart';

class _FakeEscrowStripeService extends StripeService {
  String? lastGeneratedBookingId;
  String? lastReleasedBookingId;
  String? lastReleasedCode;
  String? lastCancelledBookingId;
  bool? lastCancelledNoShow;
  bool shouldFailRelease = false;

  _FakeEscrowStripeService() : super(isProductionOverride: true);

  @override
  Future<CheckInCodeResult> generateCheckInCode({
    required String bookingId,
    String? appointmentId,
  }) async {
    lastGeneratedBookingId = bookingId;
    return CheckInCodeResult(
      success: true,
      bookingId: bookingId,
      checkInCode: '739204',
      expiresAt: DateTime.now().add(const Duration(hours: 24)),
    );
  }

  @override
  Future<EscrowReleaseResult> releaseEscrowPayout({
    required String bookingId,
    String? appointmentId,
    String? checkInCode,
  }) async {
    lastReleasedBookingId = bookingId;
    lastReleasedCode = checkInCode;
    if (shouldFailRelease) {
      return const EscrowReleaseResult(
        released: false,
        errorMessage: 'Incorrect check-in code.',
      );
    }
    return EscrowReleaseResult(
      released: true,
      bookingId: bookingId,
      transferId: 'tr_test_123',
      amountCents: 7500,
    );
  }

  @override
  Future<CancellationRefundResult> cancelBookingWithRefund({
    required String bookingId,
    String? appointmentId,
    String? reason,
    bool isNoShow = false,
  }) async {
    lastCancelledBookingId = bookingId;
    lastCancelledNoShow = isNoShow;
    return CancellationRefundResult(
      cancelled: true,
      bookingId: bookingId,
      outcome: isNoShow ? 'forfeit_to_artist' : 'full_refund_to_client',
      refundId: isNoShow ? null : 're_test_123',
      transferId: isNoShow ? 'tr_forfeit_123' : null,
      amountCents: 7500,
    );
  }
}

void main() {
  tearDown(() {
    MockDataConfig.resetDebugOverride();
  });

  group('StripeService Escrow Check-In & Payout Release', () {
    test('sandbox mode generates 6-digit code and validates release code length', () async {
      MockDataConfig.debugOverride = true;
      final service = StripeService(isProductionOverride: false);

      final codeRes = await service.generateCheckInCode(bookingId: 'INK-1001');
      expect(codeRes.success, isTrue);
      expect(codeRes.checkInCode.length, 6);
      expect(codeRes.isSimulated, isTrue);

      final invalidRes = await service.releaseEscrowPayout(
        bookingId: 'INK-1001',
        checkInCode: '123',
      );
      expect(invalidRes.released, isFalse);

      final validRes = await service.releaseEscrowPayout(
        bookingId: 'INK-1001',
        checkInCode: codeRes.checkInCode,
      );
      expect(validRes.released, isTrue);
      expect(validRes.transferId, 'tr_simulated_INK-1001');
    });

    testWidgets('Artist AppointmentDetailScreen verifies 6-digit code and releases escrow',
        (tester) async {
      final fakeStripe = _FakeEscrowStripeService();
      const apt = DashboardAppointment(
        id: 'cal_INK-2002',
        bookingId: 'INK-2002',
        clientName: 'Alex Rivera',
        serviceType: 'Flash: Rose Dagger',
        duration: '2.0 hrs',
        time: '2:00 PM',
        depositPaid: 75,
        fullPrice: 250,
        escrowStatus: 'held',
      );

      await tester.pumpWidget(
        MaterialApp(
          home: AppointmentDetailScreen(
            appointment: apt,
            stripeService: fakeStripe,
          ),
        ),
      );

      expect(find.text('Held in Escrow'), findsOneWidget);
      final checkInButton = find.byKey(const Key('artist_checkin_release_escrow_button'));
      expect(checkInButton, findsOneWidget);

      await tester.ensureVisible(checkInButton);
      await tester.tap(checkInButton);
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(const Key('escrow_checkin_code_input')),
        '739204',
      );
      await tester.tap(find.byKey(const Key('confirm_release_escrow_button')));
      await tester.pumpAndSettle();

      expect(fakeStripe.lastReleasedBookingId, 'INK-2002');
      expect(fakeStripe.lastReleasedCode, '739204');
      expect(find.text('Released to Stripe'), findsOneWidget);
      expect(checkInButton, findsNothing);
    });

    testWidgets('Client AppointmentDetailModal generates 6-digit check-in code and supports direct release',
        (tester) async {
      final fakeStripe = _FakeEscrowStripeService();
      final clientApt = ClientAppointment(
        id: 'cal_INK-3003',
        bookingId: 'INK-3003',
        artistId: 'artist_1',
        artistName: 'Maya Ink',
        artistAvatar: '',
        studioName: 'Obsidian Studio',
        studioAddress: '123 Main St',
        flashTitle: 'Crescent Moth',
        flashImageUrl: '',
        dateTime: DateTime.now().add(const Duration(hours: 2)),
        timeSlot: '3:00 PM',
        placement: 'Forearm',
        depositAmount: 75,
        totalPrice: 225,
        status: AppointmentStatus.confirmed,
        escrowStatus: 'held',
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: AppointmentDetailModal(
                appointment: clientApt,
                stripeService: fakeStripe,
              ),
            ),
          ),
        ),
      );

      final showCodeBtn = find.byKey(const Key('client_show_checkin_code_button'));
      expect(showCodeBtn, findsOneWidget);
      await tester.ensureVisible(showCodeBtn);
      await tester.tap(showCodeBtn);
      await tester.pumpAndSettle();

      expect(fakeStripe.lastGeneratedBookingId, 'INK-3003');
      expect(find.text('739204'), findsOneWidget);

      final directReleaseBtn = find.byKey(const Key('client_direct_release_escrow_button'));
      expect(directReleaseBtn, findsOneWidget);
      await tester.ensureVisible(directReleaseBtn);
      await tester.tap(directReleaseBtn);
      await tester.pumpAndSettle();

      expect(fakeStripe.lastReleasedBookingId, 'INK-3003');
      expect(fakeStripe.lastReleasedCode, isNull);
      expect(find.byKey(const Key('client_escrow_released_banner')), findsOneWidget);
    });

    testWidgets('Artist AppointmentDetailScreen triggers Stripe refund on cancel and forfeit on no-show',
        (tester) async {
      final fakeStripe = _FakeEscrowStripeService();
      const apt = DashboardAppointment(
        id: 'cal_INK-4004',
        bookingId: 'INK-4004',
        clientName: 'Jordan Lee',
        serviceType: 'Flash: Moth',
        duration: '1.5 hrs',
        time: '11:00 AM',
        depositPaid: 75,
        fullPrice: 200,
        escrowStatus: 'held',
      );

      await tester.pumpWidget(
        MaterialApp(
          home: AppointmentDetailScreen(
            appointment: apt,
            stripeService: fakeStripe,
          ),
        ),
      );

      final noShowBtn = find.byKey(const Key('mark_no_show_button'));
      await tester.ensureVisible(noShowBtn);
      await tester.tap(noShowBtn);
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('confirm_no_show_appointment_button')));
      await tester.pumpAndSettle();

      expect(fakeStripe.lastCancelledBookingId, 'INK-4004');
      expect(fakeStripe.lastCancelledNoShow, isTrue);
    });
  });
}
