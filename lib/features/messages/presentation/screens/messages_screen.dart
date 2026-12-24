import 'dart:async';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../../../core/mock/mock_data_config.dart';
import '../../../../core/utils/keyboard_focus_recovery.dart';
import '../../../../providers/app_providers.dart';
import '../../../../repositories/artist_dashboard_repository.dart';
import '../../../../models/waitlist_entry.dart';
import '../../../../services/booking_sync_service.dart';
import '../../../../theme/app_radius.dart';
import '../../../../theme/app_spacing.dart';
import '../../../../theme/app_theme.dart';
import '../../../../widgets/client_empty_state.dart';
import '../../../../widgets/flash_tab_header.dart';
import '../../../referrals/domain/models/client_referral_summary.dart';
import '../../../referrals/presentation/widgets/messages_referral_promo_card.dart';
import '../../domain/models/message_thread.dart';
import '../widgets/message_thread_tile.dart';
import '../widgets/vip_waitlist_invitation_card.dart';
import 'package:flash_ink/theme/app_icons.dart';

/// MessagesScreen:
/// Main inbox view displaying direct message threads with tattoo artists.
class MessagesScreen extends StatefulWidget {
  final List<MessageThread>? mockThreads;
  final bool? showBackButton;
  final VoidCallback? onBack;
  final bool isArtistView;
  final String? currentUidOverride;
  final FirebaseFirestore? firestore;
  final ClientReferralSummary? referralSummaryOverride;

  const MessagesScreen({
    super.key,
    this.mockThreads,
    this.showBackButton,
    this.onBack,
    this.isArtistView = false,
    this.currentUidOverride,
    this.firestore,
    this.referralSummaryOverride,
  });

  @override
  State<MessagesScreen> createState() => _MessagesScreenState();
}

class _MessagesScreenState extends State<MessagesScreen> {
  final _searchController = TextEditingController();
  final _searchFocusNode = FocusNode();
  String _query = '';

  String get _resolvedUid =>
      widget.currentUidOverride ?? BookingSyncService.resolveCurrentUid('');

  List<MessageThread> get _threads {
    if (widget.mockThreads != null) return widget.mockThreads!;
    return widget.isArtistView
        ? MessageThread.threadsForArtist(_resolvedUid)
        : MessageThread.threadsForClient(_resolvedUid);
  }

  @override
  void initState() {
    super.initState();
    MessageThread.unreadUpdateNotifier.addListener(_onUnreadUpdate);
    _attachListenerAndHydrate();
    unawaited(KeyboardFocusRecovery.ensureWindowReadyForInput());
  }

  @override
  void didUpdateWidget(covariant MessagesScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.currentUidOverride != widget.currentUidOverride ||
        oldWidget.isArtistView != widget.isArtistView ||
        !identical(oldWidget.firestore, widget.firestore) ||
        oldWidget.mockThreads != widget.mockThreads) {
      _attachListenerAndHydrate();
    }
  }

  void _attachListenerAndHydrate() {
    if (widget.mockThreads == null &&
        !MockDataConfig.isEnabled &&
        (BookingSyncService.enableCloudWrites || widget.firestore != null)) {
      final uid = _resolvedUid;
      if (uid.isNotEmpty) {
        BookingSyncService.ensureUserChatsListener(
          uid,
          firestore: widget.firestore,
        );
        if (widget.isArtistView) {
          BookingSyncService.hydrateArtistDataFromCloud(
            uid,
            firestore: widget.firestore,
          );
        } else {
          BookingSyncService.hydrateClientDataFromCloud(
            uid,
            firestore: widget.firestore,
          );
        }
      }
    }
  }

  void _ensureSearchKeyboardVisible() {
    final isKeyboardVisible =
        mounted && MediaQuery.viewInsetsOf(context).bottom > 0;
    if (!isKeyboardVisible) {
      unawaited(KeyboardFocusRecovery.ensureWindowReadyForInput());
    }
    if (!_searchFocusNode.hasFocus) {
      _searchFocusNode.requestFocus();
      return;
    }
    if (!isKeyboardVisible) {
      final editableState = _searchFocusNode.context
          ?.findAncestorStateOfType<EditableTextState>();
      editableState?.requestKeyboard();
      SystemChannels.textInput.invokeMethod<void>('TextInput.show');
    }
  }

  void _dismissKeyboard() {
    final isKeyboardVisible =
        mounted && MediaQuery.viewInsetsOf(context).bottom > 0;
    final hadFocus = _searchFocusNode.hasFocus ||
        FocusManager.instance.primaryFocus != null;
    if (_searchFocusNode.hasFocus) {
      _searchFocusNode.unfocus();
    }
    FocusManager.instance.primaryFocus?.unfocus();
    if (mounted) {
      FocusScope.of(context).unfocus();
    }
    if (hadFocus || isKeyboardVisible) {
      SystemChannels.textInput.invokeMethod<void>('TextInput.hide');
    }
  }

  void _onUnreadUpdate() {
    if (!mounted) return;
    if (WidgetsBinding.instance.schedulerPhase == SchedulerPhase.persistentCallbacks) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() {});
      });
    } else {
      setState(() {});
    }
  }

  @override
  void deactivate() {
    if (_searchFocusNode.hasFocus) {
      _searchFocusNode.unfocus();
      SystemChannels.textInput.invokeMethod<void>('TextInput.hide');
    }
    super.deactivate();
  }

  @override
  void dispose() {
    MessageThread.unreadUpdateNotifier.removeListener(_onUnreadUpdate);
    _searchFocusNode.unfocus();
    _searchFocusNode.dispose();
    _searchController.dispose();
    super.dispose();
  }

  List<MessageThread> get _filteredThreads {
    if (_query.isEmpty) return _threads;
    final lower = _query.toLowerCase();
    return _threads.where((t) {
      return t.artistName.toLowerCase().contains(lower) ||
          (t.clientName?.toLowerCase().contains(lower) ?? false) ||
          t.studioName.toLowerCase().contains(lower) ||
          (t.flashTitleContext?.toLowerCase().contains(lower) ?? false) ||
          t.lastMessage.toLowerCase().contains(lower);
    }).toList();
  }

  int get _totalUnreadCount {
    return _threads.fold(
      0,
      (total, t) => total + t.unreadCountFor(isArtistView: widget.isArtistView),
    );
  }

  Widget _buildReferralPromoCard(BuildContext context) {
    if (widget.referralSummaryOverride != null) {
      return MessagesReferralPromoCard(
        summary: widget.referralSummaryOverride!,
      );
    }

    var hasProviderScope = false;
    try {
      ProviderScope.containerOf(context, listen: false);
      hasProviderScope = true;
    } catch (_) {}

    if (hasProviderScope) {
      return Consumer(
        builder: (context, ref, _) {
          final profile = ref.watch(currentUserProfileProvider).asData?.value;
          return MessagesReferralPromoCard(
            summary: ClientReferralSummary.fromUserProfile(profile),
          );
        },
      );
    }

    return MessagesReferralPromoCard(
      summary: ClientReferralSummary.fromUserProfile(null),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).padding.bottom;
    final filtered = _filteredThreads;
    final showReferralPromo = !widget.isArtistView && _query.trim().isEmpty;
    final shouldShowBackButton =
        widget.showBackButton ??
        (widget.onBack != null || Navigator.canPop(context));

    return PopScope(
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) _dismissKeyboard();
      },
      child: Scaffold(
        backgroundColor: AppTheme.onyxBackground,
        body: SafeArea(
          bottom: false,
          child: Column(
            children: [
              FlashTabHeader(
                leading: shouldShowBackButton
                    ? IconButton(
                        key: const Key('messages_back_button'),
                        onPressed: () {
                          _dismissKeyboard();
                          if (widget.onBack != null) {
                            widget.onBack!();
                          } else {
                            Navigator.maybePop(context);
                          }
                        },
                        icon: const Icon(
                          AppIcons.chevronLeft,
                          color: AppTheme.textPrimary,
                          size: 20,
                        ),
                        constraints: const BoxConstraints(
                          minWidth: 48,
                          minHeight: 48,
                        ),
                        tooltip: 'Back',
                      )
                    : null,
              title: 'Messages',
              titleAccessory: _totalUnreadCount > 0
                  ? Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: AppTheme.gold,
                        borderRadius:
                            BorderRadius.circular(AppRadius.radiusFull),
                      ),
                      child: Text(
                        '$_totalUnreadCount NEW',
                        style: GoogleFonts.plusJakartaSans(
                          color: AppTheme.onyxBackground,
                          fontSize: 10,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                    )
                  : null,
            ),

            // Standardized Search Input
            Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.screenGutter,
                vertical: AppSpacing.spaceXs,
              ),
              child: Container(
                constraints: const BoxConstraints(minHeight: 48),
                decoration: BoxDecoration(
                  color: AppTheme.cardBackground,
                  borderRadius: BorderRadius.circular(AppRadius.radiusFull),
                  border: Border.all(color: AppTheme.cardBorder, width: 1.2),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    const Padding(
                      padding: EdgeInsets.only(left: 14, right: 10),
                      child: Icon(AppIcons.search, color: AppTheme.navInactive, size: 20),
                    ),
                    Expanded(
                      child: TextFieldTapRegion(
                        child: GestureDetector(
                          key: const Key('messages_search_tap_area'),
                          behavior: HitTestBehavior.opaque,
                          excludeFromSemantics: true,
                          onTap: _ensureSearchKeyboardVisible,
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(minHeight: 48),
                            child: Center(
                              heightFactor: 1.0,
                              child: TextField(
                                controller: _searchController,
                                focusNode: _searchFocusNode,
                                onTap: _ensureSearchKeyboardVisible,
                                onTapOutside: (_) => _dismissKeyboard(),
                                textAlignVertical: TextAlignVertical.center,
                                onChanged: (val) {
                                  setState(() {
                                    _query = val;
                                  });
                                },
                                style: GoogleFonts.plusJakartaSans(
                                  color: AppTheme.textPrimary,
                                  fontSize: 14,
                                  height: 1.2,
                                ).copyWith(
                                  leadingDistribution:
                                      TextLeadingDistribution.even,
                                ),
                                decoration: InputDecoration(
                                  isCollapsed: true,
                                  hintText: 'Search conversations...',
                                  hintStyle: GoogleFonts.plusJakartaSans(
                                    color: AppTheme.navInactive,
                                    fontSize: 14,
                                    height: 1.2,
                                  ).copyWith(
                                    leadingDistribution:
                                        TextLeadingDistribution.even,
                                  ),
                                  border: InputBorder.none,
                                  enabledBorder: InputBorder.none,
                                  focusedBorder: InputBorder.none,
                                  disabledBorder: InputBorder.none,
                                  contentPadding: const EdgeInsets.fromLTRB(
                                    0,
                                    16,
                                    16,
                                    16,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 10),

            // Exclusive VIP Waitlist Early Access Invitation Card (Client Mode only)
            if (!widget.isArtistView)
              Builder(
                builder: (context) {
                  final schedule = ArtistDashboardRepository.booksSchedule;
                  final invites = ArtistDashboardRepository.waitlistEntries
                      .where((e) => e.status == WaitlistStatus.earlyAccessSent)
                      .toList();
                  if (schedule.isEarlyAccessActive && invites.isNotEmpty) {
                    return VipWaitlistInvitationCard(entry: invites.first);
                  }
                  return const SizedBox.shrink();
                },
              ),

            // Threads List
            Expanded(
              child: GestureDetector(
                behavior: HitTestBehavior.translucent,
                excludeFromSemantics: true,
                onTap: () {
                  if (_searchFocusNode.hasFocus ||
                      MediaQuery.viewInsetsOf(context).bottom > 0) {
                    _dismissKeyboard();
                  }
                },
                child: filtered.isEmpty
                    ? (showReferralPromo
                        ? CustomScrollView(
                            keyboardDismissBehavior:
                                ScrollViewKeyboardDismissBehavior.onDrag,
                            slivers: [
                              SliverPadding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: AppSpacing.screenGutter,
                                ),
                                sliver: SliverToBoxAdapter(
                                  child: _buildReferralPromoCard(context),
                                ),
                              ),
                              const SliverFillRemaining(
                                hasScrollBody: false,
                                child: ClientEmptyState(
                                  icon: AppIcons.chat,
                                  title: 'No Conversations Yet',
                                  subtitle:
                                      'When you book an appointment or message an artist, your conversations will appear here.',
                                ),
                              ),
                            ],
                          )
                        : ClientEmptyState(
                            icon: _query.trim().isEmpty
                                ? AppIcons.chat
                                : AppIcons.searchOff,
                            title: _query.trim().isEmpty
                                ? 'No Conversations Yet'
                                : 'No Conversations Found',
                            subtitle: _query.trim().isEmpty
                                ? (widget.isArtistView
                                    ? 'Confirmed bookings and approved custom requests will open direct message threads here.'
                                    : 'When you book an appointment or message an artist, your conversations will appear here.')
                                : 'No messages match "$_query". Try a different search.',
                          ))
                    : ListView.builder(
                        keyboardDismissBehavior:
                            ScrollViewKeyboardDismissBehavior.onDrag,
                        padding: EdgeInsets.fromLTRB(
                          AppSpacing.screenGutter,
                          0,
                          AppSpacing.screenGutter,
                          AppSpacing.spaceXxl +
                              AppTheme.navBarHeight +
                              bottomInset,
                        ),
                        itemCount:
                            filtered.length + (showReferralPromo ? 1 : 0),
                        itemBuilder: (context, index) {
                          if (showReferralPromo && index == 0) {
                            return _buildReferralPromoCard(context);
                          }
                          final threadIndex =
                              showReferralPromo ? index - 1 : index;
                          return MessageThreadTile(
                            thread: filtered[threadIndex],
                            isArtistView: widget.isArtistView,
                            firestore: widget.firestore,
                          );
                        },
                      ),
              ),
            ),
          ],
        ),
      ),
      ),
    );
  }
}
