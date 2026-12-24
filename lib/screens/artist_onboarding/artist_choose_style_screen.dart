import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../models/artist.dart';
import '../../models/studio_information.dart';
import '../../services/auth_service.dart';
import '../../widgets/adaptive_glass_container.dart';
import '../../widgets/app_underlined_field.dart';
import '../../widgets/fade_page_route.dart';
import '../../widgets/keyboard_collapse_button.dart';
import '../../widgets/tattoo_background_wrapper.dart';
import '../../features/onboarding/shared/onboarding_step_scaffold.dart';
import 'artist_stripe_setup_screen.dart';
import 'package:flash_ink/theme/app_icons.dart';

class ArtistChooseStyleScreen extends StatefulWidget {
  final String artistName;
  final Uint8List? photoBytes;
  final String? photoUrl;
  final String instagramHandle;
  final int minDeposit;
  final List<FlashArtwork> flashArtworks;
  final List<String> identityTags;
  final AuthService? authService;
  final StudioInformation? studioInformation;
  final String? artistBio;
  final List<StudioPolicy>? policies;

  const ArtistChooseStyleScreen({
    super.key,
    required this.artistName,
    this.photoBytes,
    this.photoUrl,
    required this.instagramHandle,
    required this.minDeposit,
    this.flashArtworks = const [],
    this.identityTags = const [],
    this.authService,
    this.studioInformation,
    this.artistBio,
    this.policies,
  });

  @override
  State<ArtistChooseStyleScreen> createState() => _ArtistChooseStyleScreenState();
}

class _ArtistChooseStyleScreenState extends State<ArtistChooseStyleScreen> {
  final List<String> _availableStyles = [
    'Vegan Inks',
    'Stick and poke',
    'Fine-line',
    'Tribal',
    'Neo-traditional',
    'Blackwork',
    'Portrait',
    'Realism',
    'Traditional',
    'Japanese',
  ];

  final Set<String> _selectedStyles = {};

  void _toggleStyle(String style) {
    setState(() {
      if (_selectedStyles.contains(style)) {
        _selectedStyles.remove(style);
      } else {
        _selectedStyles.add(style);
      }
    });
  }

  void _showAddStyleDialog() {
    final textController = TextEditingController();
    showDialog(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          backgroundColor: const Color(0xFF1E2121),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'Add a Style',
                style: GoogleFonts.plusJakartaSans(
                  color: Colors.white,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const KeyboardCollapseButton(
                padding: EdgeInsets.all(14),
                size: 20,
              ),
            ],
          ),
          content: TextField(
            key: const Key('custom_style_input'),
            controller: textController,
            keyboardType: TextInputType.text,
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => FocusManager.instance.primaryFocus?.unfocus(),
            onTapOutside: (_) => FocusManager.instance.primaryFocus?.unfocus(),
            scrollPadding: EdgeInsets.only(
              bottom: MediaQuery.viewInsetsOf(dialogContext).bottom + 24,
            ),
            autofocus: true,
            style: GoogleFonts.plusJakartaSans(color: Colors.white),
            decoration: AppInputDecoration.underlined(
              hintText: 'e.g. Cyber Sigilism',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: Text(
                'Cancel',
                style: GoogleFonts.plusJakartaSans(color: const Color(0xFF8C9191)),
              ),
            ),
            ElevatedButton(
              key: const Key('submit_custom_style_button'),
              onPressed: () {
                final text = textController.text.trim();
                if (text.isNotEmpty) {
                  setState(() {
                    if (!_availableStyles.contains(text)) {
                      _availableStyles.add(text);
                    }
                    _selectedStyles.add(text);
                  });
                }
                Navigator.pop(dialogContext);
              },
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFFEEC200),
                foregroundColor: const Color(0xFF121414),
              ),
              child: const Text('Add'),
            ),
          ],
        );
      },
    );
  }

  void _proceedToShareScreen([List<String>? stylesOverride]) {
    FocusManager.instance.primaryFocus?.unfocus();
    final styles = stylesOverride ?? _selectedStyles.toList();
    Navigator.push(
      context,
      FadePageRoute(
        builder: (_) => ArtistStripeSetupScreen(
          artistName: widget.artistName,
          photoBytes: widget.photoBytes,
          photoUrl: widget.photoUrl,
          instagramHandle: widget.instagramHandle,
          minDeposit: widget.minDeposit,
          flashArtworks: widget.flashArtworks,
          identityTags: widget.identityTags,
          styleTags: styles,
          authService: widget.authService,
          studioInformation: widget.studioInformation,
          artistBio: widget.artistBio,
          policies: widget.policies,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return OnboardingStepScaffold(
      currentStep: 8,
      totalSteps: 10,
      onBack: Navigator.canPop(context)
          ? () {
              FocusManager.instance.primaryFocus?.unfocus();
              Navigator.pop(context);
            }
          : null,
      onSkip: () => _proceedToShareScreen(const []),
      skipKey: const Key('skip_styles_button'),
      skipText: 'Skip',
      title: 'Choose your\nstyle',
      subtitle: 'Pick the styles you specialize in so clients searching for your specific aesthetic can easily find your profile and flash',
      ctaText: 'Done',
      ctaKey: const Key('done_styles_button'),
      isCtaEnabled: _selectedStyles.isNotEmpty,
      onCtaPressed: () => _proceedToShareScreen(),
      backgroundOverlay: const TattooBackgroundWrapper(child: SizedBox.expand()),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Styles Chips Container
          AdaptiveGlassContainer(
            useGradient: false,
            borderRadius: 16,
            padding: const EdgeInsets.all(16),
            child: Wrap(
              spacing: 10,
              runSpacing: 4,
              children: [
                ..._availableStyles.map((style) {
                  final isSelected = _selectedStyles.contains(style);
                  return Semantics(
                    button: true,
                    selected: isSelected,
                    label: style,
                    child: InkWell(
                      key: Key('style_$style'),
                      onTap: () => _toggleStyle(style),
                      borderRadius: BorderRadius.circular(20),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(
                          minWidth: 48,
                          minHeight: 48,
                        ),
                        child: Center(
                          widthFactor: 1.0,
                          heightFactor: 1.0,
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 150),
                            padding: const EdgeInsets.symmetric(
                                horizontal: 16, vertical: 10),
                            decoration: BoxDecoration(
                              color: isSelected
                                  ? const Color(0xFF262312)
                                  : const Color(0xFF1A1C1C),
                              borderRadius: BorderRadius.circular(20),
                              border: Border.all(
                                color: isSelected
                                    ? const Color(0xFFEEC200)
                                    : const Color(0xFF2E3232),
                                width: isSelected ? 1.5 : 1.0,
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (isSelected) ...[
                                  const Icon(AppIcons.check,
                                      size: 14, color: Color(0xFFEEC200)),
                                  const SizedBox(width: 6),
                                ],
                                Text(
                                  style,
                                  style: GoogleFonts.plusJakartaSans(
                                    fontSize: 13,
                                    fontWeight: isSelected
                                        ? FontWeight.w700
                                        : FontWeight.w500,
                                    color: isSelected
                                        ? const Color(0xFFEEC200)
                                        : const Color(0xFFE2E4E4),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  );
                }),

                // "+ Add a style" button
                Semantics(
                  button: true,
                  label: 'Add a style',
                  child: InkWell(
                    key: const Key('add_custom_style_trigger'),
                    onTap: _showAddStyleDialog,
                    borderRadius: BorderRadius.circular(20),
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
                              horizontal: 16, vertical: 10),
                          decoration: BoxDecoration(
                            color: const Color(0xFF1A1C1C),
                            borderRadius: BorderRadius.circular(20),
                            border: Border.all(color: const Color(0xFF2E3232)),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(AppIcons.add,
                                  size: 14, color: Color(0xFF919696)),
                              const SizedBox(width: 6),
                              Text(
                                'Add a style',
                                style: GoogleFonts.plusJakartaSans(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w500,
                                  color: const Color(0xFF919696),
                                ),
                              ),
                            ],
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
    );
  }
}
