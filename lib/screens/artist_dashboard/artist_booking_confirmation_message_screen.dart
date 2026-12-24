import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../providers/app_providers.dart';
import '../../repositories/artist_repository.dart';
import '../../theme/app_radius.dart';
import '../../theme/app_theme.dart';
import '../../widgets/flash_glass_app_bar.dart';
import '../../widgets/flash_switch.dart';
import '../../widgets/pinned_bottom_action_scaffold.dart';
import 'package:flash_ink/theme/app_icons.dart';

/// Allows artists to customize the plain-text automated confirmation message
/// sent in chat right after a client's Flash booking receipt is posted.
///
/// Persists to `/artists/{uid}/private/settings` so private instructions
/// (such as studio door codes or parking details) are never exposed on the
/// public artist profile document.
class ArtistBookingConfirmationMessageScreen extends StatefulWidget {
  final bool? initialEnabled;
  final String? initialMessage;
  final String? currentUid;
  final FirebaseFirestore? firestore;
  final Future<void> Function(FlashBookingConfirmationSettings settings)?
      onSave;

  const ArtistBookingConfirmationMessageScreen({
    super.key,
    this.initialEnabled,
    this.initialMessage,
    this.currentUid,
    this.firestore,
    this.onSave,
  });

  @override
  State<ArtistBookingConfirmationMessageScreen> createState() =>
      _ArtistBookingConfirmationMessageScreenState();
}

class _ArtistBookingConfirmationMessageScreenState
    extends State<ArtistBookingConfirmationMessageScreen> {
  late bool _isEnabled;
  late TextEditingController _messageController;
  bool _isSaving = false;
  bool _isLoading = false;

  @override
  void initState() {
    super.initState();
    _isEnabled = widget.initialEnabled ?? true;
    final initialText = (widget.initialMessage != null &&
            widget.initialMessage!.trim().isNotEmpty)
        ? widget.initialMessage!.trim()
        : ArtistRepository.defaultFlashBookingConfirmationMessage;
    _messageController = TextEditingController(text: initialText);
    _messageController.addListener(_onTextChanged);

    if (widget.initialEnabled == null && widget.initialMessage == null) {
      _loadSettings();
    }
  }

  @override
  void dispose() {
    _messageController.removeListener(_onTextChanged);
    _messageController.dispose();
    super.dispose();
  }

  void _onTextChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  String? _resolveCurrentUid() {
    if (widget.currentUid != null && widget.currentUid!.trim().isNotEmpty) {
      return widget.currentUid!.trim();
    }
    try {
      return FirebaseAuth.instance.currentUser?.uid;
    } catch (_) {
      return null;
    }
  }

  FirebaseFirestore? _resolveInjectedFirestore() {
    if (widget.firestore != null) return widget.firestore;
    try {
      return ProviderScope.containerOf(
        context,
        listen: false,
      ).read(firebaseFirestoreProvider);
    } catch (_) {
      return null;
    }
  }

  Future<void> _loadSettings() async {
    final uid = _resolveCurrentUid();
    if (uid == null || uid.isEmpty) return;

    setState(() => _isLoading = true);
    try {
      final isTest = WidgetsBinding.instance.runtimeType.toString().contains(
        'Test',
      );
      final settings =
          await ArtistRepository.loadFlashBookingConfirmationSettings(
        uid: uid,
        firestore: _resolveInjectedFirestore(),
        timeout: isTest
            ? const Duration(milliseconds: 600)
            : const Duration(seconds: 10),
      );
      if (!mounted) return;
      setState(() {
        _isEnabled = settings.enabled;
        _messageController.text = settings.message;
      });
    } finally {
      if (mounted) {
        setState(() => _isLoading = false);
      }
    }
  }

  bool get _canSave {
    if (_isSaving || _isLoading) return false;
    if (_isEnabled && _messageController.text.trim().isEmpty) return false;
    return true;
  }

  void _resetToDefault() {
    setState(() {
      _messageController.text =
          ArtistRepository.defaultFlashBookingConfirmationMessage;
    });
  }

  Future<void> _handleSave() async {
    if (!_canSave) return;

    setState(() => _isSaving = true);
    try {
      final trimmedMessage = _messageController.text.trim();
      final settings = FlashBookingConfirmationSettings(
        enabled: _isEnabled,
        message: trimmedMessage.isEmpty
            ? ArtistRepository.defaultFlashBookingConfirmationMessage
            : trimmedMessage,
      );

      final uid = _resolveCurrentUid();
      final injectedDb = _resolveInjectedFirestore();

      if (widget.onSave != null) {
        await widget.onSave!(settings);
      } else if (uid != null && uid.isNotEmpty) {
        final isTest = WidgetsBinding.instance.runtimeType.toString().contains(
          'Test',
        );
        await ArtistRepository.updateFlashBookingConfirmationSettings(
          uid: uid,
          enabled: settings.enabled,
          message: settings.message,
          firestore: injectedDb,
          timeout: isTest
              ? const Duration(milliseconds: 600)
              : const Duration(seconds: 10),
        );
      }

      if (mounted) {
        Navigator.pop(context, settings);
      }
    } finally {
      if (mounted) {
        setState(() => _isSaving = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final trimmed = _messageController.text.trim();
    final charCount = _messageController.text.length;
    const maxLen = ArtistRepository.maxFlashBookingConfirmationLength;
    final showEmptyWarning = _isEnabled && trimmed.isEmpty;

    return PinnedBottomActionScaffold(
      backgroundColor: AppTheme.onyxBackground,
      extendBodyBehindAppBar: true,
      inlineCTA: false,
      appBar: FlashGlassAppBar(
        title: Text(
          'Booking Confirmation Message',
          key: const Key('booking_confirmation_app_bar_title'),
          style: GoogleFonts.plusJakartaSans(
            color: AppTheme.textPrimary,
            fontSize: 17,
            fontWeight: FontWeight.bold,
          ),
        ),
      ),
      ctaKey: const Key('save_booking_confirmation_button'),
      ctaText: 'Save Message',
      isCtaEnabled: _canSave,
      isCtaLoading: _isSaving,
      onCtaPressed: _handleSave,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Automatically sent in chat right below the booking receipt whenever a client books a Flash piece. Use it for parking tips, prep reminders, or studio entry instructions.',
            style: GoogleFonts.plusJakartaSans(
              color: const Color(0xFF919696),
              fontSize: 13,
              height: 1.45,
            ),
          ),
          const SizedBox(height: 18),

          // Enable / Disable toggle card
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            decoration: BoxDecoration(
              color: const Color(0xFF1A1C1C),
              borderRadius: BorderRadius.circular(AppRadius.radiusMd),
              border: Border.all(color: AppTheme.darkBorder),
            ),
            child: Row(
              children: [
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: AppTheme.gold.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Icon(
                    AppIcons.chatRead,
                    color: AppTheme.gold,
                    size: 20,
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Auto-Send After Flash Booking',
                        style: GoogleFonts.plusJakartaSans(
                          color: AppTheme.textPrimary,
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        _isEnabled
                            ? 'Sent automatically right after the receipt card'
                            : 'Off — only the booking receipt will be sent',
                        style: GoogleFonts.plusJakartaSans(
                          color: const Color(0xFF919696),
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                FlashSwitch(
                  key: const Key('booking_confirmation_enabled_switch'),
                  value: _isEnabled,
                  onChanged: (val) => setState(() => _isEnabled = val),
                ),
              ],
            ),
          ),

          const SizedBox(height: 22),

          // Editor header + Reset to Default action
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'CONFIRMATION MESSAGE',
                style: GoogleFonts.plusJakartaSans(
                  color: const Color(0xFF919696),
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 1.1,
                ),
              ),
              TextButton.icon(
                key: const Key('booking_confirmation_reset_button'),
                onPressed: _isEnabled ? _resetToDefault : null,
                style: TextButton.styleFrom(
                  foregroundColor: AppTheme.gold,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                icon: const Icon(AppIcons.refresh, size: 15),
                label: Text(
                  'Reset to Default',
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),

          // Plain-text editor
          AnimatedOpacity(
            duration: const Duration(milliseconds: 180),
            opacity: _isEnabled ? 1.0 : 0.45,
            child: Container(
              decoration: BoxDecoration(
                color: const Color(0xFF1A1C1C),
                borderRadius: BorderRadius.circular(AppRadius.radiusMd),
                border: Border.all(
                  color: showEmptyWarning
                      ? const Color(0xFFEF4444)
                      : AppTheme.darkBorder,
                ),
              ),
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    key: const Key('booking_confirmation_message_field'),
                    controller: _messageController,
                    enabled: _isEnabled,
                    maxLines: 7,
                    minLines: 5,
                    maxLength: maxLen,
                    style: GoogleFonts.plusJakartaSans(
                      color: AppTheme.textPrimary,
                      fontSize: 14,
                      height: 1.5,
                    ),
                    decoration: InputDecoration(
                      hintText:
                          'Write your prep notes, parking instructions, or welcome message...',
                      hintStyle: GoogleFonts.plusJakartaSans(
                        color: const Color(0xFF636868),
                        fontSize: 14,
                      ),
                      border: InputBorder.none,
                      counterText: '',
                      isDense: true,
                      contentPadding: EdgeInsets.zero,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        'Private — only sent after a confirmed booking',
                        style: GoogleFonts.plusJakartaSans(
                          color: const Color(0xFF6E7474),
                          fontSize: 11,
                        ),
                      ),
                      Text(
                        '$charCount / $maxLen',
                        style: GoogleFonts.plusJakartaSans(
                          color: charCount >= maxLen
                              ? const Color(0xFFEF4444)
                              : const Color(0xFF919696),
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),

          if (showEmptyWarning) ...[
            const SizedBox(height: 10),
            Row(
              children: [
                const Icon(
                  AppIcons.error,
                  color: Color(0xFFEF4444),
                  size: 16,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    'Enter a message or turn off auto-send before saving.',
                    style: GoogleFonts.plusJakartaSans(
                      color: const Color(0xFFEF4444),
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
              ],
            ),
          ],

          const SizedBox(height: 24),

          // Chat preview
          if (_isEnabled && trimmed.isNotEmpty) ...[
            Text(
              'CHAT PREVIEW',
              style: GoogleFonts.plusJakartaSans(
                color: const Color(0xFF919696),
                fontSize: 11,
                fontWeight: FontWeight.w700,
                letterSpacing: 1.1,
              ),
            ),
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: const Color(0xFF141616),
                borderRadius: BorderRadius.circular(AppRadius.radiusMd),
                border: Border.all(color: AppTheme.darkBorder),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Mini receipt placeholder
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xFF1E2020),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: AppTheme.gold.withValues(alpha: 0.35),
                      ),
                    ),
                    child: Row(
                      children: [
                        const Icon(
                          AppIcons.receipt,
                          color: AppTheme.gold,
                          size: 16,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Flash Booking Receipt • Deposit Confirmed',
                            style: GoogleFonts.plusJakartaSans(
                              color: const Color(0xFFAEB3B3),
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 10),
                  // Artist message bubble preview
                  Align(
                    alignment: Alignment.centerRight,
                    child: Container(
                      key: const Key('booking_confirmation_preview_bubble'),
                      constraints: const BoxConstraints(maxWidth: 320),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        color: AppTheme.gold.withValues(alpha: 0.16),
                        borderRadius: const BorderRadius.only(
                          topLeft: Radius.circular(14),
                          topRight: Radius.circular(14),
                          bottomLeft: Radius.circular(14),
                          bottomRight: Radius.circular(4),
                        ),
                        border: Border.all(
                          color: AppTheme.gold.withValues(alpha: 0.4),
                        ),
                      ),
                      child: Text(
                        trimmed,
                        style: GoogleFonts.plusJakartaSans(
                          color: AppTheme.textPrimary,
                          fontSize: 13,
                          height: 1.45,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],

          const SizedBox(height: 16),
        ],
      ),
    );
  }
}
