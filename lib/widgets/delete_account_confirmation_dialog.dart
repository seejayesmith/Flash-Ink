import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:flash_ink/theme/app_icons.dart';

/// Shared confirmation modal for permanent account deletion across both
/// Client and Artist account flows.
///
/// Displays a tailored summary of what will be permanently erased and requires
/// the user to check an acknowledgment box before the destructive
/// "Delete Account" button unlocks.
class DeleteAccountConfirmationDialog extends StatefulWidget {
  final bool includesArtistProfile;

  const DeleteAccountConfirmationDialog({
    super.key,
    required this.includesArtistProfile,
  });

  /// Presents the confirmation dialog and returns `true` only if the user
  /// checked the acknowledgment box and tapped "Delete Account".
  static Future<bool> show(
    BuildContext context, {
    required bool includesArtistProfile,
  }) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (_) => DeleteAccountConfirmationDialog(
        includesArtistProfile: includesArtistProfile,
      ),
    );
    return confirmed == true;
  }

  @override
  State<DeleteAccountConfirmationDialog> createState() =>
      _DeleteAccountConfirmationDialogState();
}

class _DeleteAccountConfirmationDialogState
    extends State<DeleteAccountConfirmationDialog> {
  static const Color _surfaceColor = Color(0xFF1E2020);
  static const Color _impactBgColor = Color(0xFF151717);
  static const Color _impactBorderColor = Color(0xFF2D3131);
  static const Color _dangerRed = Color(0xFFEF4444);
  static const Color _textPrimary = Color(0xFFF9FAFA);
  static const Color _textSecondary = Color(0xFF919696);

  bool _isAcknowledged = false;
  bool _dialogDismissed = false;

  List<String> get _impactItems => widget.includesArtistProfile
      ? const [
          'Your login credentials and both your Artist & Client profiles',
          'Your flash artwork, portfolio photos, and claimed username',
          'Your schedule, waitlist, notifications, and account data',
        ]
      : const [
          'Your login credentials and account access',
          'Your client profile, preferences, and profile photo',
          'Your notifications and saved account data',
        ];

  void _toggleAcknowledged() {
    setState(() {
      _isAcknowledged = !_isAcknowledged;
    });
  }

  void _dismiss(bool confirmed) {
    if (_dialogDismissed) return;
    _dialogDismissed = true;
    Navigator.of(context).pop(confirmed);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      key: const Key('delete_account_dialog'),
      scrollable: true,
      backgroundColor: _surfaceColor,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: _dangerRed, width: 1.2),
      ),
      title: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: _dangerRed.withValues(alpha: 0.14),
              shape: BoxShape.circle,
            ),
            child: const Icon(
              AppIcons.warning,
              color: _dangerRed,
              size: 24,
            ),
          ),
          const SizedBox(height: 12),
          Text(
            'Delete Account',
            key: const Key('delete_account_modal_title'),
            textAlign: TextAlign.center,
            style: GoogleFonts.plusJakartaSans(
              color: _textPrimary,
              fontWeight: FontWeight.bold,
              fontSize: 18,
            ),
          ),
        ],
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            widget.includesArtistProfile
                ? 'This will permanently delete both your Artist and Client profiles. Once deleted, the following cannot be recovered:'
                : 'Once you delete your account, the following will be permanently erased and cannot be recovered:',
            key: const Key('delete_account_modal_message'),
            textAlign: TextAlign.center,
            style: GoogleFonts.plusJakartaSans(
              color: _textSecondary,
              fontSize: 13.5,
              height: 1.45,
            ),
          ),
          const SizedBox(height: 14),
          Container(
            key: const Key('delete_account_impact_list'),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: _impactBgColor,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: _impactBorderColor),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (int i = 0; i < _impactItems.length; i++) ...[
                  if (i > 0) const SizedBox(height: 8),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Padding(
                        padding: EdgeInsets.only(top: 6),
                        child: Icon(
                          AppIcons.circleFilled,
                          size: 5,
                          color: _dangerRed,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          _impactItems[i],
                          style: GoogleFonts.plusJakartaSans(
                            color: _textPrimary,
                            fontSize: 12.5,
                            height: 1.35,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 14),
          Material(
            color: Colors.transparent,
            child: InkWell(
              key: const Key('delete_account_acknowledge_tile'),
              borderRadius: BorderRadius.circular(10),
              onTap: _toggleAcknowledged,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 48),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 4,
                    vertical: 6,
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Checkbox(
                        key: const Key('delete_account_acknowledge_checkbox'),
                        value: _isAcknowledged,
                        onChanged: (_) => _toggleAcknowledged(),
                        activeColor: _dangerRed,
                        checkColor: Colors.white,
                        side: const BorderSide(
                          color: _textSecondary,
                          width: 1.5,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(4),
                        ),
                        materialTapTargetSize: MaterialTapTargetSize.padded,
                      ),
                      const SizedBox(width: 4),
                      Expanded(
                        child: Text(
                          'I understand this action is permanent and cannot be undone.',
                          style: GoogleFonts.plusJakartaSans(
                            color: _textPrimary,
                            fontSize: 13,
                            fontWeight: FontWeight.w500,
                            height: 1.35,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
      actionsAlignment: MainAxisAlignment.spaceEvenly,
      actions: [
        TextButton(
          key: const Key('delete_account_cancel_button'),
          style: TextButton.styleFrom(
            minimumSize: const Size(48, 48),
            tapTargetSize: MaterialTapTargetSize.padded,
          ),
          onPressed: () => _dismiss(false),
          child: Text(
            'Cancel',
            style: GoogleFonts.plusJakartaSans(
              color: _textSecondary,
              fontWeight: FontWeight.w600,
              fontSize: 14,
            ),
          ),
        ),
        ElevatedButton(
          key: const Key('delete_account_confirm_button'),
          style: ElevatedButton.styleFrom(
            backgroundColor: _dangerRed,
            foregroundColor: Colors.white,
            disabledBackgroundColor: _dangerRed.withValues(alpha: 0.28),
            disabledForegroundColor: Colors.white.withValues(alpha: 0.45),
            minimumSize: const Size(48, 48),
            tapTargetSize: MaterialTapTargetSize.padded,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
            ),
          ),
          onPressed: _isAcknowledged ? () => _dismiss(true) : null,
          child: Text(
            'Delete Account',
            style: GoogleFonts.plusJakartaSans(
              fontWeight: FontWeight.bold,
              fontSize: 14,
            ),
          ),
        ),
      ],
    );
  }
}
