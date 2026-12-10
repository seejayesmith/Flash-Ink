import 'dart:async';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:image_picker/image_picker.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../../../core/mock/mock_data_config.dart';
import '../../../../models/artist_dashboard/artist_books_schedule.dart';
import '../../../../models/user.dart';
import '../../../../providers/app_providers.dart';
import '../../../../repositories/artist_dashboard_repository.dart';
import '../../../../screens/booking/touch_up_booking_screen.dart';
import '../../../../services/booking_sync_service.dart';
import '../../../../services/chat_service.dart';
import '../../../../services/scheduling/touch_up_eligibility.dart';
import '../../../../services/touch_up_service.dart';
import '../../../../theme/app_radius.dart';
import '../../../../theme/app_spacing.dart';
import '../../../../theme/app_theme.dart';
import '../../../../widgets/adaptive_glass_container.dart';
import '../../../../widgets/flash_image.dart';
import '../../../../widgets/flash_snack_bar.dart';
import '../../../../widgets/keyboard_collapse_button.dart';
import '../../../../widgets/user_avatar.dart';
import '../../../appointments/domain/models/appointment_item.dart';
import '../../../referrals/domain/models/client_referral_summary.dart';
import '../../../referrals/presentation/widgets/chat_referral_prompt_card.dart';
import '../../domain/models/message_thread.dart';
import '../widgets/booking_receipt_message_tile.dart';
import '../widgets/proposal_options_message_tile.dart';

/// Interactive conversation screen for chatting directly between a client and a tattoo artist.
class ChatConversationScreen extends StatefulWidget {
  final MessageThread thread;
  final bool isArtistView;
  final ArtistBooksSchedule? artistScheduleOverride;
  final List<ClientAppointment>? allAppointmentsOverride;
  final DateTime? nowOverride;
  final TouchUpService? touchUpService;
  final FirebaseFirestore? firestore;
  final ClientReferralSummary? referralSummaryOverride;

  const ChatConversationScreen({
    super.key,
    required this.thread,
    this.isArtistView = false,
    this.artistScheduleOverride,
    this.allAppointmentsOverride,
    this.nowOverride,
    this.touchUpService,
    this.firestore,
    this.referralSummaryOverride,
  });

  @override
  State<ChatConversationScreen> createState() => _ChatConversationScreenState();
}

class _ChatConversationScreenState extends State<ChatConversationScreen> {
  final _textController = TextEditingController();
  final _messageFocusNode = FocusNode();
  final _scrollController = ScrollController();
  final _imagePicker = ImagePicker();
  late List<ChatMessage> _messages;
  late MessageThread _thread;
  final Map<String, Uint8List> _localAttachmentBytes = {};
  final Object _openThreadToken = Object();
  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? _messagesSub;
  bool _isUploadingAttachment = false;
  bool _hasDraftText = false;
  bool _dismissedReferralCard = false;

  @override
  void initState() {
    super.initState();
    _thread = widget.thread;
    _messages = List.from(widget.thread.messages);
    MessageThread.activeOpenThreadId = _thread.id;
    MessageThread.activeOpenThreadIsArtistView = widget.isArtistView;
    MessageThread.activeOpenThreadToken = _openThreadToken;

    _messageFocusNode.addListener(_onFocusChange);
    _textController.addListener(_onTextChanged);
    MessageThread.unreadUpdateNotifier.addListener(_onThreadStoreUpdated);
    ClientAppointment.appointmentsUpdateNotifier
        .addListener(_onAppointmentsUpdated);

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      BookingSyncService.markThreadAsRead(
        threadId: _thread.id,
        isArtistView: widget.isArtistView,
        legacyThreadIds: _thread.mergedLegacyIds,
        seenThrough: _latestVisibleTimestamp(),
        firestore: widget.firestore,
      );
    });
    _startThreadMessagesListener(_thread.id);
    _backfillSenderAvatarIfNeeded();
  }

  DateTime? _latestVisibleTimestamp([List<ChatMessage>? msgs]) {
    final list = msgs ?? _messages;
    DateTime? latest;
    for (final m in list) {
      if (latest == null || m.timestamp.isAfter(latest)) {
        latest = m.timestamp;
      }
    }
    return latest;
  }

  /// Generates a monotonic message timestamp safe under cross-device clock skew:
  /// if the other participant's device clock was ahead of ours, our reply still
  /// sorts chronologically after the message we just read.
  DateTime _nextMonotonicTimestamp() {
    final now = DateTime.now();
    final latest = _latestVisibleTimestamp();
    if (latest != null && !now.isAfter(latest)) {
      return latest.add(const Duration(milliseconds: 1));
    }
    return now;
  }

  static bool _messagesDiffer(List<ChatMessage> a, List<ChatMessage> b) {
    if (a.length != b.length) return true;
    for (int i = 0; i < a.length; i++) {
      final ma = a[i];
      final mb = b[i];
      if (ma.id != mb.id ||
          ma.text != mb.text ||
          ma.selectedProposalIndex != mb.selectedProposalIndex ||
          ma.attachmentUrl != mb.attachmentUrl ||
          ma.timestamp != mb.timestamp) {
        return true;
      }
    }
    return false;
  }

  void _startThreadMessagesListener(String threadId) {
    _messagesSub?.cancel();
    _messagesSub = BookingSyncService.listenToThreadMessages(
      threadId,
      firestore: widget.firestore,
      onMessages: (remoteMsgs) {
        if (!mounted || remoteMsgs.isEmpty) return;
        final prevIds = _messages.map((m) => m.id).toSet();
        final merged = MessageThread.mergeMessages(_messages, remoteMsgs);
        if (!_messagesDiffer(_messages, merged)) return;

        final hasNewFromOther = remoteMsgs.any(
          (m) =>
              !prevIds.contains(m.id) &&
              (widget.isArtistView ? !m.isFromArtist : m.isFromArtist),
        );
        final latest = merged.last;
        final nextLastTime = latest.timestamp.isAfter(_thread.lastMessageTime)
            ? latest.timestamp
            : _thread.lastMessageTime;
        final nextLastPreview =
            latest.timestamp.isAfter(_thread.lastMessageTime) ||
                    _thread.lastMessage.trim().isEmpty
                ? latest.previewText
                : _thread.lastMessage;
        final updated = _thread.copyWith(
          messages: merged,
          lastMessage: nextLastPreview,
          lastMessageTime: nextLastTime,
        );

        // Sync back into activeThreads so inbox preview & message state stay current.
        final active = MessageThread.activeThreads;
        final idx = active.indexWhere(
          (t) => t.id == updated.id || t.mergedLegacyIds.contains(updated.id),
        );
        if (idx != -1) {
          active[idx] = active[idx].copyWith(
            messages: merged,
            lastMessage: nextLastPreview,
            lastMessageTime: nextLastTime,
          );
        }

        final grew = merged.length > _messages.length;
        setState(() {
          _thread = updated;
          _messages = merged;
        });
        if (idx != -1) {
          MessageThread.unreadUpdateNotifier.value++;
        }
        if (grew) {
          _scrollToBottom();
        }
        if (hasNewFromOther ||
            updated.unreadCountFor(isArtistView: widget.isArtistView) > 0) {
          BookingSyncService.markThreadAsRead(
            threadId: updated.id,
            isArtistView: widget.isArtistView,
            legacyThreadIds: updated.mergedLegacyIds,
            seenThrough: _latestVisibleTimestamp(merged),
            firestore: widget.firestore,
          );
        }
      },
    );
  }

  void _onThreadStoreUpdated() {
    if (!mounted) return;
    final latest = MessageThread.findExistingThread(
      threadId: _thread.id,
      clientId: _thread.clientId,
      artistId: _thread.artistId,
    );
    if (latest == null) return;

    final mergedMsgs = MessageThread.mergeMessages(_messages, latest.messages);
    final grew = mergedMsgs.length > _messages.length;
    final msgsChanged = _messagesDiffer(_messages, mergedMsgs);
    final idChanged = latest.id != _thread.id;

    if (idChanged) {
      MessageThread.activeOpenThreadId = latest.id;
      MessageThread.activeOpenThreadToken = _openThreadToken;
      _startThreadMessagesListener(latest.id);
    }

    if (latest.unreadCountFor(isArtistView: widget.isArtistView) > 0) {
      BookingSyncService.markThreadAsRead(
        threadId: latest.id,
        isArtistView: widget.isArtistView,
        legacyThreadIds: latest.mergedLegacyIds,
        seenThrough: _latestVisibleTimestamp(mergedMsgs),
        firestore: widget.firestore,
      );
    }

    void applyUpdate() {
      if (!mounted) return;
      final refreshed = MessageThread.findExistingThread(
            threadId: latest.id,
            clientId: latest.clientId,
            artistId: latest.artistId,
          ) ??
          latest;
      setState(() {
        _thread = refreshed.copyWith(messages: mergedMsgs);
        _messages = mergedMsgs;
      });
      if (grew) {
        _scrollToBottom();
      }
    }

    if (msgsChanged ||
        idChanged ||
        latest.artistAvatar != _thread.artistAvatar ||
        latest.clientAvatar != _thread.clientAvatar ||
        latest.lastMessage != _thread.lastMessage) {
      if (WidgetsBinding.instance.schedulerPhase ==
          SchedulerPhase.persistentCallbacks) {
        WidgetsBinding.instance.addPostFrameCallback((_) => applyUpdate());
      } else {
        applyUpdate();
      }
    }
  }

  void _onAppointmentsUpdated() {
    if (mounted) setState(() {});
  }

  @override
  void didUpdateWidget(covariant ChatConversationScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.thread != widget.thread ||
        oldWidget.isArtistView != widget.isArtistView) {
      _thread = widget.thread;
      _messages = List.from(widget.thread.messages);
      MessageThread.activeOpenThreadId = _thread.id;
      MessageThread.activeOpenThreadIsArtistView = widget.isArtistView;
      MessageThread.activeOpenThreadToken = _openThreadToken;
      _startThreadMessagesListener(_thread.id);
      BookingSyncService.markThreadAsRead(
        threadId: _thread.id,
        isArtistView: widget.isArtistView,
        legacyThreadIds: _thread.mergedLegacyIds,
        seenThrough: _latestVisibleTimestamp(),
        firestore: widget.firestore,
      );
      _backfillSenderAvatarIfNeeded();
    }
  }

  void _onFocusChange() {
    if (mounted) {
      setState(() {});
    }
  }

  void _onTextChanged() {
    final hasText = _textController.text.trim().isNotEmpty;
    if (hasText != _hasDraftText && mounted) {
      setState(() => _hasDraftText = hasText);
    }
  }

  void _dismissKeyboard() {
    _messageFocusNode.unfocus();
    FocusManager.instance.primaryFocus?.unfocus();
    if (mounted) {
      FocusScope.of(context).unfocus();
    }
    SystemChannels.textInput.invokeMethod<void>('TextInput.hide');
  }

  Future<void> _backfillSenderAvatarIfNeeded() async {
    if (MockDataConfig.isEnabled) return;
    final needsClientAvatar =
        !widget.isArtistView && !UserAvatar.isValidUrl(_thread.clientAvatar);
    final needsArtistAvatar =
        widget.isArtistView && !UserAvatar.isValidUrl(_thread.artistAvatar);
    if (!needsClientAvatar && !needsArtistAvatar) return;

    final resolvedPhoto = await BookingSyncService.resolveCurrentUserPhotoUrl(
      firestore: widget.firestore,
    );
    if (resolvedPhoto.isEmpty || !mounted) return;

    final updated = needsClientAvatar
        ? _thread.copyWith(clientAvatar: resolvedPhoto)
        : _thread.copyWith(artistAvatar: resolvedPhoto);
    _updateActiveThread(updated);

    BookingSyncService.syncChatAvatarOnly(
      threadId: updated.id,
      clientAvatar: needsClientAvatar ? resolvedPhoto : null,
      artistAvatar: needsArtistAvatar ? resolvedPhoto : null,
      firestore: widget.firestore,
    );
  }

  void _updateActiveThread(MessageThread updated) {
    final threads = MessageThread.activeThreads;
    final idx = threads.indexWhere((t) => t.id == updated.id);
    if (idx != -1) {
      threads[idx] = updated;
      MessageThread.unreadUpdateNotifier.value++;
    }
    if (mounted) {
      setState(() {
        _thread = updated;
      });
    }
  }

  @override
  void deactivate() {
    _messageFocusNode.unfocus();
    FocusManager.instance.primaryFocus?.unfocus();
    SystemChannels.textInput.invokeMethod<void>('TextInput.hide');
    super.deactivate();
  }

  @override
  void dispose() {
    _messagesSub?.cancel();
    if (identical(MessageThread.activeOpenThreadToken, _openThreadToken)) {
      MessageThread.activeOpenThreadId = null;
      MessageThread.activeOpenThreadToken = null;
    }
    MessageThread.unreadUpdateNotifier.removeListener(_onThreadStoreUpdated);
    ClientAppointment.appointmentsUpdateNotifier
        .removeListener(_onAppointmentsUpdated);
    _messageFocusNode.removeListener(_onFocusChange);
    _textController.removeListener(_onTextChanged);
    _messageFocusNode.unfocus();
    SystemChannels.textInput.invokeMethod<void>('TextInput.hide');
    _messageFocusNode.dispose();
    _textController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _sendMessage() {
    final text = _textController.text.trim();
    if (text.isEmpty) return;

    final senderId = BookingSyncService.resolveCurrentUid(
      widget.isArtistView ? _thread.artistId : 'client_user',
    );
    final newMessage = ChatMessage(
      id: MessageThread.generateMessageId('msg'),
      senderId: senderId,
      senderName: widget.isArtistView ? _thread.artistName : 'You',
      text: text,
      timestamp: _nextMonotonicTimestamp(),
      isFromArtist: widget.isArtistView,
    );

    setState(() {
      _messages.add(newMessage);
    });
    BookingSyncService.appendAndSyncChatMessage(
      threadId: _thread.id,
      message: newMessage,
      firestore: widget.firestore,
    );

    _textController.clear();
    _dismissKeyboard();
    _scrollToBottom();
  }

  void _scrollToBottom() {
    Future.delayed(const Duration(milliseconds: 100), () {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeOut,
        );
      }
    });
  }

  List<ClientAppointment> _completedTattoosWithArtist() {
    return TouchUpEligibilityService.findCompletedTattoosForArtist(
      artistId: _thread.artistId,
      artistName: _thread.artistName,
      appointments: widget.allAppointmentsOverride,
    );
  }

  Future<void> _handleChatTouchUpRequest() async {
    _dismissKeyboard();
    final completed = _completedTattoosWithArtist();
    if (completed.isEmpty) {
      FlashSnackBar.showInfo(
        context,
        'Self-booked touch-ups unlock once you have a completed tattoo with ${_thread.artistName}.',
      );
      return;
    }

    ArtistBooksSchedule schedule =
        widget.artistScheduleOverride ?? ArtistDashboardRepository.booksSchedule;
    if (widget.artistScheduleOverride == null && _thread.artistId.isNotEmpty) {
      final fetched = await BookingSyncService.fetchArtistScheduleFromCloud(
        _thread.artistId,
      );
      if (fetched != null) schedule = fetched;
    }
    if (!mounted) return;

    if (completed.length == 1) {
      await _processTouchUpForTattoo(completed.first, schedule);
      return;
    }

    // Client has 2+ completed tattoos with this artist -> show picker sheet.
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) {
        return AdaptiveGlassContainer.bottomSheet(
          key: const Key('chat_touch_up_tattoo_picker'),
          glassEnabled: false,
          androidSurfaceColor: AppTheme.onyxContainer,
          selectedBorderColor: AppTheme.goldBorder,
          unselectedBorderColor: AppTheme.goldBorder,
          topRadius: AppRadius.radiusSheet,
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 38,
                    height: 4,
                    decoration: BoxDecoration(
                      color: AppTheme.darkBorder,
                      borderRadius: BorderRadius.circular(AppRadius.dragHandle),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  'Select Tattoo for Touch-up',
                  style: GoogleFonts.plusJakartaSans(
                    color: AppTheme.textPrimary,
                    fontSize: 17,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'Choose which completed tattoo with ${_thread.artistName} needs a touch-up.',
                  style: GoogleFonts.plusJakartaSans(
                    color: AppTheme.navInactive,
                    fontSize: 12.5,
                  ),
                ),
                const SizedBox(height: 14),
                ...completed.map((tattoo) {
                  final eligibility = TouchUpEligibilityService.evaluate(
                    originalAppointment: tattoo,
                    schedule: schedule,
                    allClientAppointments: widget.allAppointmentsOverride,
                    now: widget.nowOverride,
                  );
                  final badgeText = eligibility.isEligible
                      ? (eligibility.isFree
                          ? 'Eligible • Free'
                          : 'Eligible • \$${eligibility.feeDollars}')
                      : (eligibility.status ==
                                  TouchUpEligibilityStatus.tooEarlyToHeal &&
                              eligibility.availableAfter != null
                          ? 'After ${TouchUpEligibilityService.formatShortDate(eligibility.availableAfter!)}'
                          : 'Message in Chat');

                  return Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Semantics(
                      button: true,
                      excludeSemantics: true,
                      label:
                          '${tattoo.flashTitle}, ${TouchUpEligibilityService.formatShortDate(tattoo.dateTime)}, ${tattoo.placement}, $badgeText',
                      child: InkWell(
                        key: Key('touch_up_picker_item_${tattoo.id}'),
                        borderRadius: BorderRadius.circular(AppRadius.radiusMd),
                        onTap: () {
                          Navigator.pop(sheetContext);
                          _processTouchUpForTattoo(tattoo, schedule);
                        },
                        child: Container(
                          constraints: const BoxConstraints(minHeight: 48),
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: AppTheme.cardBackground,
                            borderRadius:
                                BorderRadius.circular(AppRadius.radiusMd),
                            border: Border.all(
                              color: eligibility.isEligible
                                  ? AppTheme.goldBorder
                                  : AppTheme.darkBorder,
                            ),
                          ),
                          child: Row(
                            children: [
                              ClipRRect(
                                borderRadius:
                                    BorderRadius.circular(AppRadius.radiusSm),
                                child: SizedBox(
                                  width: 48,
                                  height: 48,
                                  child: FlashImage(
                                    urlOrPath: tattoo.flashImageUrl,
                                    fit: BoxFit.cover,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                flex: 2,
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      tattoo.flashTitle,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: GoogleFonts.plusJakartaSans(
                                        color: AppTheme.textPrimary,
                                        fontSize: 14,
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      '${TouchUpEligibilityService.formatShortDate(tattoo.dateTime)} • ${tattoo.placement}',
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: GoogleFonts.plusJakartaSans(
                                        color: AppTheme.navInactive,
                                        fontSize: 11.5,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 8),
                              Flexible(
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 4,
                                  ),
                                  decoration: BoxDecoration(
                                    color: eligibility.isEligible
                                        ? const Color(0xFF1E2E20)
                                        : AppTheme.onyxSurface,
                                    borderRadius:
                                        BorderRadius.circular(AppRadius.radiusSm),
                                    border: Border.all(
                                      color: eligibility.isEligible
                                          ? const Color(0xFF4ADE80)
                                          : AppTheme.darkBorder,
                                    ),
                                  ),
                                  child: Text(
                                    badgeText,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    textAlign: TextAlign.center,
                                    style: GoogleFonts.plusJakartaSans(
                                      color: eligibility.isEligible
                                          ? const Color(0xFF4ADE80)
                                          : AppTheme.navInactive,
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  );
                }),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _processTouchUpForTattoo(
    ClientAppointment tattoo,
    ArtistBooksSchedule schedule,
  ) async {
    final eligibility = TouchUpEligibilityService.evaluate(
      originalAppointment: tattoo,
      schedule: schedule,
      allClientAppointments: widget.allAppointmentsOverride,
      now: widget.nowOverride,
    );

    if (eligibility.isEligible) {
      final result = await Navigator.push<TouchUpBookingResult>(
        context,
        MaterialPageRoute(
          builder: (_) => TouchUpBookingScreen(
            originalAppointment: tattoo,
            initialSchedule: schedule,
            threadId: _thread.id,
            touchUpService: widget.touchUpService,
          ),
        ),
      );
      if (result != null && result.success && mounted) {
        final refreshed = MessageThread.activeThreads
            .where((t) => t.id == _thread.id)
            .firstOrNull;
        if (refreshed != null) {
          setState(() {
            _thread = refreshed;
            _messages = List.from(refreshed.messages);
          });
          _scrollToBottom();
        }
      }
      return;
    }

    if (!mounted) return;
    if (eligibility.shouldDirectToChat) {
      _textController.text =
          'Hi ${_thread.artistName}, could we schedule a touch-up for my "${tattoo.flashTitle}" piece?';
      _messageFocusNode.requestFocus();
    }
    FlashSnackBar.showInfo(
      context,
      eligibility.summary,
      duration: const Duration(seconds: 4),
    );
  }

  Future<void> _showAttachmentOptions() async {
    _dismissKeyboard();
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) {
        return AdaptiveGlassContainer.bottomSheet(
          glassEnabled: false,
          androidSurfaceColor: AppTheme.onyxSurface,
          topRadius: AppRadius.radiusSheet,
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: const Icon(Icons.photo_library_rounded, color: AppTheme.gold),
                title: Text(
                  'Photo Library',
                  style: GoogleFonts.plusJakartaSans(color: AppTheme.textPrimary),
                ),
                onTap: () {
                  Navigator.pop(sheetContext);
                  _pickImage(ImageSource.gallery);
                },
              ),
              ListTile(
                leading: const Icon(Icons.camera_alt_rounded, color: AppTheme.gold),
                title: Text(
                  'Camera',
                  style: GoogleFonts.plusJakartaSans(color: AppTheme.textPrimary),
                ),
                onTap: () {
                  Navigator.pop(sheetContext);
                  _pickImage(ImageSource.camera);
                },
              ),
              ListTile(
                leading: const Icon(Icons.insert_drive_file_rounded, color: AppTheme.gold),
                title: Text(
                  'Choose File (PDF, Docs)',
                  style: GoogleFonts.plusJakartaSans(color: AppTheme.textPrimary),
                ),
                onTap: () {
                  Navigator.pop(sheetContext);
                  _pickDocument();
                },
              ),
            ],
          ),
        );
      },
    );
  }

  Future<void> _pickImage(ImageSource source) async {
    try {
      final picked = await _imagePicker.pickImage(
        source: source,
        maxWidth: 2048,
        imageQuality: 85,
      );
      if (picked == null) return;
      final bytes = await picked.readAsBytes();
      await _uploadAndSendAttachment(
        bytes: bytes,
        fileName: picked.name,
        isImage: true,
        mimeType: ChatService.inferMimeType(picked.name),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not pick image: $e')),
      );
    }
  }

  Future<void> _pickDocument() async {
    try {
      final files = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['pdf', 'png', 'jpg', 'jpeg', 'webp', 'txt', 'doc', 'docx'],
      );
      if (files.isEmpty) return;
      final file = files.first;
      final bytes = await file.readAsBytes();
      final mimeType = ChatService.inferMimeType(file.name);
      await _uploadAndSendAttachment(
        bytes: bytes,
        fileName: file.name,
        isImage: mimeType.startsWith('image/'),
        mimeType: mimeType,
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not pick file: $e')),
      );
    }
  }

  Future<void> _uploadAndSendAttachment({
    required Uint8List bytes,
    required String fileName,
    required bool isImage,
    String? mimeType,
  }) async {
    const maxBytes = 15 * 1024 * 1024;
    if (bytes.length >= maxBytes) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Attachment must be smaller than 15 MB.')),
      );
      return;
    }

    setState(() => _isUploadingAttachment = true);
    final msgId = MessageThread.generateMessageId('msg');
    final senderId = BookingSyncService.resolveCurrentUid(
      widget.isArtistView ? _thread.artistId : 'client_user',
    );
    String attachmentUrl;
    try {
      attachmentUrl = await ChatService.uploadChatAttachment(
        threadId: _thread.id,
        bytes: bytes,
        fileName: fileName,
        contentType: mimeType,
        senderId: senderId,
      );
    } catch (_) {
      // Graceful fallback when running in offline/mock/test mode without Storage.
      attachmentUrl = 'local://$fileName';
    }

    if (!mounted) return;

    final caption = _textController.text.trim();
    final newMessage = ChatMessage(
      id: msgId,
      senderId: senderId,
      senderName: widget.isArtistView ? _thread.artistName : 'You',
      text: caption,
      timestamp: _nextMonotonicTimestamp(),
      isFromArtist: widget.isArtistView,
      type: isImage ? ChatMessageType.image : ChatMessageType.file,
      attachmentUrl: attachmentUrl,
      attachmentName: isImage ? 'Photo' : fileName,
      attachmentMimeType: mimeType,
      attachmentSizeBytes: bytes.length,
    );

    setState(() {
      _isUploadingAttachment = false;
      if (caption.isNotEmpty) {
        _textController.clear();
      }
      if (isImage) {
        _localAttachmentBytes[msgId] = bytes;
      }
      _messages.add(newMessage);
    });
    BookingSyncService.appendAndSyncChatMessage(
      threadId: _thread.id,
      message: newMessage,
      firestore: widget.firestore,
    );
    _scrollToBottom();
  }

  Future<void> _openFileAttachment(ChatMessage msg) async {
    final url = msg.attachmentUrl;
    if (url == null || url.isEmpty || url.startsWith('local://')) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('${msg.attachmentName ?? 'File'} saved locally in preview mode.')),
      );
      return;
    }
    final uri = Uri.tryParse(url);
    if (uri == null || !await launchUrl(uri, mode: LaunchMode.externalApplication)) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not open attachment URL.')),
      );
    }
  }

  void _openImagePreview(ChatMessage msg) {
    _dismissKeyboard();
    final localBytes = _localAttachmentBytes[msg.id];
    final url = msg.attachmentUrl;
    showDialog<void>(
      context: context,
      builder: (dialogContext) {
        return Dialog(
          backgroundColor: AppTheme.onyxBackground,
          insetPadding: const EdgeInsets.all(16),
          child: Stack(
            children: [
              InteractiveViewer(
                child: localBytes != null
                    ? Image.memory(localBytes, fit: BoxFit.contain)
                    : (url != null && !url.startsWith('local://'))
                        ? Image.network(url, fit: BoxFit.contain)
                        : const SizedBox(
                            height: 240,
                            child: Center(
                              child: Icon(Icons.broken_image_outlined, color: AppTheme.navInactive),
                            ),
                          ),
              ),
              Positioned(
                top: 8,
                right: 8,
                child: IconButton(
                  tooltip: 'Close image preview',
                  constraints: const BoxConstraints(
                    minWidth: 48,
                    minHeight: 48,
                  ),
                  icon: const Icon(Icons.close, color: AppTheme.textPrimary),
                  onPressed: () => Navigator.pop(dialogContext),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  String _formatFileSize(int? bytes) {
    if (bytes == null || bytes <= 0) return '';
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  Widget _buildImageAttachment(
    ChatMessage msg, {
    required bool isOutgoing,
    required bool hasCaption,
  }) {
    final localBytes = _localAttachmentBytes[msg.id];
    final url = msg.attachmentUrl;
    final radius = hasCaption
        ? const BorderRadius.only(
            topLeft: Radius.circular(17),
            topRight: Radius.circular(17),
          )
        : BorderRadius.only(
            topLeft: const Radius.circular(16),
            topRight: const Radius.circular(16),
            bottomLeft: Radius.circular(isOutgoing ? 16 : 6),
            bottomRight: Radius.circular(isOutgoing ? 6 : 16),
          );
    final imageSemanticsLabel = msg.text.trim().isNotEmpty
        ? 'View image attachment: ${msg.text.trim()}'
        : 'View image attachment';
    return Semantics(
      button: true,
      label: imageSemanticsLabel,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => _openImagePreview(msg),
        child: ClipRRect(
          borderRadius: radius,
          child: SizedBox(
            width: 224,
            height: 180,
            child: localBytes != null
                ? Image.memory(localBytes, fit: BoxFit.cover)
                : (url != null && url.isNotEmpty && !url.startsWith('local://'))
                    ? Image.network(
                        url,
                        fit: BoxFit.cover,
                        errorBuilder: (_, _, _) => _brokenImagePlaceholder(),
                      )
                    : _brokenImagePlaceholder(),
          ),
        ),
      ),
    );
  }

  Widget _brokenImagePlaceholder() {
    return Container(
      color: AppTheme.onyxSurface,
      child: const Center(
        child: Icon(Icons.image_outlined, color: AppTheme.navInactive, size: 32),
      ),
    );
  }

  Widget _buildFileAttachment(ChatMessage msg) {
    final sizeText = _formatFileSize(msg.attachmentSizeBytes);
    final fileName = msg.attachmentName ?? 'Attachment';
    final fileLabel = sizeText.isNotEmpty
        ? 'Open file $fileName, $sizeText'
        : 'Open file $fileName';
    return Semantics(
      button: true,
      excludeSemantics: true,
      label: fileLabel,
      child: InkWell(
        onTap: () => _openFileAttachment(msg),
        borderRadius: BorderRadius.circular(10),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
          child: Center(
            widthFactor: 1.0,
            heightFactor: 1.0,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: AppTheme.onyxSurface,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: AppTheme.cardBorder),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.insert_drive_file_rounded, color: AppTheme.gold, size: 22),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          fileName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.plusJakartaSans(
                            color: AppTheme.textPrimary,
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        if (sizeText.isNotEmpty)
                          Text(
                            sizeText,
                            style: GoogleFonts.plusJakartaSans(
                              color: AppTheme.navInactive,
                              fontSize: 10,
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 6),
                  const Icon(Icons.open_in_new_rounded, color: AppTheme.gold, size: 16),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  String _formatTime(DateTime dt) {
    final hour = dt.hour > 12 ? dt.hour - 12 : (dt.hour == 0 ? 12 : dt.hour);
    final minute = dt.minute.toString().padLeft(2, '0');
    final period = dt.hour >= 12 ? 'PM' : 'AM';
    return '$hour:$minute $period';
  }

  bool _isSameCalendarDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;

  String _formatDateDivider(DateTime dt) {
    final now = DateTime.now();
    if (_isSameCalendarDay(dt, now)) return 'Today';
    final yesterday = now.subtract(const Duration(days: 1));
    if (_isSameCalendarDay(dt, yesterday)) return 'Yesterday';
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    final month = months[dt.month - 1];
    return dt.year == now.year ? '$month ${dt.day}' : '$month ${dt.day}, ${dt.year}';
  }

  Widget _buildDateDivider(DateTime dt) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Center(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          decoration: BoxDecoration(
            color: AppTheme.onyxContainer,
            borderRadius: BorderRadius.circular(AppRadius.radiusFull),
            border: Border.all(color: AppTheme.darkBorder),
          ),
          child: Text(
            _formatDateDivider(dt),
            style: GoogleFonts.plusJakartaSans(
              color: AppTheme.navInactive,
              fontSize: 11,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
      ),
    );
  }

  int? _computeReferralAnchorIndex() {
    if (widget.isArtistView || _dismissedReferralCard) return null;
    final latestReceiptIndex = _messages.lastIndexWhere(
      (m) => m.type == ChatMessageType.receipt,
    );
    if (latestReceiptIndex == -1) return null;
    final nextIndex = latestReceiptIndex + 1;
    if (nextIndex < _messages.length &&
        _messages[nextIndex].isFromArtist &&
        _messages[nextIndex].type == ChatMessageType.text) {
      return nextIndex;
    }
    return latestReceiptIndex;
  }

  ClientReferralSummary _resolveReferralSummary(BuildContext context) {
    if (widget.referralSummaryOverride != null) {
      return widget.referralSummaryOverride!;
    }
    UserProfile? profile;
    try {
      final container = ProviderScope.containerOf(context, listen: false);
      profile = container.read(currentUserProfileProvider).asData?.value;
    } catch (_) {}
    return ClientReferralSummary.fromUserProfile(profile);
  }

  Widget _buildChatReferralCard(
    BuildContext context,
    ClientReferralSummary summary,
  ) {
    return ChatReferralPromptCard(
      summary: summary,
      onDismiss: () {
        setState(() {
          _dismissedReferralCard = true;
        });
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final headerTitle = widget.isArtistView
        ? (_thread.clientName?.isNotEmpty == true
            ? _thread.clientName!
            : 'Client Inquiry')
        : _thread.artistName;
    final headerSubtitle = widget.isArtistView
        ? (_thread.flashTitleContext ?? 'Direct Consultation')
        : _thread.studioName;
    final headerAvatarUrl = widget.isArtistView
        ? _thread.clientAvatar
        : _thread.artistAvatar;

    final referralAnchorIndex = _computeReferralAnchorIndex();
    final referralSummary = referralAnchorIndex != null
        ? _resolveReferralSummary(context)
        : null;
    final isKeyboardOpen = MediaQuery.viewInsetsOf(context).bottom > 0;

    return PopScope(
      onPopInvokedWithResult: (didPop, _) => _dismissKeyboard(),
      child: Scaffold(
        backgroundColor: AppTheme.onyxBackground,
        appBar: AppBar(
          backgroundColor: AppTheme.onyxSurface,
          elevation: 0,
          scrolledUnderElevation: 0,
          leading: IconButton(
            key: const Key('chat_back_button'),
            tooltip: 'Back',
            constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
            icon: const Icon(Icons.arrow_back, color: AppTheme.textPrimary),
            onPressed: () {
              _dismissKeyboard();
              Navigator.pop(context);
            },
          ),
          title: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(1.5),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(color: AppTheme.goldBorder, width: 1.5),
              ),
              child: UserAvatar(
                imageUrl: headerAvatarUrl,
                displayName: headerTitle,
                radius: 17.5,
                backgroundColor: AppTheme.onyxContainer,
                foregroundColor: AppTheme.gold,
                fallbackInitial: widget.isArtistView ? 'C' : 'A',
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    headerTitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.plusJakartaSans(
                      color: AppTheme.textPrimary,
                      fontSize: 15,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  Text(
                    headerSubtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.plusJakartaSans(
                      color: AppTheme.navInactive,
                      fontSize: 11,
                      fontWeight: FontWeight.normal,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
          actions: [
            if (!widget.isArtistView && _completedTattoosWithArtist().isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(right: 12),
                child: Center(
                  child: Semantics(
                    button: true,
                    excludeSemantics: true,
                    label: 'Book touch-up',
                    child: GestureDetector(
                      key: const Key('chat_book_touch_up_button'),
                      behavior: HitTestBehavior.opaque,
                      onTap: _handleChatTouchUpRequest,
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(
                          minWidth: 48,
                          minHeight: 48,
                        ),
                        child: Center(
                          widthFactor: 1.0,
                          heightFactor: 1.0,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 6,
                            ),
                            decoration: BoxDecoration(
                              color: const Color(0xFF332B14),
                              borderRadius:
                                  BorderRadius.circular(AppRadius.radiusFull),
                              border: Border.all(color: AppTheme.goldBorder),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(
                                  Icons.healing_outlined,
                                  color: AppTheme.gold,
                                  size: 14,
                                ),
                                const SizedBox(width: 4),
                                Text(
                                  'Touch-up',
                                  style: GoogleFonts.plusJakartaSans(
                                    color: AppTheme.gold,
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ],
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
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            // Messages List
            Expanded(
              child: GestureDetector(
                behavior: HitTestBehavior.translucent,
                excludeFromSemantics: true,
                onTap: _dismissKeyboard,
                child: ListView.builder(
                  controller: _scrollController,
                  keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                  padding: const EdgeInsets.symmetric(horizontal: AppSpacing.screenGutter, vertical: 12),
                  itemCount: _messages.length,
                  itemBuilder: (context, index) {
                    final msg = _messages[index];
                    final prevMsg = index > 0 ? _messages[index - 1] : null;
                    final isCardMessage = msg.type == ChatMessageType.receipt ||
                        msg.type == ChatMessageType.proposal;
                    final prevIsCard = prevMsg != null &&
                        (prevMsg.type == ChatMessageType.receipt ||
                            prevMsg.type == ChatMessageType.proposal);
                    final showDateDivider = !isCardMessage &&
                        (prevMsg == null ||
                            prevIsCard ||
                            !_isSameCalendarDay(prevMsg.timestamp, msg.timestamp));

                    if (msg.type == ChatMessageType.receipt) {
                      final receiptTile = BookingReceiptMessageTile(
                        message: msg,
                        thread: _thread,
                      );
                      if (index == referralAnchorIndex && referralSummary != null) {
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            receiptTile,
                            _buildChatReferralCard(context, referralSummary),
                          ],
                        );
                      }
                      return receiptTile;
                    }

                    if (msg.type == ChatMessageType.proposal) {
                      return ProposalOptionsMessageTile(
                        message: msg,
                        thread: _thread,
                        isArtistView: widget.isArtistView,
                        onProposalConfirmed: (result) {
                          setState(() {
                            _messages = _messages
                                .map(
                                  (m) => m.id == result.updatedProposal.id
                                      ? result.updatedProposal
                                      : m,
                                )
                                .toList()
                              ..add(result.receiptMessage);
                          });
                          _scrollToBottom();
                        },
                      );
                    }

                    final isOutgoing = widget.isArtistView
                        ? msg.isFromArtist
                        : !msg.isFromArtist;
                    final isPureImage =
                        msg.type == ChatMessageType.image && msg.text.isEmpty;
                    final isCaptionedImage =
                        msg.type == ChatMessageType.image && msg.text.isNotEmpty;

                    final bubbleRadius = BorderRadius.only(
                      topLeft: const Radius.circular(18),
                      topRight: const Radius.circular(18),
                      bottomLeft: Radius.circular(isOutgoing ? 18 : 5),
                      bottomRight: Radius.circular(isOutgoing ? 5 : 18),
                    );

                    final bubbleWidget = isPureImage
                        ? Container(
                            decoration: BoxDecoration(
                              borderRadius: bubbleRadius,
                              border: Border.all(
                                color: isOutgoing
                                    ? AppTheme.gold.withValues(alpha: 0.35)
                                    : AppTheme.cardBorder,
                                width: 1,
                              ),
                            ),
                            child: _buildImageAttachment(
                              msg,
                              isOutgoing: isOutgoing,
                              hasCaption: false,
                            ),
                          )
                        : Container(
                            constraints: BoxConstraints(
                              maxWidth: MediaQuery.of(context).size.width * 0.78,
                            ),
                            decoration: BoxDecoration(
                              color: isOutgoing
                                  ? const Color(0xFF332B14)
                                  : const Color(0xFF1F1F23),
                              borderRadius: bubbleRadius,
                              border: Border.all(
                                color: isOutgoing
                                    ? AppTheme.gold.withValues(alpha: 0.35)
                                    : Colors.white.withValues(alpha: 0.06),
                                width: 1,
                              ),
                            ),
                            child: Column(
                              crossAxisAlignment: isOutgoing
                                  ? CrossAxisAlignment.end
                                  : CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (isCaptionedImage)
                                  _buildImageAttachment(
                                    msg,
                                    isOutgoing: isOutgoing,
                                    hasCaption: true,
                                  ),
                                if (msg.type == ChatMessageType.file)
                                  Padding(
                                    padding: const EdgeInsets.fromLTRB(10, 10, 10, 10),
                                    child: _buildFileAttachment(msg),
                                  ),
                                if (msg.text.isNotEmpty)
                                  Padding(
                                    padding: EdgeInsets.fromLTRB(
                                      14,
                                      isCaptionedImage || msg.type == ChatMessageType.file
                                          ? 8
                                          : 10,
                                      14,
                                      10,
                                    ),
                                    child: Text(
                                      msg.text,
                                      style: GoogleFonts.plusJakartaSans(
                                        color: AppTheme.textPrimary,
                                        fontSize: 14.5,
                                        height: 1.4,
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          );

                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (showDateDivider) _buildDateDivider(msg.timestamp),
                        Align(
                          alignment: isOutgoing
                              ? Alignment.centerRight
                              : Alignment.centerLeft,
                          child: Padding(
                            padding: const EdgeInsets.only(bottom: 12),
                            child: Column(
                              crossAxisAlignment: isOutgoing
                                  ? CrossAxisAlignment.end
                                  : CrossAxisAlignment.start,
                              children: [
                                bubbleWidget,
                                const SizedBox(height: 4),
                                Padding(
                                  padding: const EdgeInsets.symmetric(horizontal: 4),
                                  child: Text(
                                    _formatTime(msg.timestamp),
                                    style: GoogleFonts.plusJakartaSans(
                                      color: AppTheme.navInactive,
                                      fontSize: 10,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        if (index == referralAnchorIndex && referralSummary != null)
                          _buildChatReferralCard(context, referralSummary),
                      ],
                    );
                  },
                ),
              ),
            ),

            // Message Input Bar
            Container(
              key: const Key('chat_message_input_bar'),
              padding: EdgeInsets.fromLTRB(
                AppSpacing.screenGutter,
                8,
                AppSpacing.screenGutter,
                isKeyboardOpen ? 8 : MediaQuery.paddingOf(context).bottom + 8,
              ),
              decoration: isKeyboardOpen
                  ? null
                  : const BoxDecoration(
                      color: AppTheme.onyxSurface,
                      border: Border(
                        top: BorderSide(color: AppTheme.darkBorder),
                      ),
                    ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(
                    child: Container(
                      key: const Key('chat_input_pill'),
                      constraints: const BoxConstraints(
                        minHeight: 48,
                        maxHeight: 112,
                      ),
                      decoration: BoxDecoration(
                        color: AppTheme.cardBackground,
                        borderRadius: BorderRadius.circular(24),
                        border: Border.all(color: AppTheme.cardBorder),
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          IconButton(
                            key: const Key('chat_attach_button'),
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(
                              minWidth: 48,
                              minHeight: 48,
                            ),
                            onPressed: _isUploadingAttachment
                                ? null
                                : _showAttachmentOptions,
                            icon: _isUploadingAttachment
                                ? const SizedBox(
                                    width: 18,
                                    height: 18,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: AppTheme.gold,
                                    ),
                                  )
                                : const Icon(
                                    Icons.attach_file_rounded,
                                    color: AppTheme.navInactive,
                                    size: 20,
                                  ),
                            tooltip: 'Attach image or file',
                          ),
                          Expanded(
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(minHeight: 48),
                              child: Center(
                                heightFactor: 1.0,
                                child: TextField(
                                  controller: _textController,
                                  focusNode: _messageFocusNode,
                                  minLines: 1,
                                  maxLines: 4,
                                  keyboardType: TextInputType.multiline,
                                  textAlignVertical: TextAlignVertical.center,
                                  textInputAction: TextInputAction.send,
                                  onTapOutside: (_) => _dismissKeyboard(),
                                  style: GoogleFonts.plusJakartaSans(
                                    color: AppTheme.textPrimary,
                                    fontSize: 14,
                                    height: 1.35,
                                  ),
                                  decoration: InputDecoration(
                                    isDense: true,
                                    hintText: 'Type a message to $headerTitle...',
                                    hintStyle: GoogleFonts.plusJakartaSans(
                                      color: AppTheme.navInactive,
                                      fontSize: 13,
                                    ),
                                    border: InputBorder.none,
                                    enabledBorder: InputBorder.none,
                                    focusedBorder: InputBorder.none,
                                    disabledBorder: InputBorder.none,
                                    contentPadding: const EdgeInsets.fromLTRB(
                                      0,
                                      10,
                                      14,
                                      10,
                                    ),
                                  ),
                                  onSubmitted: (_) => _sendMessage(),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (_messageFocusNode.hasFocus || isKeyboardOpen) ...[
                    KeyboardCollapseButton(
                      buttonKey: const Key('chat_collapse_keyboard_button'),
                      onPressed: _dismissKeyboard,
                    ),
                  ] else
                    const SizedBox(width: 5),
                  Padding(
                    padding: const EdgeInsets.only(bottom: 1),
                    child: TextFieldTapRegion(
                      child: IconButton(
                        key: const Key('chat_send_button'),
                        tooltip: 'Send message',
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(
                          minWidth: 48,
                          minHeight: 48,
                        ),
                        onPressed: _hasDraftText ? _sendMessage : null,
                        icon: AnimatedContainer(
                          key: const Key('chat_send_button_container'),
                          duration: const Duration(milliseconds: 180),
                          width: 42,
                          height: 42,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: _hasDraftText
                                ? AppTheme.gold
                                : AppTheme.cardBackground,
                            border: _hasDraftText
                                ? null
                                : Border.all(color: AppTheme.cardBorder),
                          ),
                          child: Center(
                            child: Icon(
                              Icons.send,
                              color: _hasDraftText
                                  ? AppTheme.onyxBackground
                                  : AppTheme.navInactive,
                              size: 18,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
      ),
    );
  }
}
