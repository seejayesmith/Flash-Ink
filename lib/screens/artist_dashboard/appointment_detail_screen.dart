import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../models/artist_dashboard/dashboard_appointment.dart';
import '../../repositories/artist_dashboard_repository.dart';
import '../../models/booking.dart';
import '../../services/stripe_service.dart';
import '../../theme/app_buttons.dart';
import '../../theme/app_radius.dart';
import '../../widgets/adaptive_glass_container.dart';
import '../../widgets/flash_image.dart';
import '../../widgets/flash_snack_bar.dart';
import '../../widgets/pinned_bottom_action_scaffold.dart';
import '../../widgets/user_avatar.dart';

/// Full-screen view presenting comprehensive appointment details,
/// including interactive Reschedule and Cancellation flows.
class AppointmentDetailScreen extends StatefulWidget {
  final DashboardAppointment appointment;
  final StripeService? stripeService;

  const AppointmentDetailScreen({
    super.key,
    required this.appointment,
    this.stripeService,
  });

  @override
  State<AppointmentDetailScreen> createState() => _AppointmentDetailScreenState();
}

class _AppointmentDetailScreenState extends State<AppointmentDetailScreen> {
  late DashboardAppointment _appointment;
  late final StripeService _stripeService;

  @override
  void initState() {
    super.initState();
    _appointment = widget.appointment;
    _stripeService = widget.stripeService ?? StripeService();
  }

  Future<void> _openEscrowCheckInSheet() async {
    String enteredCode = '';
    bool isSubmitting = false;
    String? inlineError;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) {
        return StatefulBuilder(
          builder: (context, setModalState) {
            return AdaptiveGlassContainer.bottomSheet(
              glassEnabled: true,
              androidSurfaceColor: const Color(0xFF1A1C1E),
              topRadius: AppRadius.radiusSheet,
              padding: EdgeInsets.only(
                left: 20,
                right: 20,
                top: 20,
                bottom: MediaQuery.of(context).viewInsets.bottom + 24,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'In-Person Check-In',
                    style: GoogleFonts.plusJakartaSans(
                      color: Colors.white,
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Ask ${_appointment.clientName} to open their Flash.Ink appointment and share their 6-digit check-in code to release the \$${_appointment.depositPaid} deposit to your Stripe account.',
                    style: GoogleFonts.plusJakartaSans(
                      color: const Color(0xFF919696),
                      fontSize: 13,
                      height: 1.4,
                    ),
                  ),
                  const SizedBox(height: 16),
                  TextField(
                    key: const Key('escrow_checkin_code_input'),
                    keyboardType: TextInputType.number,
                    maxLength: 6,
                    textAlign: TextAlign.center,
                    style: GoogleFonts.plusJakartaSans(
                      color: Colors.white,
                      fontSize: 24,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 8,
                    ),
                    decoration: InputDecoration(
                      hintText: '000000',
                      hintStyle: GoogleFonts.plusJakartaSans(
                        color: const Color(0xFF4A4F4F),
                        fontSize: 24,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 8,
                      ),
                      counterText: '',
                      filled: true,
                      fillColor: const Color(0xFF262929),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                        borderSide: const BorderSide(color: Color(0xFF383C3C)),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                        borderSide: const BorderSide(
                          color: Color(0xFFEEC200),
                          width: 1.5,
                        ),
                      ),
                    ),
                    onChanged: (value) {
                      enteredCode = value;
                      if (inlineError != null) {
                        setModalState(() => inlineError = null);
                      }
                    },
                  ),
                  if (inlineError != null) ...[
                    const SizedBox(height: 10),
                    Text(
                      inlineError!,
                      style: GoogleFonts.plusJakartaSans(
                        color: const Color(0xFFEF4444),
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                  const SizedBox(height: 18),
                  AppButtons.primaryCTA(
                    key: const Key('confirm_release_escrow_button'),
                    onPressed: isSubmitting
                        ? null
                        : () async {
                            final code = enteredCode.trim();
                            if (code.length != 6 || int.tryParse(code) == null) {
                              setModalState(() {
                                inlineError =
                                    'Please enter the 6-digit code from your client.';
                              });
                              return;
                            }
                            setModalState(() {
                              isSubmitting = true;
                              inlineError = null;
                            });
                            final result =
                                await _stripeService.releaseEscrowPayout(
                              bookingId: _appointment.effectiveBookingId,
                              appointmentId: _appointment.id,
                              checkInCode: code,
                            );
                            if (!mounted || !sheetContext.mounted) return;
                            if (result.released) {
                              setState(() {
                                _appointment = _appointment.copyWith(
                                  escrowStatus: 'released',
                                );
                              });
                              Navigator.pop(sheetContext);
                              FlashSnackBar.showSuccess(
                                this.context,
                                'Checked in! \$${_appointment.depositPaid} deposit transferred to your Stripe account.',
                              );
                            } else {
                              setModalState(() {
                                isSubmitting = false;
                                inlineError = result.errorMessage ??
                                    'Unable to release deposit. Please try again.';
                              });
                            }
                          },
                    text: isSubmitting
                        ? 'Releasing Deposit...'
                        : 'Verify Code & Release Deposit',
                    backgroundColor: const Color(0xFFEEC200),
                    foregroundColor: const Color(0xFF121414),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  String _formatShortDate(DateTime date) {
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'
    ];
    return '${months[date.month - 1]} ${date.day}';
  }

  List<DateTime> _getUpcomingWorkingDays() {
    final List<DateTime> days = [];
    DateTime cursor = _appointment.scheduledDate ?? DateTime.now().add(const Duration(days: 1));
    int guard = 0;
    while (days.length < 6 && guard < 45) {
      if (ArtistDashboardRepository.booksSchedule.isWorkingDay(cursor) &&
          !ArtistDashboardRepository.isClosedByWeeklyCap(cursor)) {
        days.add(DateTime(cursor.year, cursor.month, cursor.day));
      }
      cursor = cursor.add(const Duration(days: 1));
      guard++;
    }
    if (days.isEmpty) {
      days.add(DateTime.now().add(const Duration(days: 2)));
    }
    return days;
  }

  Future<void> _openRescheduleSheet() async {
    final workingDays = _getUpcomingWorkingDays();
    DateTime selectedDate = workingDays.first;
    final slots = ArtistDashboardRepository.booksSchedule.generateTimeSlots();
    String selectedSlot = slots.firstWhere(
      (s) => !ArtistDashboardRepository.isTimeSlotBooked(
        date: selectedDate,
        timeSlot: s.time,
      ),
      orElse: () => BookingTimeSlot.defaultSlots.first,
    ).time;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) {
        return StatefulBuilder(
          builder: (context, setModalState) {
            return AdaptiveGlassContainer.bottomSheet(
              glassEnabled: true,
              androidSurfaceColor: const Color(0xFF1A1C1E),
              topRadius: AppRadius.radiusSheet,
              padding: EdgeInsets.only(
                left: 20,
                right: 20,
                top: 20,
                bottom: MediaQuery.of(context).viewInsets.bottom + 24,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Reschedule Appointment',
                    style: GoogleFonts.plusJakartaSans(
                      color: Colors.white,
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Select a new working day and open slot for ${_appointment.clientName}. Their \$${_appointment.depositPaid} deposit transfers automatically.',
                    style: GoogleFonts.plusJakartaSans(
                      color: const Color(0xFF919696),
                      fontSize: 13,
                    ),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    'SELECT WORKING DAY',
                    style: GoogleFonts.plusJakartaSans(
                      color: const Color(0xFF8C9191),
                      fontSize: 11,
                      fontWeight: FontWeight.bold,
                      letterSpacing: 1.0,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: workingDays.map((day) {
                      final isSelected = day.year == selectedDate.year &&
                          day.month == selectedDate.month &&
                          day.day == selectedDate.day;
                      return ChoiceChip(
                        label: Text(_formatShortDate(day)),
                        selected: isSelected,
                        selectedColor: const Color(0xFFEEC200),
                        backgroundColor: const Color(0xFF262929),
                        labelStyle: GoogleFonts.plusJakartaSans(
                          color: isSelected ? const Color(0xFF121414) : Colors.white,
                          fontWeight: FontWeight.bold,
                          fontSize: 12,
                        ),
                        onSelected: (_) {
                          setModalState(() {
                            selectedDate = day;
                          });
                        },
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    'SELECT TIME SLOT',
                    style: GoogleFonts.plusJakartaSans(
                      color: const Color(0xFF8C9191),
                      fontSize: 11,
                      fontWeight: FontWeight.bold,
                      letterSpacing: 1.0,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: slots.map((slot) {
                      final isBooked = ArtistDashboardRepository.isTimeSlotBooked(
                        date: selectedDate,
                        timeSlot: slot.time,
                      );
                      final isSelected = selectedSlot == slot.time;
                      return ChoiceChip(
                        label: Text(isBooked ? '${slot.time} (Booked)' : slot.time),
                        selected: isSelected,
                        selectedColor: const Color(0xFFEEC200),
                        backgroundColor: const Color(0xFF262929),
                        disabledColor: const Color(0xFF161818),
                        labelStyle: GoogleFonts.plusJakartaSans(
                          color: isBooked
                              ? const Color(0xFF555959)
                              : (isSelected ? const Color(0xFF121414) : Colors.white),
                          fontWeight: FontWeight.bold,
                          fontSize: 12,
                        ),
                        onSelected: isBooked
                            ? null
                            : (_) {
                                setModalState(() {
                                  selectedSlot = slot.time;
                                });
                              },
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 20),
                  AppButtons.primaryCTA(
                    key: const Key('confirm_reschedule_button'),
                    onPressed: () {
                      final updated = ArtistDashboardRepository.rescheduleAppointment(
                        _appointment.id,
                        newDate: selectedDate,
                        newTimeSlot: selectedSlot,
                      );
                      if (updated != null) {
                        setState(() {
                          _appointment = updated;
                        });
                      }
                      Navigator.pop(sheetContext);
                      FlashSnackBar.showSuccess(
                        this.context,
                        'Rescheduled ${_appointment.clientName} to ${_appointment.date} at ${_appointment.time}.',
                      );
                    },
                    text: 'Confirm Reschedule',
                    backgroundColor: const Color(0xFFEEC200),
                    foregroundColor: const Color(0xFF121414),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  Future<void> _openCancelConfirmationSheet({bool isNoShow = false}) async {
    bool isSubmitting = false;
    String? inlineError;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) {
        return StatefulBuilder(
          builder: (context, setModalState) {
            return AdaptiveGlassContainer.bottomSheet(
              glassEnabled: true,
              androidSurfaceColor: const Color(0xFF1A1C1E),
              topRadius: AppRadius.radiusSheet,
              padding: const EdgeInsets.fromLTRB(20, 20, 20, 28),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    isNoShow ? 'Mark Client as No-Show?' : 'Cancel Appointment?',
                    style: GoogleFonts.plusJakartaSans(
                      color: Colors.white,
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    isNoShow
                        ? 'Marking ${_appointment.clientName} as a no-show records the missed session and releases their held \$${_appointment.depositPaid} deposit to your Stripe account per studio policy.'
                        : 'Cancelling ${_appointment.clientName}\'s ${_appointment.serviceType} session on ${_appointment.date} at ${_appointment.time} will release the slot on your calendar, issue a full \$${_appointment.depositPaid} refund, and notify the client.',
                    style: GoogleFonts.plusJakartaSans(
                      color: const Color(0xFF919696),
                      fontSize: 13,
                      height: 1.4,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: const Color(0xFF262929),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.shield_outlined, color: Color(0xFFEEC200), size: 18),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            isNoShow
                                ? 'No-Show Policy: \$${_appointment.depositPaid} escrowed deposit transfers to your Stripe account.'
                                : 'Refund Policy: Artist cancellations issue a 100% refund of \$${_appointment.depositPaid} to the client.',
                            style: GoogleFonts.plusJakartaSans(
                              color: Colors.white,
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (inlineError != null) ...[
                    const SizedBox(height: 10),
                    Text(
                      inlineError!,
                      style: GoogleFonts.plusJakartaSans(
                        color: const Color(0xFFEF4444),
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                  const SizedBox(height: 20),
                  AppButtons.destructiveCTA(
                    key: Key(isNoShow
                        ? 'confirm_no_show_appointment_button'
                        : 'confirm_cancel_appointment_button'),
                    onPressed: isSubmitting
                        ? null
                        : () async {
                            setModalState(() {
                              isSubmitting = true;
                              inlineError = null;
                            });
                            final result =
                                await _stripeService.cancelBookingWithRefund(
                              bookingId: _appointment.effectiveBookingId,
                              appointmentId: _appointment.id,
                              reason: isNoShow
                                  ? 'Client no-show'
                                  : 'Artist schedule adjustment',
                              isNoShow: isNoShow,
                            );
                            if (!mounted || !sheetContext.mounted) return;
                            if (!result.cancelled) {
                              setModalState(() {
                                isSubmitting = false;
                                inlineError = result.errorMessage ??
                                    'Unable to process cancellation. Please try again.';
                              });
                              return;
                            }
                            ArtistDashboardRepository.cancelAppointment(
                              _appointment.id,
                              reason: isNoShow
                                  ? 'Client no-show'
                                  : 'Artist schedule adjustment',
                            );
                            Navigator.pop(sheetContext);
                            if (result.wasForfeitedToArtist) {
                              FlashSnackBar.showSuccess(
                                this.context,
                                'No-show recorded. \$${_appointment.depositPaid} deposit transferred to your Stripe account.',
                              );
                            } else if (result.wasRefunded) {
                              FlashSnackBar.showSuccess(
                                this.context,
                                'Appointment cancelled and \$${_appointment.depositPaid} refunded to ${_appointment.clientName}.',
                              );
                            } else {
                              FlashSnackBar.showError(
                                this.context,
                                'Appointment with ${_appointment.clientName} cancelled.',
                              );
                            }
                            if (Navigator.canPop(this.context)) {
                              Navigator.pop(this.context, true);
                            }
                          },
                    text: isSubmitting
                        ? (isNoShow ? 'Recording No-Show...' : 'Processing Refund...')
                        : (isNoShow ? 'Confirm No-Show' : 'Confirm Cancellation & Refund'),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return PinnedBottomActionScaffold(
      backgroundColor: const Color(0xFF121414),
      inlineCTA: true,
      appBar: AppBar(
        backgroundColor: const Color(0xFF121414),
        elevation: 0,
        leading: IconButton(
          key: const Key('appointment_back_button'),
          tooltip: 'Back',
          icon: const Icon(Icons.arrow_back_ios_new, color: Colors.white, size: 20),
          onPressed: () => Navigator.pop(context),
        ),
        title: Text(
          'Appointment Details',
          style: GoogleFonts.plusJakartaSans(
            color: Colors.white,
            fontSize: 18,
            fontWeight: FontWeight.bold,
          ),
        ),
        centerTitle: true,
      ),
      ctaKey: const Key('message_client_button'),
      ctaText: 'Message Client',
      onCtaPressed: () {
        FlashSnackBar.showSuccess(
          context,
          'Message sent to ${_appointment.clientName}.',
        );
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Status & Time Header Card
            Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: const Color(0xFF1E2020),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: const Color(0xFF2E3232),
                  width: 1.0,
                ),
              ),
              child: Row(
                children: [
                  Container(
                    width: 52,
                    height: 52,
                    decoration: BoxDecoration(
                      color: const Color(0xFFEEC200).withAlpha(30),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: const Color(0xFFEEC200).withAlpha(80)),
                    ),
                    child: const Icon(
                      Icons.access_time_filled,
                      color: Color(0xFFEEC200),
                      size: 26,
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Text(
                              _appointment.time,
                              style: GoogleFonts.plusJakartaSans(
                                color: Colors.white,
                                fontSize: 22,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            const Spacer(),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                              decoration: BoxDecoration(
                                color: _appointment.dotColor.withAlpha(40),
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(color: _appointment.dotColor.withAlpha(120)),
                              ),
                              child: Text(
                                _appointment.isConsultation ? 'Consultation' : 'Confirmed',
                                style: GoogleFonts.plusJakartaSans(
                                  color: _appointment.dotColor,
                                  fontSize: 11,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          '${_appointment.date} • ${_appointment.duration}',
                          style: GoogleFonts.plusJakartaSans(
                            color: const Color(0xFF919696),
                            fontSize: 14,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 20),

            // Client Info Card
            Text(
              'CLIENT',
              style: GoogleFonts.plusJakartaSans(
                color: const Color(0xFF8C9191),
                fontSize: 12,
                fontWeight: FontWeight.bold,
                letterSpacing: 1.0,
              ),
            ),
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: const Color(0xFF1E2020),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: const Color(0xFF2E3232),
                  width: 1.0,
                ),
              ),
              child: Row(
                children: [
                  UserAvatar(
                    imageUrl: _appointment.clientAvatar,
                    displayName: _appointment.clientName,
                    radius: 24,
                    fallbackInitial: 'C',
                    initialFontSize: 20,
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _appointment.clientName,
                          style: GoogleFonts.plusJakartaSans(
                            color: Colors.white,
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Verified Client',
                          style: GoogleFonts.plusJakartaSans(
                            color: const Color(0xFF22C55E),
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Message ${_appointment.clientName}',
                    onPressed: () {
                      FlashSnackBar.showInfo(
                        context,
                        'Opening chat with ${_appointment.clientName}...',
                      );
                    },
                    icon: const Icon(Icons.chat_bubble_outline, color: Color(0xFFEEC200)),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 20),

            // Tattoo Service / Artwork Details
            Text(
              'PIECE DETAILS',
              style: GoogleFonts.plusJakartaSans(
                color: const Color(0xFF8C9191),
                fontSize: 12,
                fontWeight: FontWeight.bold,
                letterSpacing: 1.0,
              ),
            ),
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                color: const Color(0xFF1E2020),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: const Color(0xFF2E3232),
                  width: 1.0,
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (_appointment.artworkImageUrl.isNotEmpty) ...[
                    ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: AspectRatio(
                        aspectRatio: 16 / 9,
                        child: FlashImage(
                          urlOrPath: _appointment.artworkImageUrl,
                          fit: BoxFit.cover,
                          errorWidget: Container(
                            color: const Color(0xFF262929),
                            alignment: Alignment.center,
                            child: const Icon(Icons.brush, color: Color(0xFF8C9191)),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                  ],
                  if (_appointment.isTouchUp &&
                      _appointment.parentTattooTitle != null &&
                      _appointment.parentTattooTitle!.isNotEmpty) ...[
                    Container(
                      margin: const EdgeInsets.only(bottom: 12),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFF332B14),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: const Color(0xFF5A4B1B)),
                      ),
                      child: Row(
                        children: [
                          const Icon(
                            Icons.healing_outlined,
                            color: Color(0xFFEEC200),
                            size: 16,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'Touch-up for: ${_appointment.parentTattooTitle}',
                              style: GoogleFonts.plusJakartaSans(
                                color: const Color(0xFFEEC200),
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                  if (_appointment.healedPhotoUrl != null &&
                      _appointment.healedPhotoUrl!.isNotEmpty) ...[
                    Text(
                      'CLIENT HEALED PHOTO',
                      style: GoogleFonts.plusJakartaSans(
                        color: const Color(0xFF8C9191),
                        fontSize: 10.5,
                        fontWeight: FontWeight.bold,
                        letterSpacing: 0.8,
                      ),
                    ),
                    const SizedBox(height: 8),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: AspectRatio(
                        aspectRatio: 16 / 9,
                        child: FlashImage(
                          urlOrPath: _appointment.healedPhotoUrl!,
                          fit: BoxFit.cover,
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                  ],
                  Text(
                    _appointment.serviceType,
                    style: GoogleFonts.plusJakartaSans(
                      color: Colors.white,
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      const Icon(Icons.location_on_outlined, size: 16, color: Color(0xFF8C9191)),
                      const SizedBox(width: 4),
                      Text(
                        _appointment.placement,
                        style: GoogleFonts.plusJakartaSans(
                          color: const Color(0xFF8C9191),
                          fontSize: 13,
                        ),
                      ),
                      const SizedBox(width: 16),
                      const Icon(Icons.timer_outlined, size: 16, color: Color(0xFF8C9191)),
                      const SizedBox(width: 4),
                      Text(
                        _appointment.duration,
                        style: GoogleFonts.plusJakartaSans(
                          color: const Color(0xFF8C9191),
                          fontSize: 13,
                        ),
                      ),
                    ],
                  ),
                  if (_appointment.notes.isNotEmpty) ...[
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 14),
                      child: Divider(color: Color(0xFF2C2F30), height: 1),
                    ),
                    Text(
                      'Session Notes',
                      style: GoogleFonts.plusJakartaSans(
                        color: Colors.white,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      _appointment.notes,
                      style: GoogleFonts.plusJakartaSans(
                        color: const Color(0xFF919696),
                        fontSize: 13,
                        height: 1.4,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 20),

            // Financial Summary
            Text(
              'PAYMENT BREAKDOWN',
              style: GoogleFonts.plusJakartaSans(
                color: const Color(0xFF8C9191),
                fontSize: 12,
                fontWeight: FontWeight.bold,
                letterSpacing: 1.0,
              ),
            ),
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                color: const Color(0xFF1E2020),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: const Color(0xFF2E3232),
                  width: 1.0,
                ),
              ),
              child: Column(
                children: [
                  _buildPaymentRow('Total Service Estimate', '\$${_appointment.fullPrice}'),
                  const SizedBox(height: 10),
                  _buildPaymentRow('Deposit Received', '-\$${_appointment.depositPaid}', valueColor: const Color(0xFF22C55E)),
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 12),
                    child: Divider(color: Color(0xFF2C2F30), height: 1),
                  ),
                  _buildPaymentRow(
                    'Balance Due Upon Completion',
                    '\$${_appointment.balanceDue}',
                    isBold: true,
                    valueColor: const Color(0xFFEEC200),
                  ),
                  if (_appointment.depositPaid > 0) ...[
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 12),
                      child: Divider(color: Color(0xFF2C2F30), height: 1),
                    ),
                    _buildPaymentRow(
                      'Escrow Status',
                      _appointment.isEscrowReleased
                          ? 'Released to Stripe'
                          : 'Held in Escrow',
                      valueColor: _appointment.isEscrowReleased
                          ? const Color(0xFF22C55E)
                          : const Color(0xFFEEC200),
                    ),
                  ],
                ],
              ),
            ),
            if (_appointment.depositPaid > 0 && !_appointment.isEscrowReleased) ...[
              const SizedBox(height: 16),
              AppButtons.primaryCTA(
                key: const Key('artist_checkin_release_escrow_button'),
                onPressed: _openEscrowCheckInSheet,
                icon: Icons.verified_user_outlined,
                text: 'Check In & Release Deposit',
                backgroundColor: const Color(0xFFEEC200),
                foregroundColor: const Color(0xFF121414),
              ),
            ],
            const SizedBox(height: 28),

            // Secondary Action Buttons
            SizedBox(
              width: double.infinity,
              height: 50,
              child: OutlinedButton(
                key: const Key('reschedule_appointment_button'),
                onPressed: _openRescheduleSheet,
                style: OutlinedButton.styleFrom(
                  side: const BorderSide(color: Color(0xFF383C3C), width: 1.5),
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(25),
                  ),
                ),
                child: Text(
                  'Reschedule Appointment',
                  style: GoogleFonts.plusJakartaSans(
                    fontWeight: FontWeight.bold,
                    fontSize: 15,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 12),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                TextButton(
                  key: const Key('cancel_appointment_button'),
                  onPressed: () => _openCancelConfirmationSheet(isNoShow: false),
                  child: Text(
                    'Cancel Appointment',
                    style: GoogleFonts.plusJakartaSans(
                      color: const Color(0xFFEF4444),
                      fontWeight: FontWeight.w600,
                      fontSize: 14,
                    ),
                  ),
                ),
                if (_appointment.depositPaid > 0 &&
                    !_appointment.isEscrowReleased) ...[
                  const SizedBox(width: 12),
                  TextButton(
                    key: const Key('mark_no_show_button'),
                    onPressed: () =>
                        _openCancelConfirmationSheet(isNoShow: true),
                    child: Text(
                      'Mark No-Show',
                      style: GoogleFonts.plusJakartaSans(
                        color: const Color(0xFFF59E0B),
                        fontWeight: FontWeight.w600,
                        fontSize: 14,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ],
        ),
    );
  }

  Widget _buildPaymentRow(String label, String value, {bool isBold = false, Color? valueColor}) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(
          label,
          style: GoogleFonts.plusJakartaSans(
            color: isBold ? Colors.white : const Color(0xFF919696),
            fontSize: isBold ? 14 : 13,
            fontWeight: isBold ? FontWeight.bold : FontWeight.normal,
          ),
        ),
        Text(
          value,
          style: GoogleFonts.plusJakartaSans(
            color: valueColor ?? Colors.white,
            fontSize: isBold ? 16 : 14,
            fontWeight: isBold ? FontWeight.w800 : FontWeight.w600,
          ),
        ),
      ],
    );
  }
}
