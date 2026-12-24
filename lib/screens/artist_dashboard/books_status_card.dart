import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../models/artist_dashboard/book_drop.dart';
import '../../repositories/artist_dashboard_repository.dart';
import '../../models/waitlist_entry.dart';
import '../../services/stripe_service.dart';
import '../../theme/app_buttons.dart';
import '../../theme/app_radius.dart';
import '../../widgets/flash_switch.dart';
import 'stripe_payout_gate_sheet.dart';
import 'package:flash_ink/theme/app_icons.dart';

/// The hero status card displayed on the Artist Dashboard and Books management view.
/// Reflects the 7 distinct lifecycle states:
/// 1. Always Open (Rolling window)
/// 2. Paused (Inquiries temporarily paused)
/// 3. Closed (Waitlist active)
/// 4. Drop Scheduled (Pre-launch countdown)
/// 5. VIP Early Access (Waitlist window active)
/// 6. Drop Live / Open (Inquiries active + capacity counter)
/// 7. Drop Full (Capacity filled)
class BooksStatusCard extends StatelessWidget {
  final VoidCallback? onPlanDrop;
  final VoidCallback? onReviewRequests;
  final VoidCallback? onAddDays;
  final VoidCallback? onOpenSettings;
  final VoidCallback? onStatusChanged;
  final StripeService? stripeService;

  const BooksStatusCard({
    super.key,
    this.onPlanDrop,
    this.onReviewRequests,
    this.onAddDays,
    this.onOpenSettings,
    this.onStatusChanged,
    this.stripeService,
  });

  void _openStripeGate(BuildContext context, {VoidCallback? onReadyAction}) {
    StripePayoutGateSheet.show(
      context,
      stripeService: stripeService,
      onVerified: () {
        onReadyAction?.call();
        onStatusChanged?.call();
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final schedule = ArtistDashboardRepository.booksSchedule;
    final mode = ArtistDashboardRepository.bookingMode;
    final isPaused = ArtistDashboardRepository.isPaused;
    final payoutsReady = ArtistDashboardRepository.stripePayoutsReady;
    final drop = ArtistDashboardRepository.currentBookDrop;
    final waitingCount = ArtistDashboardRepository.waitlistEntries
        .where((e) => e.status == WaitlistStatus.waiting)
        .length;
    final pendingRequestsCount = ArtistDashboardRepository.pendingRequests.length;

    // Determine state
    final bool isDropMode = mode == BookingMode.drops;
    final bool isDropScheduled = isDropMode && drop?.status == BookDropStatus.scheduled;
    final bool isAlwaysOpen = mode == BookingMode.alwaysOpen && schedule.isBooksOpen && !isPaused;
    final bool isEarlyAccess = isDropMode
        ? (schedule.isBooksOpen && drop?.status == BookDropStatus.earlyAccess)
        : schedule.isEarlyAccessActive;
    final bool isDropFull = isDropMode && schedule.isBooksOpen && drop?.status == BookDropStatus.full;
    final bool isDropLive = isDropMode && schedule.isBooksOpen && drop?.status == BookDropStatus.open;
    final bool isClosed = !isDropScheduled &&
        (!schedule.isBooksOpen || (isDropMode && drop?.status == BookDropStatus.closed));

    // Color definitions
    Color accentColor;
    String statusBadge;
    String? title;
    String? description;
    String primaryButtonText;
    VoidCallback? onPrimaryTap;
    String? secondaryButtonText;
    VoidCallback? onSecondaryTap;

    if (!payoutsReady) {
      accentColor = const Color(0xFFEEC200); // Gold warning
      statusBadge = 'PAYOUT SETUP REQUIRED';
      title = 'Connect Stripe to Open Books';
      description =
          'Link or create your Stripe account so clients can pay deposits when your books open.';
      primaryButtonText = 'Connect Stripe';
      onPrimaryTap = () => _openStripeGate(context);
    } else if (isPaused) {
      accentColor = const Color(0xFFF97316); // Orange
      statusBadge = 'INQUIRIES PAUSED';
      primaryButtonText = 'Resume Books';
      onPrimaryTap = () {
        ArtistDashboardRepository.resumeInquiries();
        onStatusChanged?.call();
      };
    } else if (isDropScheduled) {
      accentColor = const Color(0xFFA855F7); // Purple
      statusBadge = 'DROP SCHEDULED';
      title = drop?.title ?? 'Upcoming Booking Drop';
      final opens = drop?.opensAt;
      final opensLabel = opens != null
          ? 'Launches ${_formatLaunchDateTime(opens)}. '
          : 'Drop goes live soon. ';
      description = '${opensLabel}Waitlist members get exclusive VIP access first.';
      primaryButtonText = 'View / Edit Drop';
      onPrimaryTap = onPlanDrop;
      secondaryButtonText = 'Open Now';
      onSecondaryTap = () {
        ArtistDashboardRepository.openBooksPublicly();
        onStatusChanged?.call();
      };
    } else if (isEarlyAccess) {
      accentColor = const Color(0xFFEEC200); // Gold
      statusBadge = 'VIP EARLY ACCESS';
      title = 'VIP Waitlist Access Live';
      description = 'Your waitlist ($waitingCount contacts) has exclusive first dibs before public release.';
      primaryButtonText = 'Open to Public Now';
      onPrimaryTap = () {
        ArtistDashboardRepository.openBooksPublicly();
        onStatusChanged?.call();
      };
      secondaryButtonText = 'Review Requests ($pendingRequestsCount)';
      onSecondaryTap = onReviewRequests;
    } else if (isDropFull) {
      accentColor = const Color(0xFF38BDF8); // Sky blue
      statusBadge = 'FULLY BOOKED 🎉';
      title = 'All Booking Slots Filled';
      description = 'Every available date for this drop has been claimed. New clients can join your VIP waitlist.';
      primaryButtonText = '+ Add Extra Day';
      onPrimaryTap = onAddDays;
      secondaryButtonText = 'Close & Set Waitlist';
      onSecondaryTap = () {
        ArtistDashboardRepository.closeBooks();
        onStatusChanged?.call();
      };
    } else if (isDropLive) {
      accentColor = const Color(0xFF22C55E); // Green
      statusBadge = 'BOOKS OPEN (DROP)';
      final booked = drop?.requestCount ?? 0;
      final cap = drop?.requestCap;
      final capStr = cap != null ? '$booked of $cap spots filled' : '$booked requests received';
      title = drop?.title ?? 'December Booking Drop';
      description = '$capStr. Active until slots fill or close date.';
      primaryButtonText = pendingRequestsCount > 0
          ? 'Review Requests ($pendingRequestsCount)'
          : 'View Requests';
      onPrimaryTap = onReviewRequests;
      secondaryButtonText = '+ Add Days';
      onSecondaryTap = onAddDays;
    } else if (isAlwaysOpen) {
      accentColor = const Color(0xFF22C55E); // Green
      statusBadge = 'BOOKS OPEN';
      primaryButtonText = pendingRequestsCount > 0
          ? 'Review Requests ($pendingRequestsCount)'
          : 'View Schedule';
      onPrimaryTap = onReviewRequests;
      secondaryButtonText = 'Pause Inquiries';
      onSecondaryTap = () {
        ArtistDashboardRepository.pauseInquiries();
        onStatusChanged?.call();
      };
    } else {
      // Closed / Waitlist mode
      accentColor = const Color(0xFF8C9191); // Neutral grey
      statusBadge = 'BOOKS CLOSED';
      primaryButtonText = 'Plan a Book Drop';
      onPrimaryTap = onPlanDrop;
    }

    final bool hasDetails = title != null || description != null;

    return Container(
      key: const Key('books_status_card'),
      decoration: BoxDecoration(
        color: const Color(0xFF1A1C1C),
        borderRadius: BorderRadius.circular(AppRadius.radiusLg),
        border: Border.all(
          color: (!isClosed || isPaused || isDropScheduled) ? accentColor : const Color(0xFF282C2C),
          width: (!isClosed || isPaused || isDropScheduled) ? 1.5 : 1.0,
        ),
        boxShadow: [
          if (!isClosed || isPaused || isDropScheduled)
            BoxShadow(
              color: accentColor.withAlpha(20),
              blurRadius: 18,
              offset: const Offset(0, 4),
            ),
        ],
      ),
      child: Semantics(
        button: onOpenSettings != null,
        label: onOpenSettings != null
            ? 'Open booking settings, $statusBadge'
            : null,
        child: Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(AppRadius.radiusLg),
          child: InkWell(
            onTap: onOpenSettings,
            borderRadius: BorderRadius.circular(AppRadius.radiusLg),
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Top Row: Status badge & Chevron/Switch
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Row(
                        children: [
                          Container(
                            width: 10,
                            height: 10,
                            decoration: BoxDecoration(
                              color: accentColor,
                              shape: BoxShape.circle,
                              boxShadow: [
                                BoxShadow(
                                  color: accentColor.withAlpha(160),
                                  blurRadius: 6,
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          Flexible(
                            child: Text(
                              statusBadge,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: GoogleFonts.plusJakartaSans(
                                color: accentColor,
                                fontSize: 12,
                                fontWeight: FontWeight.w800,
                                letterSpacing: 1.2,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    Row(
                      children: [
                        if (onOpenSettings != null) ...[
                          const Icon(
                            AppIcons.chevronRight,
                            key: Key('books_status_chevron'),
                            color: Color(0xFF8C9191),
                            size: 20,
                          ),
                          const SizedBox(width: 6),
                        ],
                        // Main switch for backwards-compatible test assertions
                        FlashSwitch(
                          key: const Key('books_status_switch'),
                          semanticLabel: 'Toggle books open or closed',
                          value: payoutsReady &&
                              schedule.isBooksOpen &&
                              !isPaused,
                          onChanged: (val) {
                            if (!val) {
                              ArtistDashboardRepository.closeBooks();
                              onStatusChanged?.call();
                            } else if (!payoutsReady) {
                              _openStripeGate(
                                context,
                                onReadyAction:
                                    ArtistDashboardRepository.openBooksPublicly,
                              );
                            } else {
                              ArtistDashboardRepository.openBooksPublicly();
                              onStatusChanged?.call();
                            }
                          },
                        ),
                      ],
                    ),
                  ],
                ),
                if (hasDetails) ...[
                  const SizedBox(height: 12),
                  if (title != null)
                    Text(
                      title,
                      style: GoogleFonts.plusJakartaSans(
                        color: Colors.white,
                        fontSize: 20,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  if (title != null && description != null) const SizedBox(height: 4),
                  if (description != null)
                    Text(
                      description,
                      style: GoogleFonts.plusJakartaSans(
                        color: const Color(0xFFB0B6B6),
                        fontSize: 12.5,
                        height: 1.4,
                      ),
                    ),
                  const SizedBox(height: 16),
                ] else
                  const SizedBox(height: 16),

                // Action Buttons
                Row(
                  children: [
                    Expanded(
                      child: AppButtons.primaryCTA(
                        key: const Key('books_status_primary_cta'),
                        onPressed: onPrimaryTap ?? () {},
                        text: primaryButtonText,
                        backgroundColor: accentColor,
                        foregroundColor: accentColor == const Color(0xFFEEC200) ||
                                accentColor == const Color(0xFF22C55E)
                            ? const Color(0xFF121414)
                            : Colors.white,
                      ),
                    ),
                    if (secondaryButtonText != null) ...[
                      const SizedBox(width: 10),
                      Expanded(
                        child: AppButtons.secondaryCTA(
                          key: const Key('books_status_secondary_cta'),
                          onPressed: onSecondaryTap ?? () {},
                          text: secondaryButtonText,
                          borderColor: const Color(0xFF383C3C),
                          foregroundColor: Colors.white,
                        ),
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

  String _formatLaunchDateTime(DateTime dt) {
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'
    ];
    final h = dt.hour == 0 ? 12 : (dt.hour > 12 ? dt.hour - 12 : dt.hour);
    final m = dt.minute.toString().padLeft(2, '0');
    final p = dt.hour >= 12 ? 'PM' : 'AM';
    return '${months[dt.month - 1]} ${dt.day} at $h:$m $p';
  }
}
