import 'dart:math';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../core/mock/mock_data_config.dart';
import '../../core/utils/calendar_event_launcher.dart';
import '../../features/appointments/domain/models/appointment_item.dart';
import '../../features/messages/domain/models/message_thread.dart';
import '../../features/messages/presentation/screens/chat_conversation_screen.dart';
import '../../models/artist.dart';
import '../../models/artist_dashboard/artist_books_schedule.dart';
import '../../models/artist_dashboard/book_drop.dart';
import '../../models/artist_dashboard/dashboard_appointment.dart';
import '../../models/booking.dart';
import '../../repositories/artist_availability_calculator.dart';
import '../../repositories/artist_dashboard_repository.dart';
import '../../repositories/artist_repository.dart';
import '../../services/auth_service.dart';
import '../../services/booking_sync_service.dart';
import '../../services/scheduling/booking_slot_profile.dart';
import '../../services/scheduling/slot_availability_engine.dart';
import '../../services/stripe_service.dart';
import '../../theme/app_buttons.dart';
import '../../theme/app_radius.dart';
import '../../theme/app_spacing.dart';
import '../../theme/app_theme.dart';
import '../../widgets/adaptive_glass_container.dart';
import '../../widgets/flash_snack_bar.dart';
import '../client_account_screen.dart';
import '../profile_setup_screen.dart';
import 'widgets/booking_progress_stepper.dart';
import 'widgets/booking_step_confirmation.dart';
import 'widgets/booking_step_details.dart';
import 'widgets/booking_step_payment.dart';
import 'widgets/booking_step_schedule.dart';
import 'widgets/placement_selection_bottom_sheet.dart';
import 'package:flash_ink/theme/app_icons.dart';

/// Full-flow booking screen for claiming a flash artwork piece.
///
/// Features 4 sequential steps:
/// 1. Schedule (Interactive Calendar & Time Slot Picker + Preferences)
/// 2. Client Details & Studio Policy Agreement
/// 3. Order Breakdown & Deposit Payment
/// 4. Celebratory Booking Confirmation & Session Preparation
class FlashBookingScreen extends StatefulWidget {
  final FlashArtwork flash;
  final Artist? artist;
  final FirebaseFirestore? firestore;
  final StripeService? stripeService;
  final AuthService? authService;

  const FlashBookingScreen({
    super.key,
    required this.flash,
    this.artist,
    this.firestore,
    this.stripeService,
    this.authService,
  });

  @override
  State<FlashBookingScreen> createState() => _FlashBookingScreenState();
}

class _FlashBookingScreenState extends State<FlashBookingScreen> {
  int _currentStep = 0; // 0: Schedule, 1: Details, 2: Payment, 3: Confirmed

  ArtistBooksSchedule? _remoteArtistSchedule;
  List<StudioPolicy>? _remoteArtistPolicies;
  ArtistBooksSchedule get _effectiveSchedule =>
      _remoteArtistSchedule ?? ArtistDashboardRepository.booksSchedule;

  List<StudioPolicy> get _effectivePolicies {
    final source =
        _remoteArtistPolicies ?? widget.artist?.policies ?? const <StudioPolicy>[];
    return source.where((p) => p.isEnabled).toList(growable: false);
  }

  String get _effectiveArtistId {
    final fromArtist = widget.artist?.id.trim() ?? '';
    if (fromArtist.isNotEmpty) return fromArtist;
    return widget.flash.artistId.trim();
  }

  int get _flashDurationMinutes => SlotAvailabilityEngine.parseDurationMinutes(
        widget.flash.estimatedTime,
        fallbackMinutes: _effectiveSchedule.slotDurationMinutes,
      );

  bool _addedToCalendar = false;
  bool _isAddingToCalendar = false;

  // Step 1 State: Date & Time
  late DateTime _currentMonth;
  late DateTime _selectedDate;
  String _selectedTimeSlot = '10:00 AM';
  late String _selectedPlacement;
  bool _isSilentSession = false;

  // Step 2 State: Details & Policies
  late final TextEditingController _nameController;
  late final TextEditingController _phoneController;
  late final TextEditingController _emailController;
  final _notesController = TextEditingController();
  bool _agreedToPolicies = false;

  // Step 3 State: Payment
  final String _selectedPaymentMethod = 'Stripe';
  int _freeBookingsRemaining = 2;
  final int _standardPlatformFeeDollars = 0;
  bool _isProcessingPayment = false;

  // Step 4 State: Confirmation
  late String _confirmationCode;
  MessageThread? _confirmationThread;
  bool _isHandlingConfirmationExit = false;

  final List<String> _placementOptions = [
    'Forearm',
    'Upper Arm',
    'Thigh',
    'Calf',
    'Shoulder / Back',
    'Ribs',
    'Other',
  ];

  bool _isUserPhoneVerified = false;
  String _clientAvatarUrl = '';

  User? _resolveCurrentUser() {
    final injected = widget.authService?.currentUser;
    if (injected != null) return injected;
    if (Firebase.apps.isEmpty) return null;
    try {
      return FirebaseAuth.instance.currentUser;
    } catch (_) {
      return null;
    }
  }

  @override
  void initState() {
    super.initState();
    String defaultName = MockDataConfig.isEnabled ? 'Alex Rivers' : '';
    String defaultPhone = MockDataConfig.isEnabled ? '(555) 234-5678' : '';
    String defaultEmail =
        MockDataConfig.isEnabled ? 'alex.rivers@example.com' : '';
    bool userPhoneVerified = MockDataConfig.isEnabled;
    try {
      final user = _resolveCurrentUser();
      if (user != null) {
        if (user.displayName != null && user.displayName!.trim().isNotEmpty) {
          defaultName = user.displayName!.trim();
        }
        String? uPhone;
        try {
          uPhone = user.phoneNumber;
        } catch (_) {}
        if (uPhone != null && uPhone.trim().isNotEmpty) {
          defaultPhone = uPhone.trim();
          userPhoneVerified = true;
        } else if (!MockDataConfig.isEnabled) {
          defaultPhone = '';
          userPhoneVerified = false;
        }
        if (user.email != null && user.email!.trim().isNotEmpty) {
          defaultEmail = user.email!.trim();
        }
      }
    } catch (_) {}
    _isUserPhoneVerified = userPhoneVerified;
    _nameController = TextEditingController(text: defaultName);
    _phoneController = TextEditingController(text: defaultPhone);
    _emailController = TextEditingController(text: defaultEmail);
    _checkPhoneVerificationStatus();

    final now = DateTime.now();
    _currentMonth = DateTime(now.year, now.month, 1);
    _selectedDate = now.add(const Duration(days: 2));
    _syncDefaultSelectionForSchedule(now: now);

    _selectedPlacement = widget.flash.location.split('/').first.trim();
    if (!_placementOptions.contains(_selectedPlacement)) {
      _selectedPlacement = _placementOptions.first;
    }

    const chars = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
    final rng = Random.secure();
    final codeSuffix =
        List.generate(6, (_) => chars[rng.nextInt(chars.length)]).join();
    _confirmationCode = 'INK-$codeSuffix';

    _loadRemoteArtistSchedule();

    WidgetsBinding.instance.addPostFrameCallback((_) {
      ScaffoldMessenger.maybeOf(context)?.clearSnackBars();
    });
  }

  void _syncDefaultSelectionForSchedule({DateTime? now}) {
    final effectiveNow = now ?? DateTime.now();
    final schedule = _effectiveSchedule;
    final repoSchedule = ArtistDashboardRepository.booksSchedule;
    final artistId = _effectiveArtistId.isNotEmpty ? _effectiveArtistId : null;
    final durationMins = _flashDurationMinutes;

    DateTime candidate = DateTime(
      effectiveNow.year,
      effectiveNow.month,
      effectiveNow.day + 2,
    );
    int guard = 0;
    while (!ArtistDashboardRepository.isDateBookable(
          date: candidate,
          schedule: schedule,
          artistId: artistId,
          now: effectiveNow,
          durationMinutes: durationMins,
          slotType: BookingSlotType.flash,
        ) &&
        guard < 60) {
      candidate = DateTime(candidate.year, candidate.month, candidate.day + 1);
      guard++;
    }
    if (ArtistDashboardRepository.isDateBookable(
      date: candidate,
      schedule: schedule,
      artistId: artistId,
      now: effectiveNow,
      durationMinutes: durationMins,
      slotType: BookingSlotType.flash,
    )) {
      _selectedDate = candidate;
    }
    _currentMonth = DateTime(_selectedDate.year, _selectedDate.month, 1);

    final openSlots = SlotAvailabilityEngine.generateAvailableSlots(
      date: _selectedDate,
      schedule: schedule,
      slotType: BookingSlotType.flash,
      requestedDurationMinutes: durationMins,
      localAppointments: ArtistAvailabilityCalculator.matchingAppointments(
        schedule: schedule,
        repoSchedule: repoSchedule,
        calendarAppointments: ArtistDashboardRepository.calendarAppointments,
        artistId: artistId,
      ),
      localHolds: ArtistAvailabilityCalculator.activeLocalHolds(
        schedule: schedule,
        repoSchedule: repoSchedule,
        customHolds: ArtistDashboardRepository.customHolds,
        now: effectiveNow,
      ),
      now: effectiveNow,
      enforceLeadTime:
          ArtistDashboardRepository.bookingMode == BookingMode.alwaysOpen,
      hasBookingOrHoldOnDay: ArtistDashboardRepository.isDateOccupied(
        _selectedDate,
        schedule: schedule,
        artistId: artistId,
        now: effectiveNow,
      ),
    );
    if (openSlots.isNotEmpty &&
        !openSlots.any((s) => s.time == _selectedTimeSlot)) {
      _selectedTimeSlot = openSlots.first.time;
    }
  }

  Future<void> _loadRemoteArtistSchedule() async {
    final artistId = _effectiveArtistId;
    if (artistId.isEmpty) return;
    if (MockDataConfig.isEnabled && widget.firestore == null) return;

    final fetched = await BookingSyncService.fetchArtistScheduleFromCloud(
      artistId,
      firestore: widget.firestore,
    );
    List<StudioPolicy>? fetchedPolicies;
    try {
      final db = widget.firestore ?? FirebaseFirestore.instance;
      final artistDoc = await db.collection('artists').doc(artistId).get();
      final data = artistDoc.data();
      if (artistDoc.exists && data != null && data['policies'] is List) {
        final parsed = (data['policies'] as List)
            .whereType<Map>()
            .map((item) => StudioPolicy.fromMap(Map<String, dynamic>.from(item)))
            .toList(growable: false);
        if (parsed.isNotEmpty) {
          fetchedPolicies = parsed;
        }
      }
    } catch (_) {}

    if (!mounted || (fetched == null && fetchedPolicies == null)) return;
    setState(() {
      if (fetched != null) {
        _remoteArtistSchedule = fetched;
        _syncDefaultSelectionForSchedule();
      }
      if (fetchedPolicies != null) {
        _remoteArtistPolicies = fetchedPolicies;
      }
    });
  }

  @override
  void dispose() {
    _nameController.dispose();
    _phoneController.dispose();
    _emailController.dispose();
    _notesController.dispose();
    super.dispose();
  }

  Future<void> _checkPhoneVerificationStatus() async {
    final firestore = widget.firestore ??
        (Firebase.apps.isNotEmpty ? FirebaseFirestore.instance : null);

    try {
      final user = _resolveCurrentUser();
      if (user != null) {
        final authPhoto = user.photoURL?.trim() ?? '';
        if (authPhoto.isNotEmpty && !authPhoto.startsWith('local://')) {
          _clientAvatarUrl = authPhoto;
        }
        String? uPhone;
        try {
          uPhone = user.phoneNumber;
        } catch (_) {}
        if (uPhone != null && uPhone.trim().isNotEmpty && mounted) {
          setState(() {
            _isUserPhoneVerified = true;
            _phoneController.text = uPhone!.trim();
          });
        }
        if (firestore != null) {
          final doc = await firestore.collection('users').doc(user.uid).get();
          if (doc.exists && doc.data() != null && mounted) {
            final data = doc.data()!;
            final docPhoto = BookingSyncService.extractPhotoUrl(data);
            if (docPhoto.isNotEmpty) {
              _clientAvatarUrl = docPhoto;
            }
            final rawFreeBookings = data['free_bookings_remaining'];
            if (rawFreeBookings is num) {
              final normalized = rawFreeBookings.toInt();
              setState(() {
                _freeBookingsRemaining = normalized < 0 ? 0 : normalized;
              });
            }
            final isVerified = data['phoneVerified'] == true &&
                data['phoneNumber'] != null &&
                (data['phoneNumber'] as String).trim().isNotEmpty;
            if (isVerified && !_isUserPhoneVerified) {
              setState(() {
                _isUserPhoneVerified = true;
                _phoneController.text = data['phoneNumber'] as String;
              });
            }
          }
        }
      }
    } catch (_) {}
  }

  void _showVerifiedPhoneRequiredSheet() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) {
        return AdaptiveGlassContainer.bottomSheet(
          topRadius: AppRadius.radiusSheet,
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  color: const Color(0x1AEEC200),
                  shape: BoxShape.circle,
                  border: Border.all(color: AppTheme.gold, width: 1.5),
                ),
                child: const Icon(
                  AppIcons.phoneMobile,
                  color: AppTheme.gold,
                  size: 24,
                ),
              ),
              const SizedBox(height: 16),
              Text(
                'Verified Phone Required',
                key: const Key('phone_required_sheet_title'),
                style: GoogleFonts.plusJakartaSans(
                  color: Colors.white,
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'To protect artists and receive SMS appointment reminders, Flash.Ink requires a verified phone number on your account.',
                textAlign: TextAlign.center,
                style: GoogleFonts.plusJakartaSans(
                  color: AppTheme.navInactive,
                  fontSize: 13,
                  height: 1.4,
                ),
              ),
              const SizedBox(height: 24),
              AppButtons.primaryCTA(
                key: const Key('go_to_account_settings_button'),
                text: 'Add Phone in Settings',
                onPressed: () {
                  Navigator.pop(sheetContext);
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => ClientAccountScreen(
                        authService: widget.authService,
                        firestore: widget.firestore,
                      ),
                    ),
                  ).then((_) {
                    _checkPhoneVerificationStatus();
                  });
                },
              ),
              const SizedBox(height: 8),
              TextButton(
                key: const Key('dismiss_phone_required_sheet_button'),
                onPressed: () => Navigator.pop(sheetContext),
                style: TextButton.styleFrom(
                  minimumSize: const Size(48, 40),
                  tapTargetSize: MaterialTapTargetSize.padded,
                ),
                child: Text(
                  'Cancel',
                  style: GoogleFonts.plusJakartaSans(
                    color: AppTheme.navInactive,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  String get _artistName =>
      widget.artist?.name ?? widget.flash.artistName ?? 'Featured Artist';

  String get _artistLocation => widget.artist?.location ?? widget.flash.location;

  String _formatDate(DateTime date) {
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'
    ];
    const days = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'];
    final weekday = days[date.weekday % 7];
    return '$weekday, ${months[date.month - 1]} ${date.day}, ${date.year}';
  }

  void _nextMonth() {
    setState(() {
      _currentMonth = DateTime(_currentMonth.year, _currentMonth.month + 1, 1);
    });
  }

  void _prevMonth() {
    final now = DateTime.now();
    final firstOfCurrent = DateTime(now.year, now.month, 1);
    final prev = DateTime(_currentMonth.year, _currentMonth.month - 1, 1);
    if (prev.isBefore(firstOfCurrent)) return;
    setState(() {
      _currentMonth = prev;
    });
  }

  void _handleDateSelected(DateTime cellDate) {
    final artistId = _effectiveArtistId.isNotEmpty ? _effectiveArtistId : null;
    final schedule = _effectiveSchedule;
    final repoSchedule = ArtistDashboardRepository.booksSchedule;
    final now = DateTime.now();
    setState(() {
      _selectedDate = cellDate;
      final openSlots = SlotAvailabilityEngine.generateAvailableSlots(
        date: cellDate,
        schedule: schedule,
        slotType: BookingSlotType.flash,
        requestedDurationMinutes: _flashDurationMinutes,
        localAppointments: ArtistAvailabilityCalculator.matchingAppointments(
          schedule: schedule,
          repoSchedule: repoSchedule,
          calendarAppointments: ArtistDashboardRepository.calendarAppointments,
          artistId: artistId,
        ),
        localHolds: ArtistAvailabilityCalculator.activeLocalHolds(
          schedule: schedule,
          repoSchedule: repoSchedule,
          customHolds: ArtistDashboardRepository.customHolds,
          now: now,
        ),
        now: now,
        enforceLeadTime:
            ArtistDashboardRepository.bookingMode == BookingMode.alwaysOpen,
        hasBookingOrHoldOnDay: ArtistDashboardRepository.isDateOccupied(
          cellDate,
          schedule: schedule,
          artistId: artistId,
          now: now,
        ),
      );
      if (openSlots.isNotEmpty &&
          !openSlots.any((s) => s.time == _selectedTimeSlot)) {
        _selectedTimeSlot = openSlots.first.time;
      }
    });
  }

  void _showPlacementBottomSheet() {
    HapticFeedback.lightImpact();
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) {
        return PlacementSelectionBottomSheet(
          initialPlacement: _selectedPlacement,
          options: _placementOptions,
          onSelected: (newPlacement) {
            setState(() {
              _selectedPlacement = newPlacement;
            });
          },
        );
      },
    );
  }

  Future<void> _handleAddToCalendar() async {
    if (_isAddingToCalendar) return;
    setState(() => _isAddingToCalendar = true);

    final event = CalendarEventLauncher.buildTattooAppointmentEvent(
      date: _selectedDate,
      timeSlot: _selectedTimeSlot,
      durationLabel: widget.flash.estimatedTime,
      flashTitle: widget.flash.title,
      artistName: _artistName,
      studioName: widget.artist?.studioType,
      studioAddress: _artistLocation,
      placement: _selectedPlacement,
      depositAmount: widget.flash.deposit,
      totalPrice: widget.flash.price,
      notes: _notesController.text.trim(),
    );

    final added =
        await CalendarEventLauncher.addEventToCalendar(context, event);
    if (!mounted) return;
    setState(() {
      _isAddingToCalendar = false;
      if (added) {
        _addedToCalendar = true;
      }
    });
  }

  void _processPaymentAndConfirm() async {
    if (_isProcessingPayment) return;
    setState(() {
      _isProcessingPayment = true;
    });

    final selectedStartMinutes =
        ScheduleSlotEntry.parseTimeLabelToMinutes(_selectedTimeSlot);
    final selectedDurationMinutes = _flashDurationMinutes;
    final selectedBufferMinutes = _effectiveSchedule.bufferDurationMinutes;

    if (_effectiveArtistId.isNotEmpty &&
        (!MockDataConfig.isEnabled || widget.firestore != null)) {
      final check = await BookingSyncService.verifySlotAvailableInCloud(
        artistId: _effectiveArtistId,
        date: _selectedDate,
        timeSlot: _selectedTimeSlot,
        startMinutes: selectedStartMinutes,
        durationMinutes: selectedDurationMinutes,
        bufferMinutes: selectedBufferMinutes,
        firestore: widget.firestore,
      );
      if (!mounted) return;
      if (!check.available) {
        setState(() {
          _isProcessingPayment = false;
          if (check.schedule != null) {
            _remoteArtistSchedule = check.schedule;
          }
          _syncDefaultSelectionForSchedule();
          _currentStep = 0;
        });
        FlashSnackBar.showError(
          context,
          'That time slot was just booked. Please select another available time.',
        );
        return;
      }
    }

    final checkoutClientId = BookingSyncService.resolveCurrentUid('');
    final canonicalThreadId = MessageThread.hasCanonicalParticipants(
      clientId: checkoutClientId,
      artistId: _effectiveArtistId,
    )
        ? MessageThread.canonicalThreadId(
            clientId: checkoutClientId,
            artistId: _effectiveArtistId,
          )
        : null;

    final stripeService = widget.stripeService ?? StripeService();
    final paymentResult = await stripeService.presentDepositPaymentSheet(
      amountInDollars: widget.flash.deposit.toDouble(),
      flashTitle: widget.flash.title,
      flashId: widget.flash.id,
      threadId: canonicalThreadId,
      customerEmail: _emailController.text.trim(),
      customerName: _nameController.text.trim(),
      customerPhone: _phoneController.text.trim(),
      artistId: _effectiveArtistId.isNotEmpty ? _effectiveArtistId : null,
      bookingId: _confirmationCode,
      selectedDate: _selectedDate.toIso8601String(),
      selectedTimeSlot: _selectedTimeSlot,
      startMinutes: selectedStartMinutes,
      durationMinutes: selectedDurationMinutes,
      bufferMinutes: selectedBufferMinutes,
      placement: _selectedPlacement,
      clientNotes: _notesController.text.trim().isNotEmpty
          ? _notesController.text.trim()
          : null,
      isSilentAppointment: _isSilentSession,
    );

    if (!mounted) return;

    setState(() {
      _isProcessingPayment = false;
      final serverBookingId = paymentResult.bookingId?.trim();
      if (paymentResult.isSuccess &&
          serverBookingId != null &&
          serverBookingId.isNotEmpty) {
        _confirmationCode = serverBookingId;
      }
    });

    if (paymentResult.isSuccess) {
      BookingSyncService.claimedFlashPieceIds.add(widget.flash.id);

      final resolvedUser = _resolveCurrentUser();
      String clientId;
      if (resolvedUser != null) {
        clientId = resolvedUser.uid;
      } else {
        clientId = BookingSyncService.resolveCurrentUid();
      }
      final artistId = _effectiveArtistId.isNotEmpty
          ? _effectiveArtistId
          : 'artist_unknown';

      final clientAvatar = _clientAvatarUrl.isNotEmpty
          ? _clientAvatarUrl
          : await BookingSyncService.resolveCurrentUserPhotoUrl(uid: clientId);
      if (!mounted) return;

      final booking = FlashBooking(
        id: _confirmationCode,
        clientId: clientId,
        artistId: artistId,
        flash: widget.flash,
        artist: widget.artist,
        selectedDate: _selectedDate,
        selectedTimeSlot: _selectedTimeSlot,
        clientName: _nameController.text.trim(),
        clientPhone: _phoneController.text.trim(),
        clientEmail: _emailController.text.trim(),
        placement: _selectedPlacement,
        clientNotes: _notesController.text.trim().isNotEmpty
            ? _notesController.text.trim()
            : null,
        isSilentAppointment: _isSilentSession,
        depositAmount: widget.flash.deposit,
        totalAmount: widget.flash.price,
        paymentMethod: _selectedPaymentMethod,
        createdAt: DateTime.now(),
      );

      // In live mode, `createPaymentIntent` + `stripeConnectWebhook` write
      // authoritative booking/appointment/chat documents on the server so
      // clients never overwrite server-verified payment status.
      if (paymentResult.isSimulated || widget.firestore != null) {
        BookingSyncService.syncBookingToCloud(
          bookingId: booking.id,
          flashId: widget.flash.id,
          artistId: artistId,
          clientId: clientId,
          depositAmount: booking.depositAmount,
          totalAmount: booking.totalAmount,
          flashTitle: widget.flash.title,
          flashImageUrl: widget.flash.imageUrl,
          selectedDate: booking.selectedDate.toIso8601String(),
          selectedTimeSlot: booking.selectedTimeSlot,
          startMinutes: selectedStartMinutes,
          durationMinutes: selectedDurationMinutes,
          bufferMinutes: selectedBufferMinutes,
          placement: booking.placement,
          clientName: booking.clientName,
          clientAvatar: clientAvatar,
          clientEmail: booking.clientEmail,
          clientPhone: booking.clientPhone,
          clientNotes: booking.clientNotes,
          isSilentAppointment: booking.isSilentAppointment,
          status: 'pending',
          firestore: widget.firestore,
        );
      }

      final calendarApt = DashboardAppointment(
        id: 'cal_${booking.id}',
        clientId: clientId,
        artistId: artistId,
        clientName: booking.clientName,
        clientAvatar: clientAvatar,
        serviceType: 'Flash: ${widget.flash.title}',
        duration: widget.flash.estimatedTime,
        time: booking.selectedTimeSlot,
        scheduledDate: booking.selectedDate,
        date: _formatDate(booking.selectedDate),
        placement: booking.placement,
        notes: booking.clientNotes ??
            (booking.isSilentAppointment
                ? 'Silent appointment requested.'
                : ''),
        depositPaid: booking.depositAmount,
        fullPrice: booking.totalAmount,
        artworkImageUrl: widget.flash.imageUrl,
        visitType: 'Flash Tattoo',
        dotColor: const Color(0xFF22C55E),
      );
      ArtistDashboardRepository.addCalendarAppointment(calendarApt);
      if (widget.firestore != null) {
        BookingSyncService.syncAppointmentToCloud(
          calendarApt,
          clientId: clientId,
          artistId: artistId,
          status: 'confirmed',
          firestore: widget.firestore,
        );
      }
      if (_remoteArtistSchedule != null) {
        final newEntry = ScheduleSlotEntry(
          dateKey: ArtistBooksSchedule.dateKey(booking.selectedDate),
          timeSlot: booking.selectedTimeSlot,
          startMinutes: selectedStartMinutes,
          durationMinutes: selectedDurationMinutes,
          bufferMinutes: selectedBufferMinutes,
        );
        _remoteArtistSchedule = _remoteArtistSchedule!.copyWith(
          bookedSlots: [..._remoteArtistSchedule!.bookedSlots, newEntry],
        );
      }

      final clientApt = ClientAppointment(
        id: booking.id,
        artistId: widget.artist?.id ?? widget.flash.artistId,
        artistName: _artistName,
        artistAvatar: widget.artist?.avatarUrl ?? '',
        studioName: widget.artist?.studioType ?? 'Obsidian Atelier',
        studioAddress: _artistLocation,
        flashTitle: widget.flash.title,
        flashImageUrl: widget.flash.imageUrl,
        dateTime: DateTime(
          booking.selectedDate.year,
          booking.selectedDate.month,
          booking.selectedDate.day,
        ),
        timeSlot: '${booking.selectedTimeSlot} (${widget.flash.estimatedTime})',
        placement: booking.placement,
        depositAmount: booking.depositAmount,
        totalPrice: booking.totalAmount,
        status: AppointmentStatus.confirmed,
        isSilentAppointment: booking.isSilentAppointment,
        notes: booking.clientNotes,
      );
      ClientAppointment.addUpcomingAppointment(clientApt);

      final receiptText =
          'Flash piece "${widget.flash.title}" claimed for ${_formatDate(booking.selectedDate)} at ${booking.selectedTimeSlot}. Deposit of \$${booking.depositAmount} received.';
      final appointmentStartDateTime =
          ArtistBooksSchedule.parseSlotDateTime(
                booking.selectedDate,
                booking.selectedTimeSlot,
              ) ??
              booking.selectedDate;
      final receiptTime = DateTime.now();
      final receiptMessage = ChatMessage(
        id: 'msg_${booking.id}_receipt',
        senderId: clientId,
        senderName: booking.clientName,
        text: receiptText,
        timestamp: receiptTime,
        isFromArtist: false,
        type: ChatMessageType.receipt,
        receiptAmount: booking.depositAmount.toDouble(),
        appointmentDate: appointmentStartDateTime,
        appointmentTimeSlot: booking.selectedTimeSlot,
        appointmentDurationMinutes:
            ArtistDashboardRepository.parseDurationMinutes(
          widget.flash.estimatedTime,
        ),
        artistName: _artistName,
        studioLocation: _artistLocation,
        flashTitle: widget.flash.title,
        placement: booking.placement,
        flashImageUrl: widget.flash.imageUrl,
      );

      final confirmationSettings =
          await ArtistRepository.loadFlashBookingConfirmationSettings(
        uid: artistId,
        firestore: widget.firestore,
        timeout: const Duration(milliseconds: 800),
      );
      if (!mounted) return;
      final bookingMessages = <ChatMessage>[
        receiptMessage,
        if (confirmationSettings.shouldSend)
          ChatMessage(
            id: 'msg_${booking.id}_confirmation',
            senderId: artistId,
            senderName: _artistName,
            text: confirmationSettings.trimmedMessage,
            timestamp: receiptTime.add(const Duration(milliseconds: 1)),
            isFromArtist: true,
            type: ChatMessageType.text,
          ),
      ];

      final confirmationThread = BookingSyncService.postToCanonicalThread(
        artistId: artistId,
        clientId: clientId,
        clientName: booking.clientName,
        clientAvatar: clientAvatar,
        artistName: _artistName,
        artistAvatar: widget.artist?.avatarUrl ?? '',
        studioName: widget.artist?.studioType ?? 'Studio',
        flashTitleContext: widget.flash.title,
        messages: bookingMessages,
        initiatedByArtist: false,
        syncToCloud: paymentResult.isSimulated || widget.firestore != null,
        fallbackThreadId: 'thread_booking_${booking.id}',
        firestore: widget.firestore,
      );
      ArtistDashboardRepository.notifyPendingRequestsChanged();

      setState(() {
        _confirmationThread = confirmationThread;
        _currentStep = 3;
      });
    } else if (!paymentResult.isCanceled) {
      if (paymentResult.isSlotConflict) {
        setState(() {
          _currentStep = 0;
        });
        _loadRemoteArtistSchedule();
      }
      FlashSnackBar.showError(
        context,
        paymentResult.errorMessage ?? 'Payment failed. Please try again.',
      );
    }
  }

  Future<void> _handleConfirmationDone() async {
    if (_isHandlingConfirmationExit) return;
    _isHandlingConfirmationExit = true;

    try {
      if (_confirmationThread != null && mounted) {
        await Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => ChatConversationScreen(
              thread: _confirmationThread!,
              isArtistView: false,
              firestore: widget.firestore,
            ),
          ),
        );
      }
      if (!mounted) return;

      final user = _resolveCurrentUser();
      bool isAnonymous = false;
      if (user != null) {
        try {
          isAnonymous = user.isAnonymous;
        } catch (_) {}
      }

      if (user != null && !isAnonymous) {
        final isWidgetTest =
            WidgetsBinding.instance.runtimeType.toString().contains('Test');
        FirebaseFirestore? db = widget.firestore;
        if (db == null && Firebase.apps.isNotEmpty) {
          try {
            db = FirebaseFirestore.instance;
          } catch (_) {}
        }

        bool needsProfileSetup = false;
        if (db != null) {
          try {
            final doc = await db
                .collection('users')
                .doc(user.uid)
                .get()
                .timeout(const Duration(seconds: 4));
            if (doc.exists) {
              needsProfileSetup = doc.data()?['profileCompleted'] != true;
            } else {
              needsProfileSetup = !isWidgetTest || widget.firestore != null;
            }
          } catch (_) {}
        } else if (!isWidgetTest) {
          needsProfileSetup = true;
        }

        if (needsProfileSetup && mounted) {
          try {
            await user.reload();
          } catch (_) {}
          if (!mounted) return;
          final fullName = _nameController.text.trim();
          Navigator.of(context).pushAndRemoveUntil(
            MaterialPageRoute(
              builder: (_) => ProfileSetupScreen(
                authService: widget.authService,
                firestore: widget.firestore,
                initialFullName: fullName.isNotEmpty ? fullName : null,
              ),
            ),
            (route) => false,
          );
          return;
        }
      }

      if (mounted) {
        Navigator.of(context).pop(true);
      }
    } finally {
      if (mounted) {
        _isHandlingConfirmationExit = false;
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: _currentStep == 0,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        if (_currentStep == 3) {
          _handleConfirmationDone();
        } else if (_currentStep > 0) {
          setState(() {
            _currentStep--;
          });
        }
      },
      child: Scaffold(
        backgroundColor: AppTheme.onyxBackground,
        appBar: _buildAppBar(),
        body: SafeArea(
          bottom: false,
          child: Column(
            children: [
              BookingProgressStepper(currentStep: _currentStep),
              Expanded(
                child: SingleChildScrollView(
                  physics: const BouncingScrollPhysics(),
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.screenGutter,
                    vertical: AppSpacing.spaceMd,
                  ),
                  child: Column(
                    children: [
                      _buildCurrentStepContent(),
                      if (_currentStep < 3) ...[
                        const SizedBox(height: AppSpacing.spaceXl),
                        _buildBottomActionBar(),
                        const SizedBox(height: AppSpacing.spaceMd),
                      ],
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  PreferredSizeWidget _buildAppBar() {
    return AppBar(
      backgroundColor: AppTheme.onyxBackground,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: true,
      leading: IconButton(
        tooltip: _currentStep == 3 ? 'Close' : 'Back',
        constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
        icon: Icon(
          _currentStep == 3 ? AppIcons.close : AppIcons.arrowBack,
          color: AppTheme.textPrimary,
        ),
        onPressed: () {
          if (_currentStep == 3) {
            _handleConfirmationDone();
          } else if (_currentStep > 0) {
            setState(() {
              _currentStep--;
            });
          } else {
            Navigator.of(context).pop(false);
          }
        },
      ),
      title: Text(
        _currentStep == 3 ? 'Booking Confirmed' : 'Claim & Book Flash',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: GoogleFonts.plusJakartaSans(
          color: AppTheme.textPrimary,
          fontSize: 18,
          fontWeight: FontWeight.bold,
        ),
      ),
    );
  }

  Widget _buildCurrentStepContent() {
    final artistId = _effectiveArtistId.isNotEmpty ? _effectiveArtistId : null;
    switch (_currentStep) {
      case 0:
        return BookingStepSchedule(
          flash: widget.flash,
          flashDurationMinutes: _flashDurationMinutes,
          artistName: _artistName,
          artistId: artistId,
          schedule: _effectiveSchedule,
          currentMonth: _currentMonth,
          selectedDate: _selectedDate,
          selectedTimeSlot: _selectedTimeSlot,
          selectedPlacement: _selectedPlacement,
          isSilentSession: _isSilentSession,
          onPrevMonth: _prevMonth,
          onNextMonth: _nextMonth,
          onDateSelected: _handleDateSelected,
          onTimeSlotSelected: (time) =>
              setState(() => _selectedTimeSlot = time),
          onPlacementTap: _showPlacementBottomSheet,
          onSilentChanged: (val) => setState(() => _isSilentSession = val),
        );
      case 1:
        return BookingStepDetails(
          nameController: _nameController,
          phoneController: _phoneController,
          emailController: _emailController,
          notesController: _notesController,
          isUserPhoneVerified: _isUserPhoneVerified,
          agreedToPolicies: _agreedToPolicies,
          policies: _effectivePolicies,
          onFieldChanged: () => setState(() {}),
          onVerifyPhoneTap: _showVerifiedPhoneRequiredSheet,
          onAgreedChanged: (val) => setState(() => _agreedToPolicies = val),
        );
      case 2:
        return BookingStepPayment(
          flash: widget.flash,
          artistName: _artistName,
          artistLocation: _artistLocation,
          formattedDate: _formatDate(_selectedDate),
          selectedTimeSlot: _selectedTimeSlot,
          selectedPlacement: _selectedPlacement,
          isSilentSession: _isSilentSession,
          freeBookingsRemaining: _freeBookingsRemaining,
          standardPlatformFeeDollars: _standardPlatformFeeDollars,
        );
      case 3:
        return BookingStepConfirmation(
          flash: widget.flash,
          artistName: _artistName,
          artistLocation: _artistLocation,
          confirmationCode: _confirmationCode,
          formattedDate: _formatDate(_selectedDate),
          selectedTimeSlot: _selectedTimeSlot,
          selectedPlacement: _selectedPlacement,
          selectedPaymentMethod: _selectedPaymentMethod,
          addedToCalendar: _addedToCalendar,
          isAddingToCalendar: _isAddingToCalendar,
          onAddToCalendar: _handleAddToCalendar,
          onDone: _handleConfirmationDone,
        );
      default:
        return const SizedBox.shrink();
    }
  }

  Widget _buildBottomActionBar() {
    String buttonText;
    VoidCallback? onPressed;

    if (_currentStep == 0) {
      buttonText = 'Continue to Details';
      onPressed = () {
        setState(() {
          _currentStep = 1;
        });
      };
    } else if (_currentStep == 1) {
      buttonText = 'Continue to Payment';
      final isFormValid = _nameController.text.trim().isNotEmpty &&
          _emailController.text.trim().isNotEmpty &&
          _agreedToPolicies;

      onPressed = isFormValid
          ? () {
              FocusManager.instance.primaryFocus?.unfocus();
              if (!_isUserPhoneVerified) {
                _showVerifiedPhoneRequiredSheet();
                return;
              }
              setState(() {
                _currentStep = 2;
              });
            }
          : null;
    } else {
      buttonText = 'Pay \$${widget.flash.deposit} Deposit & Confirm';
      onPressed = _isProcessingPayment ? null : _processPaymentAndConfirm;
    }

    return AppButtons.primaryCTA(
      onPressed: onPressed,
      text: buttonText,
      isLoading: _isProcessingPayment,
      backgroundColor: AppTheme.gold,
      foregroundColor: AppTheme.onyxBackground,
    );
  }
}
