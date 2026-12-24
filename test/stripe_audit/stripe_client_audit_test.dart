import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/material.dart';
import 'package:flutter_stripe/flutter_stripe.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flash_ink/core/mock/mock_data_config.dart';
import 'package:flash_ink/models/artist.dart';
import 'package:flash_ink/repositories/artist_dashboard_repository.dart';
import 'package:flash_ink/screens/artist_dashboard/artist_earnings_screen.dart';
import 'package:flash_ink/screens/booking/flash_booking_screen.dart';
import 'package:flash_ink/services/stripe_service.dart';
import '../helpers/fake_recovery_functions.dart';

class _AsyncFakeFunctions extends Fake implements FirebaseFunctions {
  final List<RecordedCallableInvocation> invocations = [];
  Future<Map<String, dynamic>> Function(
      String name, Map<String, dynamic> data)? handler;

  @override
  HttpsCallable httpsCallable(String name, {HttpsCallableOptions? options}) {
    return _AsyncFakeCallable(name, this);
  }

  Future<Map<String, dynamic>> _dispatch(
    String name,
    Map<String, dynamic> data,
  ) async {
    invocations.add(RecordedCallableInvocation(name, data));
    if (handler != null) {
      return handler!(name, data);
    }
    return const {};
  }
}

class _AsyncFakeCallable extends Fake implements HttpsCallable {
  final String name;
  final _AsyncFakeFunctions backend;

  _AsyncFakeCallable(this.name, this.backend);

  @override
  Future<HttpsCallableResult<T>> call<T>([dynamic parameters]) async {
    final data = <String, dynamic>{
      if (parameters is Map)
        for (final entry in parameters.entries)
          entry.key.toString(): entry.value,
    };
    final result = await backend._dispatch(name, data);
    return _AsyncFakeCallableResult<T>(result as T);
  }
}

class _AsyncFakeCallableResult<T> extends Fake
    implements HttpsCallableResult<T> {
  @override
  final T data;

  _AsyncFakeCallableResult(this.data);
}

class _DelayedConfirmationSettingsFirestore extends Fake
    implements FirebaseFirestore {
  final Completer<DocumentSnapshot<Map<String, dynamic>>> settingsCompleter;

  _DelayedConfirmationSettingsFirestore(this.settingsCompleter);

  @override
  CollectionReference<Map<String, dynamic>> collection(String collectionPath) {
    return _DelayedCollectionRef(collectionPath, settingsCompleter);
  }
}

// ignore: subtype_of_sealed_class
class _DelayedCollectionRef extends Fake
    implements CollectionReference<Map<String, dynamic>> {
  @override
  final String path;
  final Completer<DocumentSnapshot<Map<String, dynamic>>> settingsCompleter;

  _DelayedCollectionRef(this.path, this.settingsCompleter);

  @override
  DocumentReference<Map<String, dynamic>> doc([String? docPath]) {
    return _DelayedDocRef('$path/$docPath', settingsCompleter);
  }
}

// ignore: subtype_of_sealed_class
class _DelayedDocRef extends Fake
    implements DocumentReference<Map<String, dynamic>> {
  final String fullPath;
  final Completer<DocumentSnapshot<Map<String, dynamic>>> settingsCompleter;

  _DelayedDocRef(this.fullPath, this.settingsCompleter);

  @override
  CollectionReference<Map<String, dynamic>> collection(String collectionPath) {
    return _DelayedCollectionRef('$fullPath/$collectionPath', settingsCompleter);
  }

  @override
  Future<DocumentSnapshot<Map<String, dynamic>>> get([GetOptions? options]) {
    if (fullPath.endsWith('/private/settings')) {
      return settingsCompleter.future;
    }
    return Future.value(_EmptyDocSnapshot());
  }

  @override
  Future<void> set(Map<String, dynamic> data, [SetOptions? options]) async {}
}

// ignore: subtype_of_sealed_class
class _EmptyDocSnapshot extends Fake
    implements DocumentSnapshot<Map<String, dynamic>> {
  @override
  bool get exists => false;

  @override
  Map<String, dynamic>? data() => null;
}

class _AuditControllableStripeService extends StripeService {
  final Future<LiveStripeEarningsSnapshot> Function()? onFetchEarnings;

  _AuditControllableStripeService({
    this.onFetchEarnings,
  }) : super(
          isProductionOverride: true,
          isStripeConfiguredOverride: true,
        );

  @override
  Future<StripePaymentResponse> presentDepositPaymentSheet({
    required double amountInDollars,
    required String flashTitle,
    String? flashId,
    String? customRequestId,
    String? parentAppointmentId,
    String? healedPhotoUrl,
    String? threadId,
    String? clientSecret,
    String? customerEmail,
    String? customerName,
    String? customerPhone,
    String? artistId,
    @Deprecated(
        'Pass artistId instead; server resolves private Stripe account securely.')
    String? artistStripeAccountId,
    String? bookingId,
    String? selectedDate,
    String? selectedTimeSlot,
    int? startMinutes,
    int? durationMinutes,
    int? bufferMinutes,
    String? holdId,
    String? placement,
    String? clientNotes,
    bool isSilentAppointment = false,
  }) {
    return Future.value(
      const StripePaymentResponse(
        status: StripePaymentStatus.success,
        paymentIntentId: 'pi_test_audit_widget',
        bookingId: 'INK-AUDIT-WIDGET',
        depositCents: 7500,
        platformFeeCents: 0,
        totalChargeCents: 7500,
      ),
    );
  }

  @override
  Future<LiveStripeEarningsSnapshot> fetchLiveEarningsSnapshot() {
    if (onFetchEarnings != null) {
      return onFetchEarnings!();
    }
    return Future.value(const LiveStripeEarningsSnapshot());
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    MockDataConfig.resetDebugOverride();
    ArtistDashboardRepository.resetMockData();
  });

  group('Stripe Client Security & Money-Safety Audit', () {
    test(
      'Scenario 1 (Flutter Double-Tap Lock): concurrent presentDepositPaymentSheet calls MUST block duplicate createPaymentIntent and PaymentSheet invocations (F-13)',
      () async {
        MockDataConfig.debugOverride = false;
        final piCompleter = Completer<Map<String, dynamic>>();
        final sheetCompleter = Completer<void>();
        var sheetPresentations = 0;

        final fakeFunctions = _AsyncFakeFunctions()
          ..handler = (name, data) async {
            if (name == 'createPaymentIntent') {
              return piCompleter.future;
            }
            return const {'released': true};
          };

        final service = StripeService(
          functions: fakeFunctions,
          isProductionOverride: true,
          isStripeConfiguredOverride: true,
          paymentSheetPresenter: ({
            required String clientSecret,
            String? customerEmail,
            String? customerName,
          }) async {
            sheetPresentations++;
            await sheetCompleter.future;
          },
        );

        // Fire two concurrent checkout invocations (simulating double-tap race).
        final firstFuture = service.presentDepositPaymentSheet(
          amountInDollars: 75.0,
          flashTitle: 'Sacred Dagger',
          flashId: 'flash_dagger_1',
          artistId: 'artist_1',
          bookingId: 'INK-CLIENT-1',
          selectedDate: '2027-01-15',
          selectedTimeSlot: '11:00 AM',
          startMinutes: 660,
          durationMinutes: 120,
          bufferMinutes: 60,
        );
        final secondFuture = service.presentDepositPaymentSheet(
          amountInDollars: 75.0,
          flashTitle: 'Sacred Dagger',
          flashId: 'flash_dagger_1',
          artistId: 'artist_1',
          bookingId: 'INK-CLIENT-1',
          selectedDate: '2027-01-15',
          selectedTimeSlot: '11:00 AM',
          startMinutes: 660,
          durationMinutes: 120,
          bufferMinutes: 60,
        );

        piCompleter.complete({
          'clientSecret': 'pi_test_doubletap_secret',
          'id': 'pi_test_doubletap',
          'bookingId': 'INK-SERVER-1',
          'depositCents': 7500,
          'platformFeeCents': 0,
          'totalChargeCents': 7500,
          'promoFeeWaived': true,
          'freeBookingsRemaining': 1,
        });
        sheetCompleter.complete();

        final results = await Future.wait([firstFuture, secondFuture]);
        final createCalls = fakeFunctions.invocations
            .where((i) => i.name == 'createPaymentIntent')
            .toList();

        expect(
          createCalls.length,
          equals(1),
          reason:
              'StripeService.presentDepositPaymentSheet must hold an in-flight lock so concurrent double-taps only call createPaymentIntent once (F-13).',
        );
        expect(
          sheetPresentations,
          equals(1),
          reason:
              'PaymentSheet must only be presented once during concurrent double-tap (F-13).',
        );
        expect(results.where((r) => r.isSuccess).length, equals(1));
      },
    );

    test(
      'Scenario 5 (Flutter Tamper Rejection): never sends client price or attacker acct_ destination to createPaymentIntent and preserves exact server cents',
      () async {
        MockDataConfig.debugOverride = false;
        final fakeFunctions = _AsyncFakeFunctions()
          ..handler = (name, data) async {
            if (name == 'createPaymentIntent') {
              return {
                'clientSecret': 'pi_test_tamper_secret',
                'id': 'pi_test_tamper',
                'bookingId': 'INK-SERVER-TAMPER',
                'depositCents': 7500,
                'platformFeeCents': 0,
                'totalChargeCents': 7500,
                'promoFeeWaived': true,
                'freeBookingsRemaining': 1,
              };
            }
            return const {};
          };

        final service = StripeService(
          functions: fakeFunctions,
          isProductionOverride: true,
          isStripeConfiguredOverride: true,
          paymentSheetPresenter: ({
            required String clientSecret,
            String? customerEmail,
            String? customerName,
          }) async {},
        );

        final response = await service.presentDepositPaymentSheet(
          amountInDollars: 0.01, // Tampered client price!
          flashTitle: 'Sacred Dagger',
          flashId: 'flash_dagger_1',
          artistId: 'artist_1',
          // ignore: deprecated_member_use_from_same_package
          artistStripeAccountId: 'acct_attacker_999',
          bookingId: 'INK-CLIENT-FORGED',
          selectedDate: '2027-01-20',
          selectedTimeSlot: '11:00 AM',
        );

        expect(response.isSuccess, isTrue);
        expect(response.bookingId, equals('INK-SERVER-TAMPER'));
        expect(response.depositCents, equals(7500));
        expect(response.platformFeeCents, equals(0));
        expect(response.totalChargeCents, equals(7500));

        final sent = fakeFunctions.invocations.single.data;
        expect(sent.containsKey('amount'), isFalse);
        expect(sent.containsKey('amountInDollars'), isFalse);
        expect(sent.containsKey('depositCents'), isFalse);
        expect(sent.containsKey('totalChargeCents'), isFalse);
        expect(sent.containsKey('artistStripeAccountId'), isFalse);
        expect(sent.values.any((v) => v.toString().startsWith('acct_')), isFalse);
      },
    );

    test(
      'Scenario 4 (Flutter Failure & Lock Release): PaymentSheet cancel/failure releases server checkout lock and surfaces error without silent fallback',
      () async {
        MockDataConfig.debugOverride = false;
        final fakeFunctions = _AsyncFakeFunctions()
          ..handler = (name, data) async {
            if (name == 'createPaymentIntent') {
              return {
                'clientSecret': 'pi_test_fail_secret',
                'id': 'pi_test_fail',
                'bookingId': 'INK-SERVER-LOCK-99',
              };
            }
            if (name == 'releaseCheckoutLock') {
              return {'released': true, 'bookingId': data['bookingId']};
            }
            return const {};
          };

        final service = StripeService(
          functions: fakeFunctions,
          isProductionOverride: true,
          isStripeConfiguredOverride: true,
          paymentSheetPresenter: ({
            required String clientSecret,
            String? customerEmail,
            String? customerName,
          }) async {
            throw const StripeException(
              error: LocalizedErrorMessage(
                code: FailureCode.Failed,
                localizedMessage: 'Your card was declined.',
                message: 'Your card was declined.',
              ),
            );
          },
        );

        final response = await service.presentDepositPaymentSheet(
          amountInDollars: 75.0,
          flashTitle: 'Sacred Dagger',
          flashId: 'flash_dagger_1',
          artistId: 'artist_1',
          bookingId: 'INK-LOCAL-FALLBACK',
          selectedDate: '2027-01-20',
          selectedTimeSlot: '11:00 AM',
        );

        expect(response.isFailed, isTrue);
        expect(response.isSimulated, isFalse);
        expect(response.errorMessage, contains('Your card was declined.'));

        final releaseCalls = fakeFunctions.invocations
            .where((i) => i.name == 'releaseCheckoutLock')
            .toList();
        expect(releaseCalls.length, equals(1));
        expect(
          releaseCalls.single.data['bookingId'],
          equals('INK-SERVER-LOCK-99'),
          reason:
              'Must release checkout lock using the authoritative server bookingId.',
        );
      },
    );

    testWidgets(
      'Flutter Guardrail (Mounted Safety): FlashBookingScreen MUST guard mounted after confirmation settings await before calling setState (F-14)',
      (tester) async {
        MockDataConfig.debugOverride = true;
        tester.view.physicalSize = const Size(800, 1400);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() => tester.view.resetPhysicalSize());

        final settingsCompleter =
            Completer<DocumentSnapshot<Map<String, dynamic>>>();
        final delayedFirestore =
            _DelayedConfirmationSettingsFirestore(settingsCompleter);
        final stripe = _AuditControllableStripeService();

        const flash = FlashArtwork(
          id: 'flash_mounted_1',
          artistId: 'artist_mounted_1',
          artistName: 'Maya Ink',
          title: 'Mounted Test Dagger',
          imageUrl: '',
          price: 250,
          deposit: 75,
          dimensions: '4" x 6"',
          estimatedTime: '2.0 hrs',
          location: 'Forearm',
          status: FlashStatus.available,
        );
        const artist = Artist(
          id: 'artist_mounted_1',
          name: 'Maya Ink',
          avatarUrl: '',
          location: 'Austin, TX',
          studioType: 'Private Studio',
          rating: 5.0,
          minDeposit: 50,
          availablePieces: 1,
          images: [],
        );

        await tester.pumpWidget(
          MaterialApp(
            home: FlashBookingScreen(
              flash: flash,
              artist: artist,
              firestore: delayedFirestore,
              stripeService: stripe,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Advance Step 0 -> Step 1 -> Step 2
        await tester.tap(find.text('Continue to Details'));
        await tester.pumpAndSettle();
        // Agree to studio policies checkbox/toggle if required.
        final policyCheckbox = find.byType(Checkbox);
        if (policyCheckbox.evaluate().isNotEmpty) {
          await tester.tap(policyCheckbox.first);
          await tester.pumpAndSettle();
        } else {
          final agreeText = find.textContaining('agree', findRichText: true);
          if (agreeText.evaluate().isNotEmpty) {
            await tester.ensureVisible(agreeText.first);
            await tester.tap(agreeText.first);
            await tester.pumpAndSettle();
          }
        }
        await tester.tap(find.text('Continue to Payment'));
        await tester.pumpAndSettle();

        final payButton = find.text('Pay \$75 Deposit & Confirm');
        expect(payButton, findsOneWidget);
        await tester.ensureVisible(payButton);
        await tester.tap(payButton);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        // Unmount FlashBookingScreen while loadFlashBookingConfirmationSettings is still awaiting!
        await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));
        await tester.pump();

        // Now complete the pending Firestore read after widget disposal.
        settingsCompleter.complete(_EmptyDocSnapshot());
        await tester.pump();

        // Any uncaught `setState() called after dispose()` will be captured here!
        final dynamic uncaught = tester.takeException();
        expect(
          uncaught,
          isNull,
          reason:
              'FlashBookingScreen must check `if (!mounted) return;` after awaiting loadFlashBookingConfirmationSettings before calling setState (F-14).',
        );
      },
    );

    testWidgets(
      'Flutter Guardrail (Visible Error Surfacing): ArtistEarningsScreen surfaces live Stripe fetch failure instead of silently showing stale balance (F-15)',
      (tester) async {
        MockDataConfig.debugOverride = false;
        tester.view.physicalSize = const Size(800, 1400);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() => tester.view.resetPhysicalSize());

        final failingStripe = _AuditControllableStripeService(
          onFetchEarnings: () async => const LiveStripeEarningsSnapshot(
            errorMessage: 'Stripe balance service temporarily unreachable.',
          ),
        );

        const artist = Artist(
          id: 'artist_earnings_1',
          name: 'Maya Ink',
          avatarUrl: '',
          location: 'Austin, TX',
          studioType: 'Private Studio',
          rating: 5.0,
          minDeposit: 50,
          availablePieces: 1,
          images: [],
        );

        await tester.pumpWidget(
          MaterialApp(
            home: ArtistEarningsScreen(
              artist: artist,
              stripeService: failingStripe,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.textContaining('Stripe balance service temporarily unreachable'),
          findsOneWidget,
          reason:
              'ArtistEarningsScreen must visibly surface fetchLiveEarningsSnapshot errors instead of silently falling back to stale mock earnings (F-15).',
        );
      },
    );
  });
}
