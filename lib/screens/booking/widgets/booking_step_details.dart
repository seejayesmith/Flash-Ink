import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../../models/artist.dart';
import '../../../theme/app_radius.dart';
import '../../../theme/app_theme.dart';
import '../../../widgets/app_underlined_field.dart';
import 'package:flash_ink/theme/app_icons.dart';

/// Step 2 of the flash booking flow: client contact details and studio policy agreement.
class BookingStepDetails extends StatelessWidget {
  final TextEditingController nameController;
  final TextEditingController phoneController;
  final TextEditingController emailController;
  final TextEditingController notesController;
  final bool isUserPhoneVerified;
  final bool agreedToPolicies;
  final List<StudioPolicy>? policies;
  final VoidCallback onFieldChanged;
  final VoidCallback onVerifyPhoneTap;
  final ValueChanged<bool> onAgreedChanged;

  const BookingStepDetails({
    super.key,
    required this.nameController,
    required this.phoneController,
    required this.emailController,
    required this.notesController,
    required this.isUserPhoneVerified,
    required this.agreedToPolicies,
    this.policies,
    required this.onFieldChanged,
    required this.onVerifyPhoneTap,
    required this.onAgreedChanged,
  });

  static const List<String> _fallbackPolicies = [
    'Deposits are non-refundable and credited toward your session balance.',
    '48-hour advance notice is required to reschedule your appointment.',
    'A valid government-issued photo ID (18+) is required at the studio.',
    'Please arrive well-rested, hydrated, and within 10 minutes of start time.',
  ];

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'CLIENT INFORMATION',
          style: GoogleFonts.plusJakartaSans(
            color: AppTheme.navInactive,
            fontSize: 12,
            fontWeight: FontWeight.bold,
            letterSpacing: 0.8,
          ),
        ),
        const SizedBox(height: 12),
        _buildInputField(
          controller: nameController,
          label: 'Full Legal Name',
          icon: AppIcons.person,
        ),
        const SizedBox(height: 12),
        _buildInputField(
          controller: phoneController,
          label: 'Phone Number (for SMS reminders)',
          icon: AppIcons.phone,
          keyboardType: TextInputType.phone,
        ),
        if (!isUserPhoneVerified) ...[
          const SizedBox(height: 6),
          Row(
            children: [
              const Icon(AppIcons.info, size: 14, color: AppTheme.gold),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  'A verified phone number is required to book.',
                  style: GoogleFonts.plusJakartaSans(
                    color: AppTheme.gold,
                    fontSize: 11,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
              Semantics(
                label: 'Verify phone number',
                child: TextButton(
                  key: const Key('booking_verify_phone_link'),
                  onPressed: onVerifyPhoneTap,
                  style: TextButton.styleFrom(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    minimumSize: const Size(48, 36),
                    tapTargetSize: MaterialTapTargetSize.padded,
                  ),
                  child: ExcludeSemantics(
                    child: Text(
                      '+ Verify',
                      style: GoogleFonts.plusJakartaSans(
                        color: AppTheme.gold,
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
        const SizedBox(height: 12),
        _buildInputField(
          controller: emailController,
          label: 'Email Address (for receipt & prep guide)',
          icon: AppIcons.email,
          keyboardType: TextInputType.emailAddress,
        ),
        const SizedBox(height: 16),
        _BoxedNotesField(
          controller: notesController,
          onChanged: onFieldChanged,
        ),
        const SizedBox(height: 24),
        Text(
          'STUDIO POLICIES & TERMS',
          style: GoogleFonts.plusJakartaSans(
            color: AppTheme.navInactive,
            fontSize: 12,
            fontWeight: FontWeight.bold,
            letterSpacing: 0.8,
          ),
        ),
        const SizedBox(height: 10),
        _buildPoliciesCard(),
        const SizedBox(height: 16),
        MergeSemantics(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            excludeFromSemantics: true,
            onTap: () => onAgreedChanged(!agreedToPolicies),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Checkbox(
                    value: agreedToPolicies,
                    onChanged: (val) => onAgreedChanged(val ?? false),
                    materialTapTargetSize: MaterialTapTargetSize.padded,
                    activeColor: AppTheme.gold,
                    checkColor: AppTheme.onyxBackground,
                    side: const BorderSide(color: Color(0xFF4D5252), width: 1.5),
                  ),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.only(top: 10),
                      child: Text(
                        'I confirm I am 18+ years old and agree to the studio deposit and cancellation policies.',
                        style: GoogleFonts.plusJakartaSans(
                          color: AppTheme.textPrimary,
                          fontSize: 12,
                          height: 1.4,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildInputField({
    required TextEditingController controller,
    required String label,
    required IconData icon,
    TextInputType keyboardType = TextInputType.text,
    int maxLines = 1,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        AppFieldLabel(label),
        TextField(
          controller: controller,
          keyboardType: keyboardType,
          maxLines: maxLines,
          onChanged: (_) => onFieldChanged(),
          style: GoogleFonts.plusJakartaSans(
            color: AppTheme.textPrimary,
            fontSize: 15,
          ),
          decoration: AppInputDecoration.underlined(
            prefixIcon: Padding(
              padding: const EdgeInsets.only(right: 12.0),
              child: Icon(icon, size: 20.0),
            ),
          ),
        ),
      ],
    );
  }

  IconData _getPolicyIcon(String key) {
    switch (key.toLowerCase()) {
      case 'deposit':
        return AppIcons.payments;
      case 'cancellation':
        return AppIcons.eventBusy;
      case 'refund':
        return AppIcons.currencyExchange;
      case 'health':
        return AppIcons.healthSafety;
      case 'etiquette':
        return AppIcons.groups;
      case 'touchup':
        return AppIcons.healing;
      default:
        return AppIcons.checkCircle;
    }
  }

  Widget _buildPoliciesCard() {
    final activePolicies = (policies ?? const <StudioPolicy>[])
        .where((p) => p.isEnabled)
        .toList(growable: false);

    return Container(
      key: const Key('booking_policies_card'),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppTheme.cardBackground,
        borderRadius: BorderRadius.circular(AppRadius.radiusMd),
        border: Border.all(color: const Color(0xFF2B2F2F)),
      ),
      child: activePolicies.isNotEmpty
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: activePolicies.map((policy) {
                return Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(top: 1),
                        child: Icon(
                          _getPolicyIcon(policy.iconKey),
                          color: AppTheme.gold,
                          size: 16,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (policy.title.trim().isNotEmpty)
                              Text(
                                policy.title,
                                style: GoogleFonts.plusJakartaSans(
                                  color: AppTheme.textPrimary,
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w700,
                                  height: 1.3,
                                ),
                              ),
                            if (policy.title.trim().isNotEmpty &&
                                policy.description.trim().isNotEmpty)
                              const SizedBox(height: 2),
                            if (policy.description.trim().isNotEmpty)
                              Text(
                                policy.description,
                                style: GoogleFonts.plusJakartaSans(
                                  color: const Color(0xFFC0C5C5),
                                  fontSize: 12,
                                  height: 1.35,
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                );
              }).toList(),
            )
          : Column(
              children: _fallbackPolicies.map((policy) {
                return Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Icon(
                        AppIcons.checkCircle,
                        color: Color(0xFF4ADE80),
                        size: 16,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          policy,
                          style: GoogleFonts.plusJakartaSans(
                            color: const Color(0xFFC0C5C5),
                            fontSize: 12,
                            height: 1.35,
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              }).toList(),
            ),
    );
  }
}

/// Multi-line boxed notes input matching the card surface of Step 2, with a
/// top-left note icon, internal scrolling, and a subtle 500-character counter.
class _BoxedNotesField extends StatefulWidget {
  final TextEditingController controller;
  final VoidCallback onChanged;

  const _BoxedNotesField({
    required this.controller,
    required this.onChanged,
  });

  @override
  State<_BoxedNotesField> createState() => _BoxedNotesFieldState();
}

class _BoxedNotesFieldState extends State<_BoxedNotesField> {
  static const int _maxLength = 500;

  late final FocusNode _focusNode;
  bool _isFocused = false;

  @override
  void initState() {
    super.initState();
    _focusNode = FocusNode()..addListener(_handleFocusChange);
  }

  void _handleFocusChange() {
    if (_isFocused != _focusNode.hasFocus) {
      setState(() => _isFocused = _focusNode.hasFocus);
    }
  }

  @override
  void dispose() {
    _focusNode
      ..removeListener(_handleFocusChange)
      ..dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final borderColor =
        _isFocused ? AppTheme.textPrimary : const Color(0xFF2B2F2F);
    final iconColor = _isFocused ? AppTheme.textPrimary : AppTheme.navInactive;

    return Semantics(
      label: 'Special Notes or Allergies (optional)',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        onTap: () => _focusNode.requestFocus(),
        child: AnimatedContainer(
          key: const Key('booking_notes_box'),
          duration: const Duration(milliseconds: 160),
          curve: Curves.easeOut,
          height: 128,
          padding: const EdgeInsets.fromLTRB(14, 14, 14, 10),
          decoration: BoxDecoration(
            color: AppTheme.cardBackground,
            borderRadius: BorderRadius.circular(AppRadius.radiusMd),
            border: Border.all(
              color: borderColor,
              width: _isFocused ? 1.5 : 1.0,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(top: 2, right: 10),
                      child: Icon(
                        AppIcons.note,
                        size: 18,
                        color: iconColor,
                      ),
                    ),
                    Expanded(
                      child: TextField(
                        key: const Key('booking_notes_field'),
                        controller: widget.controller,
                        focusNode: _focusNode,
                        expands: true,
                        maxLines: null,
                        minLines: null,
                        maxLength: _maxLength,
                        keyboardType: TextInputType.multiline,
                        textCapitalization: TextCapitalization.sentences,
                        textAlignVertical: TextAlignVertical.top,
                        cursorColor: AppTheme.textPrimary,
                        onTapOutside: (_) =>
                            FocusManager.instance.primaryFocus?.unfocus(),
                        onChanged: (_) => widget.onChanged(),
                        buildCounter: (
                          _, {
                          required currentLength,
                          required isFocused,
                          required maxLength,
                        }) =>
                            null,
                        style: GoogleFonts.plusJakartaSans(
                          color: AppTheme.textPrimary,
                          fontSize: 14,
                          height: 1.4,
                        ),
                        decoration: InputDecoration.collapsed(
                          hintText: 'Special Notes or Allergies (optional)',
                          hintStyle: GoogleFonts.plusJakartaSans(
                            color: AppTheme.navInactive.withValues(alpha: 0.75),
                            fontSize: 13.5,
                            fontWeight: FontWeight.w500,
                            height: 1.4,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 6),
              Align(
                alignment: Alignment.bottomRight,
                child: ValueListenableBuilder<TextEditingValue>(
                  valueListenable: widget.controller,
                  builder: (context, value, _) {
                    final length = value.text.length;
                    final atLimit = length >= _maxLength;
                    return Text(
                      '$length/$_maxLength',
                      key: const Key('booking_notes_counter'),
                      style: GoogleFonts.plusJakartaSans(
                        color: atLimit
                            ? AppTheme.gold
                            : AppTheme.navInactive.withValues(alpha: 0.7),
                        fontSize: 11,
                        fontWeight:
                            atLimit ? FontWeight.w600 : FontWeight.w500,
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
