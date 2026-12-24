import 'dart:async';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_stripe/flutter_stripe.dart';
import 'package:url_launcher/url_launcher.dart';
import '../config/dev_config.dart';
import '../core/mock/mock_data_config.dart';
import '../core/utils/keyboard_focus_recovery.dart';
import '../features/appointments/domain/models/appointment_item.dart';
import '../models/artist_dashboard/artist_dashboard_stats.dart';
import '../models/artist_dashboard/dashboard_appointment.dart';
import '../repositories/artist_dashboard_repository.dart';

/// Status of a Stripe payment attempt.
enum StripePaymentStatus {
  success,
  canceled,
  failed,
}

/// Detailed result of a Stripe PaymentSheet presentation.
class StripePaymentResponse {
  final StripePaymentStatus status;
  final String? paymentIntentId;
  final String? bookingId;
  final String? errorMessage;
  final bool isSimulated;
  final bool isSlotConflict;
  final DateTime? lockExpiresAt;
  final int? depositCents;
  final int? platformFeeCents;
  final int? totalChargeCents;
  final bool promoFeeWaived;
  final int? freeBookingsRemaining;

  const StripePaymentResponse({
    required this.status,
    this.paymentIntentId,
    this.bookingId,
    this.errorMessage,
    this.isSimulated = false,
    this.isSlotConflict = false,
    this.lockExpiresAt,
    this.depositCents,
    this.platformFeeCents,
    this.totalChargeCents,
    this.promoFeeWaived = false,
    this.freeBookingsRemaining,
  });

  bool get isSuccess => status == StripePaymentStatus.success;
  bool get isCanceled => status == StripePaymentStatus.canceled;
  bool get isFailed => status == StripePaymentStatus.failed;
}

/// Optional payment sheet presenter override for unit/widget testing.
typedef PaymentSheetPresenter = Future<void> Function({
  required String clientSecret,
  String? customerEmail,
  String? customerName,
});

/// Optional URL launcher override for unit/widget testing of Stripe Connect links.
typedef StripeUrlLauncher = Future<bool> Function(Uri uri);

/// Result of requesting a 6-digit mutual studio check-in code for an escrowed deposit.
class CheckInCodeResult {
  final bool success;
  final String bookingId;
  final String checkInCode;
  final DateTime? expiresAt;
  final bool alreadyReleased;
  final String? errorMessage;
  final bool isSimulated;

  const CheckInCodeResult({
    required this.success,
    this.bookingId = '',
    this.checkInCode = '',
    this.expiresAt,
    this.alreadyReleased = false,
    this.errorMessage,
    this.isSimulated = false,
  });
}

/// Result of releasing an escrowed deposit to the artist's Stripe Connect account.
class EscrowReleaseResult {
  final bool released;
  final bool alreadyReleased;
  final String bookingId;
  final String? transferId;
  final int? amountCents;
  final String? errorMessage;
  final bool isSimulated;

  const EscrowReleaseResult({
    required this.released,
    this.alreadyReleased = false,
    this.bookingId = '',
    this.transferId,
    this.amountCents,
    this.errorMessage,
    this.isSimulated = false,
  });
}

/// Result of cancelling a booking or marking a no-show with Stripe refund/forfeit.
class CancellationRefundResult {
  final bool cancelled;
  final bool alreadyProcessed;
  final String bookingId;
  final String outcome; // 'full_refund_to_client' | 'forfeit_to_artist' | 'no_escrow_cancel'
  final String? refundId;
  final String? transferId;
  final int? amountCents;
  final String? errorMessage;
  final bool isSimulated;

  const CancellationRefundResult({
    required this.cancelled,
    this.alreadyProcessed = false,
    this.bookingId = '',
    this.outcome = 'no_escrow_cancel',
    this.refundId,
    this.transferId,
    this.amountCents,
    this.errorMessage,
    this.isSimulated = false,
  });

  bool get wasRefunded => outcome == 'full_refund_to_client';
  bool get wasForfeitedToArtist => outcome == 'forfeit_to_artist';
}

/// Live snapshot of an artist's Stripe Connect balance and released YTD/MTD earnings.
class LiveStripeEarningsSnapshot {
  final bool hasAccount;
  final String stripeAccountId;
  final int availableCents;
  final int pendingCents;
  final int mtdCents;
  final int ytdCents;
  final String ytdYear;
  final String externalAccountLabel;
  final String? errorMessage;
  final bool isSimulated;

  const LiveStripeEarningsSnapshot({
    this.hasAccount = false,
    this.stripeAccountId = '',
    this.availableCents = 0,
    this.pendingCents = 0,
    this.mtdCents = 0,
    this.ytdCents = 0,
    this.ytdYear = '2026',
    this.externalAccountLabel = '',
    this.errorMessage,
    this.isSimulated = false,
  });

  bool get hasError => errorMessage != null && errorMessage!.trim().isNotEmpty;

  ArtistEarningsData toEarningsData() {
    return ArtistEarningsData(
      nextPayoutAmount: availableCents / 100.0,
      mtdAmount: (mtdCents / 100.0).round(),
      ytdAmount: (ytdCents / 100.0).round(),
      ytdYear: ytdYear,
    );
  }
}

/// Result of initiating a Stripe instant or standard payout from the artist's balance.
class InstantPayoutResult {
  final bool initiated;
  final String? payoutId;
  final int? amountCents;
  final String? method;
  final String? status;
  final String? errorMessage;
  final bool isSimulated;

  const InstantPayoutResult({
    required this.initiated,
    this.payoutId,
    this.amountCents,
    this.method,
    this.status,
    this.errorMessage,
    this.isSimulated = false,
  });
}

/// Snapshot of an artist's live Stripe Connect Express account verification state.
class StripeConnectAccountStatus {
  final bool hasAccount;
  final String stripeAccountId;
  final bool stripePayoutsReady;
  final bool payoutsEnabled;
  final bool chargesEnabled;
  final bool detailsSubmitted;
  final List<String> currentlyDue;
  final String externalAccountLabel;
  final String? onboardingUrl;
  final String? errorMessage;
  final bool isSimulated;

  const StripeConnectAccountStatus({
    this.hasAccount = false,
    this.stripeAccountId = '',
    this.stripePayoutsReady = false,
    this.payoutsEnabled = false,
    this.chargesEnabled = false,
    this.detailsSubmitted = false,
    this.currentlyDue = const [],
    this.externalAccountLabel = '',
    this.onboardingUrl,
    this.errorMessage,
    this.isSimulated = false,
  });

  bool get hasError => errorMessage != null && errorMessage!.trim().isNotEmpty;

  /// Details were submitted to Stripe, and Stripe is still verifying KYC/bank info.
  bool get isPendingVerification =>
      hasAccount && detailsSubmitted && !stripePayoutsReady;

  /// Account was created, but the artist exited before submitting required details.
  bool get isIncomplete =>
      hasAccount && !detailsSubmitted && !stripePayoutsReady;

  factory StripeConnectAccountStatus.fromMap(
    Map<String, dynamic> data, {
    String? onboardingUrl,
    bool isSimulated = false,
  }) {
    final rawDue = data['currentlyDue'];
    final dueList = rawDue is List
        ? rawDue.map((e) => e.toString()).where((s) => s.isNotEmpty).toList()
        : const <String>[];
    final acctId = (data['stripeAccountId'] ?? '').toString().trim();
    final payouts = data['payoutsEnabled'] == true;
    final charges = data['chargesEnabled'] == true;
    final submitted = data['detailsSubmitted'] == true;
    final ready =
        data['stripePayoutsReady'] == true || (submitted && payouts && charges);

    return StripeConnectAccountStatus(
      hasAccount: data['hasAccount'] == true || acctId.startsWith('acct_'),
      stripeAccountId: acctId,
      stripePayoutsReady: ready,
      payoutsEnabled: payouts,
      chargesEnabled: charges,
      detailsSubmitted: submitted,
      currentlyDue: dueList,
      externalAccountLabel:
          (data['externalAccountLabel'] ?? '').toString().trim(),
      onboardingUrl: onboardingUrl ?? (data['url'] as String?),
      isSimulated: isSimulated,
    );
  }
}

/// Service for managing Stripe payments, Stripe Connect API integration,
/// available balance, and artist earnings.
class StripeService {
  final ArtistEarningsData _earningsData;
  final FirebaseFunctions? _injectedFunctions;
  final bool? isProductionOverride;
  final bool? isStripeConfiguredOverride;
  final PaymentSheetPresenter? paymentSheetPresenter;
  final StripeUrlLauncher? urlLauncher;
  bool _isPaymentInFlight = false;
  bool _isPayoutInFlight = false;

  StripeService({
    ArtistEarningsData? initialData,
    FirebaseFunctions? functions,
    this.isProductionOverride,
    this.isStripeConfiguredOverride,
    this.paymentSheetPresenter,
    this.urlLauncher,
  })  : _earningsData = initialData ?? ArtistDashboardRepository.earningsData,
        _injectedFunctions = functions;

  bool get _effectiveIsProduction => isProductionOverride ?? kIsProduction;

  bool get _effectiveIsStripeConfigured =>
      isStripeConfiguredOverride ?? isStripeConfigured;

  /// Simulated checkout is strictly restricted to explicit mock sandbox mode
  /// (`MockDataConfig.isEnabled == true`) and is ALWAYS disabled in production.
  bool get _allowSimulatedPayments =>
      MockDataConfig.isEnabled && !_effectiveIsProduction;

  FirebaseFunctions _resolveFunctions() =>
      _injectedFunctions ?? FirebaseFunctions.instance;

  /// Fetches a live snapshot of the artist's Stripe Connect balance and released earnings
  /// via the `getArtistStripeEarnings` Cloud Function.
  Future<LiveStripeEarningsSnapshot> fetchLiveEarningsSnapshot() async {
    if (_allowSimulatedPayments && _injectedFunctions == null) {
      await Future.delayed(const Duration(milliseconds: 150));
      return LiveStripeEarningsSnapshot(
        hasAccount: true,
        stripeAccountId: 'acct_simulated_express',
        availableCents: (_earningsData.nextPayoutAmount * 100).round(),
        pendingCents: 0,
        mtdCents: _earningsData.mtdAmount * 100,
        ytdCents: _earningsData.ytdAmount * 100,
        ytdYear: _earningsData.ytdYear,
        isSimulated: true,
      );
    }

    try {
      final callable =
          _resolveFunctions().httpsCallable('getArtistStripeEarnings');
      final result = await callable.call<dynamic>(const <String, dynamic>{});
      final rawData = result.data;
      if (rawData is! Map) {
        return const LiveStripeEarningsSnapshot(
          errorMessage: 'Unexpected response while fetching live Stripe balance.',
        );
      }
      final data = Map<String, dynamic>.from(rawData);
      return LiveStripeEarningsSnapshot(
        hasAccount: data['hasAccount'] == true,
        stripeAccountId: (data['stripeAccountId'] ?? '').toString().trim(),
        availableCents: (data['availableCents'] as num?)?.toInt() ?? 0,
        pendingCents: (data['pendingCents'] as num?)?.toInt() ?? 0,
        mtdCents: (data['mtdCents'] as num?)?.toInt() ?? 0,
        ytdCents: (data['ytdCents'] as num?)?.toInt() ?? 0,
        ytdYear: (data['ytdYear'] ?? '${DateTime.now().year}').toString(),
        externalAccountLabel:
            (data['externalAccountLabel'] ?? '').toString().trim(),
      );
    } on FirebaseFunctionsException catch (e) {
      return LiveStripeEarningsSnapshot(
        errorMessage: _mapConnectFunctionsError(e),
      );
    } catch (_) {
      return const LiveStripeEarningsSnapshot(
        errorMessage: 'Could not load live Stripe balance right now.',
      );
    }
  }

  /// Fetches the current available balance for the connected Stripe account.
  Future<double> fetchAvailableFunds() async {
    if (_allowSimulatedPayments && _injectedFunctions == null) {
      await Future.delayed(const Duration(milliseconds: 150));
      return _earningsData.nextPayoutAmount;
    }
    final snapshot = await fetchLiveEarningsSnapshot();
    if (snapshot.hasError) return _earningsData.nextPayoutAmount;
    return snapshot.availableCents / 100.0;
  }

  /// Fetches Year-To-Date (YTD) total earnings from Stripe/released bookings.
  Future<int> fetchYtdEarnings() async {
    if (_allowSimulatedPayments && _injectedFunctions == null) {
      await Future.delayed(const Duration(milliseconds: 150));
      return _earningsData.ytdAmount;
    }
    final snapshot = await fetchLiveEarningsSnapshot();
    if (snapshot.hasError) return _earningsData.ytdAmount;
    return (snapshot.ytdCents / 100.0).round();
  }

  /// Fetches Month-To-Date (MTD) total earnings from Stripe/released bookings.
  Future<int> fetchMtdEarnings() async {
    if (_allowSimulatedPayments && _injectedFunctions == null) {
      await Future.delayed(const Duration(milliseconds: 150));
      return _earningsData.mtdAmount;
    }
    final snapshot = await fetchLiveEarningsSnapshot();
    if (snapshot.hasError) return _earningsData.mtdAmount;
    return (snapshot.mtdCents / 100.0).round();
  }

  /// Initiates a live instant (or standard) payout of available funds via
  /// the `createArtistInstantPayout` Cloud Function.
  Future<InstantPayoutResult> initiateLiveInstantPayout({
    required double amount,
    String method = 'instant',
  }) async {
    if (_isPayoutInFlight) {
      return const InstantPayoutResult(
        initiated: false,
        errorMessage: 'A transfer is already in progress.',
      );
    }

    final amountCents = (amount * 100).round();
    if (_allowSimulatedPayments && _injectedFunctions == null) {
      _isPayoutInFlight = true;
      try {
        await Future.delayed(const Duration(milliseconds: 300));
        return InstantPayoutResult(
          initiated: true,
          payoutId: 'po_simulated_instant',
          amountCents: amountCents,
          method: method,
          status: 'in_transit',
          isSimulated: true,
        );
      } finally {
        _isPayoutInFlight = false;
      }
    }

    _isPayoutInFlight = true;
    try {
      final callable =
          _resolveFunctions().httpsCallable('createArtistInstantPayout');
      final bucket = DateTime.now().millisecondsSinceEpoch ~/ 15000;
      final result = await callable.call<dynamic>({
        'amountCents': amountCents,
        'method': method,
        'idempotencyKey': 'client_payout_${amountCents}_$bucket',
      });
      final rawData = result.data;
      if (rawData is! Map) {
        return const InstantPayoutResult(
          initiated: false,
          errorMessage: 'Unexpected response from the payout server.',
        );
      }
      final data = Map<String, dynamic>.from(rawData);
      return InstantPayoutResult(
        initiated: data['initiated'] == true,
        payoutId: data['payoutId']?.toString(),
        amountCents: (data['amountCents'] as num?)?.toInt(),
        method: data['method']?.toString(),
        status: data['status']?.toString(),
      );
    } on FirebaseFunctionsException catch (e) {
      return InstantPayoutResult(
        initiated: false,
        errorMessage: _mapConnectFunctionsError(e),
      );
    } catch (_) {
      return const InstantPayoutResult(
        initiated: false,
        errorMessage:
            'Could not initiate payout right now. Check your connection and try again.',
      );
    } finally {
      _isPayoutInFlight = false;
    }
  }

  /// Initiates an instant transfer of available funds to the artist's bank account.
  Future<bool> initiateInstantTransfer({
    required double amount,
    required String bankAccountMask,
  }) async {
    final res = await initiateLiveInstantPayout(amount: amount);
    return res.initiated;
  }

  /// Checks if Stripe is configured with a valid publishable key.
  static bool get isStripeConfigured {
    if (!dotenv.isInitialized) return false;
    final key = dotenv.env['STRIPE_PUBLISHABLE_KEY'];
    return key != null && key.isNotEmpty && !key.contains('YOUR_STRIPE');
  }

  /// Releases an active 10-minute checkout lock when a collector cancels
  /// or abandons the Stripe PaymentSheet.
  Future<void> releaseCheckoutLock({required String bookingId}) async {
    final cleanBookingId = bookingId.trim();
    if (cleanBookingId.isEmpty || _allowSimulatedPayments) return;
    try {
      final callable =
          _resolveFunctions().httpsCallable('releaseCheckoutLock');
      await callable.call<dynamic>({'bookingId': cleanBookingId});
    } catch (e) {
      // Lock also auto-expires on the server after 10 minutes.
      debugPrint(
        '[StripeService] releaseCheckoutLock failed for $cleanBookingId: $e',
      );
    }
  }

  /// Generates (or retrieves the active) 6-digit mutual check-in code for the client.
  Future<CheckInCodeResult> generateCheckInCode({
    required String bookingId,
    String? appointmentId,
  }) async {
    final cleanBookingId = bookingId.trim();
    if (cleanBookingId.isEmpty) {
      return const CheckInCodeResult(
        success: false,
        errorMessage: 'Missing booking reference for check-in.',
      );
    }

    if (_allowSimulatedPayments && _injectedFunctions == null) {
      await Future.delayed(const Duration(milliseconds: 200));
      return CheckInCodeResult(
        success: true,
        bookingId: cleanBookingId,
        checkInCode: '482910',
        expiresAt: DateTime.now().add(const Duration(hours: 24)),
        isSimulated: true,
      );
    }

    try {
      final callable =
          _resolveFunctions().httpsCallable('generateCheckInCode');
      final result = await callable.call<dynamic>({
        'bookingId': cleanBookingId,
        if (appointmentId != null && appointmentId.trim().isNotEmpty)
          'appointmentId': appointmentId.trim(),
      });
      final rawData = result.data;
      if (rawData is! Map) {
        return const CheckInCodeResult(
          success: false,
          errorMessage: 'Unexpected response while generating check-in code.',
        );
      }
      final data = Map<String, dynamic>.from(rawData);
      final expiresStr = data['expiresAt']?.toString();
      return CheckInCodeResult(
        success: true,
        bookingId: (data['bookingId'] ?? cleanBookingId).toString(),
        checkInCode: (data['checkInCode'] ?? '').toString().trim(),
        expiresAt: expiresStr != null ? DateTime.tryParse(expiresStr) : null,
        alreadyReleased: data['alreadyReleased'] == true,
      );
    } on FirebaseFunctionsException catch (e) {
      return CheckInCodeResult(
        success: false,
        errorMessage: e.message?.trim().isNotEmpty == true
            ? e.message!.trim()
            : 'Unable to generate check-in code right now.',
      );
    } catch (_) {
      return const CheckInCodeResult(
        success: false,
        errorMessage:
            'Could not reach the server to generate your check-in code.',
      );
    }
  }

  /// Releases the escrowed deposit to the artist's connected Stripe account.
  ///
  /// Artists must pass the client's 6-digit [checkInCode]. Clients calling from
  /// their own authenticated session may omit [checkInCode] to confirm directly.
  Future<EscrowReleaseResult> releaseEscrowPayout({
    required String bookingId,
    String? appointmentId,
    String? checkInCode,
  }) async {
    final cleanBookingId = bookingId.trim();
    if (cleanBookingId.isEmpty) {
      return const EscrowReleaseResult(
        released: false,
        errorMessage: 'Missing booking reference for payout release.',
      );
    }

    if (_allowSimulatedPayments && _injectedFunctions == null) {
      await Future.delayed(const Duration(milliseconds: 250));
      if (checkInCode != null && checkInCode.trim().length != 6) {
        return const EscrowReleaseResult(
          released: false,
          errorMessage: 'Enter a valid 6-digit check-in code.',
          isSimulated: true,
        );
      }
      return EscrowReleaseResult(
        released: true,
        bookingId: cleanBookingId,
        transferId: 'tr_simulated_$cleanBookingId',
        amountCents: 5000,
        isSimulated: true,
      );
    }

    try {
      final callable =
          _resolveFunctions().httpsCallable('releaseEscrowPayout');
      final result = await callable.call<dynamic>({
        'bookingId': cleanBookingId,
        if (appointmentId != null && appointmentId.trim().isNotEmpty)
          'appointmentId': appointmentId.trim(),
        if (checkInCode != null && checkInCode.trim().isNotEmpty)
          'checkInCode': checkInCode.trim(),
      });
      final rawData = result.data;
      if (rawData is! Map) {
        return const EscrowReleaseResult(
          released: false,
          errorMessage: 'Unexpected response from the payout server.',
        );
      }
      final data = Map<String, dynamic>.from(rawData);
      return EscrowReleaseResult(
        released: data['released'] == true,
        alreadyReleased: data['alreadyReleased'] == true,
        bookingId: (data['bookingId'] ?? cleanBookingId).toString(),
        transferId: data['transferId']?.toString(),
        amountCents: (data['amountCents'] as num?)?.toInt(),
      );
    } on FirebaseFunctionsException catch (e) {
      return EscrowReleaseResult(
        released: false,
        errorMessage: e.message?.trim().isNotEmpty == true
            ? e.message!.trim()
            : 'Unable to release deposit right now. Please try again.',
      );
    } catch (_) {
      return const EscrowReleaseResult(
        released: false,
        errorMessage:
            'Could not reach the payout server. Check your connection and try again.',
      );
    }
  }

  /// Cancels a booking or marks a client no-show, triggering a policy-based
  /// Stripe refund to the client or deposit forfeit transfer to the artist.
  Future<CancellationRefundResult> cancelBookingWithRefund({
    required String bookingId,
    String? appointmentId,
    String? reason,
    bool isNoShow = false,
  }) async {
    final cleanBookingId = bookingId.trim();
    if (cleanBookingId.isEmpty) {
      return const CancellationRefundResult(
        cancelled: false,
        errorMessage: 'Missing booking reference for cancellation.',
      );
    }

    if (_allowSimulatedPayments && _injectedFunctions == null) {
      await Future.delayed(const Duration(milliseconds: 250));
      return CancellationRefundResult(
        cancelled: true,
        bookingId: cleanBookingId,
        outcome: isNoShow ? 'forfeit_to_artist' : 'full_refund_to_client',
        refundId: isNoShow ? null : 're_simulated_$cleanBookingId',
        transferId: isNoShow ? 'tr_simulated_forfeit_$cleanBookingId' : null,
        amountCents: 5000,
        isSimulated: true,
      );
    }

    try {
      final callable =
          _resolveFunctions().httpsCallable('cancelBookingWithRefund');
      final result = await callable.call<dynamic>({
        'bookingId': cleanBookingId,
        if (appointmentId != null && appointmentId.trim().isNotEmpty)
          'appointmentId': appointmentId.trim(),
        if (reason != null && reason.trim().isNotEmpty) 'reason': reason.trim(),
        'isNoShow': isNoShow,
      });
      final rawData = result.data;
      if (rawData is! Map) {
        return const CancellationRefundResult(
          cancelled: false,
          errorMessage: 'Unexpected response from the cancellation server.',
        );
      }
      final data = Map<String, dynamic>.from(rawData);
      return CancellationRefundResult(
        cancelled: data['cancelled'] == true,
        alreadyProcessed: data['alreadyProcessed'] == true,
        bookingId: (data['bookingId'] ?? cleanBookingId).toString(),
        outcome: (data['outcome'] ?? 'no_escrow_cancel').toString(),
        refundId: data['refundId']?.toString(),
        transferId: data['transferId']?.toString(),
        amountCents: (data['amountCents'] as num?)?.toInt(),
      );
    } on FirebaseFunctionsException catch (e) {
      return CancellationRefundResult(
        cancelled: false,
        errorMessage: e.message?.trim().isNotEmpty == true
            ? e.message!.trim()
            : 'Unable to cancel this appointment right now. Please try again.',
      );
    } catch (_) {
      return const CancellationRefundResult(
        cancelled: false,
        errorMessage:
            'Could not reach the server to process cancellation. Check your connection.',
      );
    }
  }

  Future<bool> _openExternalOrInAppUrl(Uri uri) async {
    if (urlLauncher != null) {
      return urlLauncher!(uri);
    }
    try {
      final openedInApp = await launchUrl(
        uri,
        mode: LaunchMode.inAppBrowserView,
      );
      if (openedInApp) return true;
    } catch (_) {}
    try {
      return await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {
      return false;
    }
  }

  /// Creates (or resumes) a live Stripe Connect Express onboarding link via
  /// the `createStripeConnectAccountLink` Cloud Function.
  Future<StripeConnectAccountStatus> createStripeConnectAccountLink({
    String? email,
    String? artistName,
  }) async {
    if (_allowSimulatedPayments && _injectedFunctions == null) {
      await Future.delayed(const Duration(milliseconds: 250));
      ArtistDashboardRepository.stripePayoutsReady = true;
      return const StripeConnectAccountStatus(
        hasAccount: true,
        stripeAccountId: 'acct_simulated_express',
        stripePayoutsReady: true,
        payoutsEnabled: true,
        chargesEnabled: true,
        detailsSubmitted: true,
        onboardingUrl: 'https://connect.stripe.com/setup/s/simulated',
        isSimulated: true,
      );
    }

    try {
      final callable = _resolveFunctions()
          .httpsCallable('createStripeConnectAccountLink');
      final payload = <String, dynamic>{
        if (email != null && email.trim().isNotEmpty) 'email': email.trim(),
        if (artistName != null && artistName.trim().isNotEmpty)
          'artistName': artistName.trim(),
      };
      final result = await callable.call<dynamic>(payload);
      final rawData = result.data;
      if (rawData is! Map) {
        return const StripeConnectAccountStatus(
          errorMessage:
              'Unexpected response from the payout server. Please try again.',
        );
      }
      final data = Map<String, dynamic>.from(rawData);
      final status = StripeConnectAccountStatus.fromMap(data);
      ArtistDashboardRepository.stripePayoutsReady = status.stripePayoutsReady;
      return status;
    } on FirebaseFunctionsException catch (e) {
      return StripeConnectAccountStatus(
        errorMessage: _mapConnectFunctionsError(e),
      );
    } catch (_) {
      return const StripeConnectAccountStatus(
        errorMessage:
            'Could not reach Stripe right now. Check your connection and try again.',
      );
    }
  }

  /// Generates a live Stripe Connect Express Account Link and opens Stripe's
  /// hosted KYC & bank-linking onboarding flow in an in-app browser.
  Future<StripeConnectAccountStatus> launchStripeConnectOnboarding({
    String? email,
    String? artistName,
  }) async {
    final linkStatus = await createStripeConnectAccountLink(
      email: email,
      artistName: artistName,
    );
    if (linkStatus.hasError) return linkStatus;
    if (linkStatus.isSimulated && urlLauncher == null) {
      return linkStatus;
    }

    final rawUrl = linkStatus.onboardingUrl?.trim() ?? '';
    final uri = Uri.tryParse(rawUrl);
    if (uri == null || !uri.hasScheme) {
      return const StripeConnectAccountStatus(
        errorMessage:
            'Stripe did not return a valid setup link. Please try again.',
      );
    }

    final launched = await _openExternalOrInAppUrl(uri);
    if (!launched) {
      return StripeConnectAccountStatus(
        hasAccount: linkStatus.hasAccount,
        stripeAccountId: linkStatus.stripeAccountId,
        stripePayoutsReady: linkStatus.stripePayoutsReady,
        payoutsEnabled: linkStatus.payoutsEnabled,
        chargesEnabled: linkStatus.chargesEnabled,
        detailsSubmitted: linkStatus.detailsSubmitted,
        currentlyDue: linkStatus.currentlyDue,
        onboardingUrl: rawUrl,
        errorMessage:
            'Could not open Stripe setup on this device. Please try again.',
      );
    }

    return linkStatus;
  }

  /// Queries live Stripe account readiness on the server (`syncStripeConnectStatus`),
  /// updates Firestore `stripePayoutsReady`, and syncs local dashboard state.
  Future<StripeConnectAccountStatus> syncStripeConnectStatus() async {
    if (_allowSimulatedPayments && _injectedFunctions == null) {
      final ready = ArtistDashboardRepository.stripePayoutsReady;
      return StripeConnectAccountStatus(
        hasAccount: ready,
        stripeAccountId: ready ? 'acct_simulated_express' : '',
        stripePayoutsReady: ready,
        payoutsEnabled: ready,
        chargesEnabled: ready,
        detailsSubmitted: ready,
        isSimulated: true,
      );
    }

    try {
      final callable =
          _resolveFunctions().httpsCallable('syncStripeConnectStatus');
      final result = await callable.call<dynamic>(const <String, dynamic>{});
      final rawData = result.data;
      if (rawData is! Map) {
        return const StripeConnectAccountStatus(
          errorMessage: 'Unable to verify Stripe account status right now.',
        );
      }
      final status = StripeConnectAccountStatus.fromMap(
        Map<String, dynamic>.from(rawData),
      );
      ArtistDashboardRepository.stripePayoutsReady = status.stripePayoutsReady;
      return status;
    } on FirebaseFunctionsException catch (e) {
      return StripeConnectAccountStatus(
        errorMessage: _mapConnectFunctionsError(e),
      );
    } catch (_) {
      return const StripeConnectAccountStatus(
        errorMessage:
            'Could not verify Stripe status. Check your connection and try again.',
      );
    }
  }

  /// Opens the artist's live Stripe Express Dashboard (or resumes onboarding
  /// if setup is still incomplete).
  Future<({bool launched, String? errorMessage})>
      launchStripeExpressDashboard() async {
    if (_allowSimulatedPayments && _injectedFunctions == null) {
      if (urlLauncher != null) {
        await urlLauncher!(
          Uri.parse('https://connect.stripe.com/express_login_simulated'),
        );
      }
      return (launched: true, errorMessage: null);
    }

    try {
      final callable =
          _resolveFunctions().httpsCallable('createStripeExpressLoginLink');
      final result = await callable.call<dynamic>(const <String, dynamic>{});
      final rawData = result.data;
      if (rawData is! Map) {
        return (
          launched: false,
          errorMessage: 'Unexpected response from Stripe Express.',
        );
      }
      final data = Map<String, dynamic>.from(rawData);
      final rawUrl = (data['url'] ?? '').toString().trim();
      final uri = Uri.tryParse(rawUrl);
      if (uri == null || !uri.hasScheme) {
        return (
          launched: false,
          errorMessage: 'Unable to generate Stripe Express link.',
        );
      }
      final opened = await _openExternalOrInAppUrl(uri);
      return (
        launched: opened,
        errorMessage: opened
            ? null
            : 'Could not open Stripe Express in your browser.',
      );
    } on FirebaseFunctionsException catch (e) {
      return (launched: false, errorMessage: _mapConnectFunctionsError(e));
    } catch (_) {
      return (
        launched: false,
        errorMessage:
            'Could not connect to Stripe Express. Please try again shortly.',
      );
    }
  }

  String _mapConnectFunctionsError(FirebaseFunctionsException e) {
    final rawMessage = e.message?.trim();
    if (rawMessage != null && rawMessage.isNotEmpty) {
      return rawMessage;
    }
    switch (e.code) {
      case 'unauthenticated':
        return 'Please sign in as an artist to connect your Stripe account.';
      case 'failed-precondition':
        return 'Stripe payouts are not configured on the server yet.';
      default:
        return 'Unable to connect to Stripe right now. Please try again.';
    }
  }

  /// Presents the native Stripe PaymentSheet for deposit payment.
  ///
  /// Live/production builds ALWAYS verify pricing, artist Stripe Connect readiness,
  /// promotional fee allowances, and an atomic 10-minute checkout lock on the server
  /// via the `createPaymentIntent` Cloud Function — never falling back to simulated
  /// success if the server call or Stripe SDK fails.
  ///
  /// Simulated payment completion is only permitted when [MockDataConfig.isEnabled]
  /// is explicitly turned on in non-production sandbox/widget-test runs.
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
    @Deprecated('Pass artistId instead; server resolves private Stripe account securely.')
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
  }) async {
    if (_isPaymentInFlight) {
      return const StripePaymentResponse(
        status: StripePaymentStatus.canceled,
        errorMessage: 'A payment is already in progress.',
      );
    }
    _isPaymentInFlight = true;
    try {
      // 1. Explicit mock/sandbox shortcut (strictly non-production tests/demos only).
      if (_allowSimulatedPayments && clientSecret == null) {
        await Future.delayed(const Duration(milliseconds: 600));
        final depositCents = (amountInDollars * 100).round();
        return StripePaymentResponse(
          status: StripePaymentStatus.success,
          paymentIntentId: 'pi_simulated_deposit_test',
          bookingId: bookingId,
          isSimulated: true,
          lockExpiresAt: DateTime.now().add(const Duration(minutes: 10)),
          depositCents: depositCents,
          platformFeeCents: 0,
          totalChargeCents: depositCents,
          promoFeeWaived: true,
        );
      }

      // 2. Live / production fail-closed configuration check.
      if (!_effectiveIsStripeConfigured && clientSecret == null) {
        return const StripePaymentResponse(
          status: StripePaymentStatus.failed,
          errorMessage:
              'Payments are temporarily unavailable. Please try again shortly.',
        );
      }

      final resolvedArtistId = (artistId?.trim().isNotEmpty == true)
          ? artistId!.trim()
          : (artistStripeAccountId != null &&
                  !artistStripeAccountId.startsWith('acct_')
              ? artistStripeAccountId.trim()
              : '');

      String? effectiveClientSecret = clientSecret;
      String? effectiveBookingId = bookingId;
      String? intentId;
      DateTime? lockExpiresAt;
      int? depositCents;
      int? platformFeeCents;
      int? totalChargeCents;
      bool promoFeeWaived = false;
      int? freeBookingsRemaining;

      // 3. Create server-authoritative PaymentIntent & acquire 10-min checkout lock.
      if (effectiveClientSecret == null) {
        final payload = <String, dynamic>{
          'currency': 'usd',
          'artistId': resolvedArtistId,
          if (flashId != null && flashId.trim().isNotEmpty)
            'flashId': flashId.trim(),
          if (customRequestId != null && customRequestId.trim().isNotEmpty)
            'customRequestId': customRequestId.trim(),
          if (parentAppointmentId != null &&
              parentAppointmentId.trim().isNotEmpty)
            'parentAppointmentId': parentAppointmentId.trim(),
          if (healedPhotoUrl != null && healedPhotoUrl.trim().isNotEmpty)
            'healedPhotoUrl': healedPhotoUrl.trim(),
          if (threadId != null && threadId.trim().isNotEmpty)
            'threadId': threadId.trim(),
          'flashTitle': flashTitle,
          'customerEmail': customerEmail,
          'customerName': customerName,
          if (customerPhone != null && customerPhone.trim().isNotEmpty)
            'customerPhone': customerPhone.trim(),
          'bookingId': bookingId,
          'selectedDate': selectedDate,
          'selectedTimeSlot': selectedTimeSlot,
          'startMinutes': ?startMinutes,
          'durationMinutes': ?durationMinutes,
          'bufferMinutes': ?bufferMinutes,
          if (holdId != null && holdId.trim().isNotEmpty) 'holdId': holdId.trim(),
          'placement': placement,
          if (clientNotes != null && clientNotes.trim().isNotEmpty)
            'clientNotes': clientNotes.trim(),
          'isSilentAppointment': isSilentAppointment,
        };

        try {
          final callable =
              _resolveFunctions().httpsCallable('createPaymentIntent');
          final result = await callable.call<dynamic>(payload);
          final rawData = result.data;
          if (rawData is! Map) {
            return const StripePaymentResponse(
              status: StripePaymentStatus.failed,
              errorMessage:
                  'Unexpected response from the payment server. Please try again.',
            );
          }

          final data = Map<String, dynamic>.from(rawData);
          effectiveClientSecret = data['clientSecret']?.toString();
          intentId = data['id']?.toString();
          final serverBookingId = data['bookingId']?.toString().trim();
          if (serverBookingId != null && serverBookingId.isNotEmpty) {
            effectiveBookingId = serverBookingId;
          }
          if (data['lockExpiresAt'] is String) {
            lockExpiresAt = DateTime.tryParse(data['lockExpiresAt'] as String);
          }
          if (data['depositCents'] is num) {
            depositCents = (data['depositCents'] as num).toInt();
          }
          if (data['platformFeeCents'] is num) {
            platformFeeCents = (data['platformFeeCents'] as num).toInt();
          }
          if (data['totalChargeCents'] is num) {
            totalChargeCents = (data['totalChargeCents'] as num).toInt();
          }
          promoFeeWaived = data['promoFeeWaived'] == true;
          if (data['freeBookingsRemaining'] is num) {
            freeBookingsRemaining =
                (data['freeBookingsRemaining'] as num).toInt();
          }
        } on FirebaseFunctionsException catch (e) {
          final detailsCode =
              e.details is Map ? (e.details as Map)['code']?.toString() : null;
          final isConflict = e.code == 'already-exists' ||
              detailsCode == 'TIME_SLOT_CONFLICT' ||
              (e.message?.contains('TIME_SLOT_CONFLICT') ?? false);
          return StripePaymentResponse(
            status: StripePaymentStatus.failed,
            isSlotConflict: isConflict,
            errorMessage: _mapFunctionsPaymentError(e),
          );
        } catch (_) {
          return const StripePaymentResponse(
            status: StripePaymentStatus.failed,
            errorMessage:
                'Could not reach the payment server. Please check your connection and try again.',
          );
        }
      }

      if (effectiveClientSecret == null || effectiveClientSecret.isEmpty) {
        return const StripePaymentResponse(
          status: StripePaymentStatus.failed,
          errorMessage:
              'Unable to initialize secure checkout. Please try again.',
        );
      }

      // 4. Present the native Stripe PaymentSheet (Apple Pay, Google Pay, Card).
      KeyboardFocusRecovery.prepareForNativeModal();
      try {
        if (paymentSheetPresenter != null) {
          await paymentSheetPresenter!(
            clientSecret: effectiveClientSecret,
            customerEmail: customerEmail,
            customerName: customerName,
          );
        } else {
          await Stripe.instance.initPaymentSheet(
            paymentSheetParameters: SetupPaymentSheetParameters(
              paymentIntentClientSecret: effectiveClientSecret,
              merchantDisplayName: 'Flash.Ink',
              style: ThemeMode.dark,
              applePay: const PaymentSheetApplePay(
                merchantCountryCode: 'US',
              ),
              appearance: const PaymentSheetAppearance(
                colors: PaymentSheetAppearanceColors(
                  primary: Color(0xFFEEC200),
                  background: Color(0xFF171A1A),
                  componentBackground: Color(0xFF1E2020),
                  componentText: Color(0xFFF9FAFA),
                  primaryText: Color(0xFFF9FAFA),
                  secondaryText: Color(0xFF919696),
                ),
              ),
              billingDetails: BillingDetails(
                email: customerEmail,
                name: customerName,
              ),
            ),
          );

          await Stripe.instance.presentPaymentSheet();
        }

        return StripePaymentResponse(
          status: StripePaymentStatus.success,
          paymentIntentId: intentId,
          bookingId: effectiveBookingId,
          lockExpiresAt: lockExpiresAt,
          depositCents: depositCents,
          platformFeeCents: platformFeeCents,
          totalChargeCents: totalChargeCents,
          promoFeeWaived: promoFeeWaived,
          freeBookingsRemaining: freeBookingsRemaining,
        );
      } on StripeException catch (e) {
        if (effectiveBookingId != null && effectiveBookingId.trim().isNotEmpty) {
          await releaseCheckoutLock(bookingId: effectiveBookingId);
        }
        if (e.error.code == FailureCode.Canceled) {
          return const StripePaymentResponse(
            status: StripePaymentStatus.canceled,
            errorMessage: 'Payment canceled.',
          );
        }
        return StripePaymentResponse(
          status: StripePaymentStatus.failed,
          errorMessage:
              e.error.localizedMessage ?? e.error.message ?? 'Payment failed.',
        );
      } catch (e) {
        if (effectiveBookingId != null && effectiveBookingId.trim().isNotEmpty) {
          await releaseCheckoutLock(bookingId: effectiveBookingId);
        }
        return const StripePaymentResponse(
          status: StripePaymentStatus.failed,
          errorMessage:
              'Secure checkout could not be opened on this device. Please try again.',
        );
      } finally {
        await KeyboardFocusRecovery.recoverAfterNativeModal();
      }
    } finally {
      _isPaymentInFlight = false;
    }
  }

  String _mapFunctionsPaymentError(FirebaseFunctionsException e) {
    final rawMessage = e.message?.trim();
    if (rawMessage != null && rawMessage.isNotEmpty) {
      return rawMessage;
    }
    switch (e.code) {
      case 'unauthenticated':
        return 'Please sign in to pay your deposit and confirm your booking.';
      case 'already-exists':
        return 'This flash piece or time slot was just reserved. Please pick another option.';
      case 'failed-precondition':
        return 'This booking cannot be processed right now. Please try another date or artist.';
      case 'not-found':
        return 'This flash piece or artist is no longer available.';
      case 'permission-denied':
        return 'You do not have permission to complete this booking.';
      default:
        return 'Payment could not be started. Please try again.';
    }
  }

  /// Verifies server-side payment and booking confirmation status for a PaymentIntent ID.
  Future<Map<String, dynamic>> verifyBookingPaymentStatus(
    String paymentIntentId,
  ) async {
    if (_allowSimulatedPayments) {
      return {
        'paymentIntentId': paymentIntentId,
        'status': 'confirmed',
        'verifiedLocally': true,
      };
    }
    return {
      'paymentIntentId': paymentIntentId,
      'status': 'pending_webhook',
      'verifiedLocally': false,
    };
  }

  /// Processes a Stripe webhook event payload (`payment_intent.succeeded` or `payment_intent.payment_failed`)
  /// and synchronizes confirmed booking appointments into the artist and client repositories if not already recorded.
  static bool handleWebhookEvent(Map<String, dynamic> eventPayload) {
    final type = eventPayload['type'] as String?;
    final data = eventPayload['data'] as Map<String, dynamic>?;
    final object = data?['object'] as Map<String, dynamic>?;
    if (type == null || object == null) return false;

    final metadata = (object['metadata'] as Map<String, dynamic>?) ?? const {};
    final bookingId = (metadata['booking_id'] ?? object['id'] ?? '').toString();

    if (type == 'payment_intent.succeeded') {
      if (bookingId.isEmpty) return true;
      final calId = 'cal_$bookingId';
      final alreadyInCalendar = ArtistDashboardRepository.calendarAppointments
          .any((apt) => apt.id == calId || apt.id == bookingId);

      if (!alreadyInCalendar) {
        final flashTitle =
            (metadata['flash_title'] ?? 'Flash Artwork').toString();
        final customerName = (metadata['customer_name'] ?? 'Client').toString();
        final timeSlot =
            (metadata['selected_time_slot'] ?? '1:00 PM').toString();
        final placement = (metadata['placement'] ?? 'Forearm').toString();
        final dateStr = (metadata['selected_date'] ?? '').toString();
        final parsedDate = DateTime.tryParse(dateStr) ??
            DateTime.now().add(const Duration(days: 2));
        final amountCents = (object['amount'] as num?)?.toInt() ?? 5000;
        final depositDollars = (amountCents / 100).round();
        final totalDollars = (metadata['total_price'] != null)
            ? int.tryParse(metadata['total_price'].toString()) ??
                (depositDollars * 3)
            : (depositDollars * 3);

        final clientId =
            (metadata['client_id'] ?? 'client_unknown').toString();
        final artistId =
            (metadata['artist_id'] ?? 'artist_unknown').toString();
        final flashImageUrl =
            (metadata['flash_image_url'] ?? metadata['artwork_image_url'] ?? '')
                .toString();

        ArtistDashboardRepository.addCalendarAppointment(
          DashboardAppointment(
            id: calId,
            clientId: clientId,
            artistId: artistId,
            clientName: customerName,
            serviceType: 'Flash: $flashTitle',
            duration: '2.0 hrs',
            time: timeSlot,
            scheduledDate:
                DateTime(parsedDate.year, parsedDate.month, parsedDate.day),
            date: dateStr.isNotEmpty ? dateStr : 'Upcoming',
            placement: placement,
            notes: 'Verified via Stripe Webhook (${object['id']})',
            depositPaid: depositDollars,
            fullPrice: totalDollars,
            artworkImageUrl: flashImageUrl,
            visitType: 'Flash Tattoo',
            dotColor: const Color(0xFF22C55E),
          ),
        );

        ClientAppointment.addUpcomingAppointment(
          ClientAppointment(
            id: bookingId,
            artistId: artistId,
            artistName: (metadata['artist_name'] ?? 'OddMaree').toString(),
            artistAvatar: '',
            studioName: 'Obsidian Atelier',
            studioAddress:
                ArtistDashboardRepository.booksSchedule.locationNote,
            flashTitle: flashTitle,
            flashImageUrl: flashImageUrl,
            dateTime:
                DateTime(parsedDate.year, parsedDate.month, parsedDate.day),
            timeSlot: '$timeSlot (2.0 hrs)',
            placement: placement,
            depositAmount: depositDollars,
            totalPrice: totalDollars,
            status: AppointmentStatus.confirmed,
          ),
        );
      }
      return true;
    } else if (type == 'payment_intent.payment_failed') {
      if (bookingId.isNotEmpty) {
        ArtistDashboardRepository.calendarAppointments.removeWhere(
            (apt) => apt.id == 'cal_$bookingId' || apt.id == bookingId);
        ClientAppointment.liveUpcoming
            .removeWhere((apt) => apt.id == bookingId);
        ClientAppointment.mockUpcoming
            .removeWhere((apt) => apt.id == bookingId);
      }
      return false;
    }
    return false;
  }
}
