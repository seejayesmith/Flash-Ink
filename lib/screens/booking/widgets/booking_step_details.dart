import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../../models/artist.dart';
import '../../../theme/app_radius.dart';
import '../../../theme/app_theme.dart';
import '../../../widgets/app_underlined_field.dart';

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
          icon: Icons.person_outline,
        ),
        const SizedBox(height: 12),
        _buildInputField(
          controller: phoneController,
          label: 'Phone Number (for SMS reminders)',
          icon: Icons.phone_outlined,
          keyboardType: TextInputType.phone,
        ),
        if (!isUserPhoneVerified) ...[
          const SizedBox(height: 6),
          Row(
            children: [
              const Icon(Icons.info_outline, size: 14, color: AppTheme.gold),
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
          icon: Icons.email_outlined,
          keyboardType: TextInputType.emailAddress,
        ),
        const SizedBox(height: 12),
        _buildInputField(
          controller: notesController,
          label: 'Special Notes or Allergies (optional)',
          icon: Icons.note_outlined,
          maxLines: 2,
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
        return Icons.payments_outlined;
      case 'cancellation':
        return Icons.event_busy_outlined;
      case 'refund':
        return Icons.currency_exchange_outlined;
      case 'health':
        return Icons.health_and_safety_outlined;
      case 'etiquette':
        return Icons.groups_outlined;
      case 'touchup':
        return Icons.healing_outlined;
      default:
        return Icons.check_circle_outline;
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
                        Icons.check_circle_outline,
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
