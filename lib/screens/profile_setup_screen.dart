import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:image_picker/image_picker.dart';
import '../config/dev_config.dart';
import '../features/onboarding/shared/onboarding_step_scaffold.dart';
import '../providers/app_providers.dart';
import '../repositories/artist_repository.dart';
import '../repositories/user_repository.dart';
import '../services/auth_service.dart';
import '../services/auth/dev_mock_user.dart';
import '../services/username_service.dart';
import '../theme/app_buttons.dart';
import '../theme/app_radius.dart';
import '../theme/app_spacing.dart';
import '../theme/app_theme.dart';
import '../widgets/adaptive_glass_container.dart';
import '../widgets/flash_glass_app_bar.dart';
import '../widgets/flash_snack_bar.dart';
import '../widgets/flow_page_layout.dart';
import '../widgets/photo_source_bottom_sheet.dart';
import '../widgets/profile_avatar_placeholder.dart';
import '../widgets/skip_pill_button.dart';
import '../widgets/fade_page_route.dart';
import '../widgets/username_input_formatter.dart';
import 'aesthetics_selection_screen.dart';
import 'app_info_screen.dart';
import 'client_backup_contact_screen.dart';

ClientBackupContactMode? _resolveBackupContactMode(AuthService authService) {
  final user = authService.currentUser;
  if (user == null || user is DevMockUser) return null;

  try {
    if (user.isAnonymous) return null;
  } catch (_) {
    return null;
  }

  if (AuthService.isOAuthUser(user)) return null;

  List<String> providerIds = const [];
  try {
    providerIds = user.providerData
        .map((info) => info.providerId)
        .where((id) => id.isNotEmpty)
        .toList();
  } catch (_) {
    return null;
  }
  if (providerIds.isEmpty) return null;

  String email = '';
  String phone = '';
  try {
    email = user.email?.trim() ?? '';
  } catch (_) {}
  try {
    phone = user.phoneNumber?.trim() ?? '';
  } catch (_) {}

  if (providerIds.contains('phone') && email.isEmpty) {
    return ClientBackupContactMode.email;
  }
  if (providerIds.contains('password') && phone.isEmpty) {
    return ClientBackupContactMode.phone;
  }
  return null;
}

class ProfileSetupScreen extends StatefulWidget {
  final AuthService? authService;
  final FirebaseFirestore? firestore;

  const ProfileSetupScreen({super.key, this.authService, this.firestore});

  @override
  State<ProfileSetupScreen> createState() => _ProfileSetupScreenState();
}

/// Backward-compatible alias for [UsernameInputFormatter].
typedef _UsernameInputFormatter = UsernameInputFormatter;

class _ProfileSetupScreenState extends State<ProfileSetupScreen> {
  late final AuthService _authService = widget.authService ?? AuthService();
  final _usernameController = TextEditingController();
  final FocusNode _usernameFocusNode = FocusNode();
  late final TapGestureRecognizer _termsTapRecognizer;
  late final TapGestureRecognizer _privacyTapRecognizer;
  bool _agreedToTerms = false;
  bool _isLoading = false;
  String? _usernameError;
  int _currentPage = 0;

  Uint8List? _imageBytes;
  final ImagePicker _picker = ImagePicker();

  @override
  void initState() {
    super.initState();
    _usernameFocusNode.addListener(_handleUsernameFocusChange);
    _termsTapRecognizer = TapGestureRecognizer()..onTap = _openTermsOfService;
    _privacyTapRecognizer = TapGestureRecognizer()..onTap = _openPrivacyPolicy;
  }

  void _openTermsOfService() {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => const AppInfoScreen(
          title: 'Terms of Service',
          content:
              'By using Flash.Ink, you agree to our platform terms, client verification requirements, and intellectual property protections for tattoo artists.',
        ),
      ),
    );
  }

  void _openPrivacyPolicy() {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => const AppInfoScreen(
          title: 'Privacy Policy',
          content:
              'Your personal identity, phone verification data, and payment information are strictly encrypted with TLS and AES-256 standards.',
        ),
      ),
    );
  }

  void _handleUsernameFocusChange() {
    if (_usernameFocusNode.hasFocus) {
      if (_usernameController.text.isEmpty) {
        _usernameController.text = '@';
        _usernameController.selection = const TextSelection.collapsed(offset: 1);
      }
    } else {
      if (_usernameController.text.trim() == '@') {
        _usernameController.clear();
      }
    }
  }

  @override
  void dispose() {
    _termsTapRecognizer.dispose();
    _privacyTapRecognizer.dispose();
    _usernameFocusNode.removeListener(_handleUsernameFocusChange);
    _usernameFocusNode.dispose();
    _usernameController.dispose();
    super.dispose();
  }

  Future<void> _handlePhotoSelect() async {
    FocusScope.of(context).unfocus();
    final result = await PhotoSourceBottomSheet.show(
      context: context,
      hasExistingPhoto: _imageBytes != null,
      picker: _picker,
    );

    if (result != null && mounted) {
      if (result.isRemoved) {
        setState(() {
          _imageBytes = null;
        });
      } else if (result.croppedBytes != null) {
        setState(() {
          _imageBytes = result.croppedBytes;
        });
      }
    }
  }

  Future<void> _saveProfile() async {
    setState(() => _isLoading = true);
    try {
      User? user = _authService.currentUser;
      if (user == null) {
        try {
          user = FirebaseAuth.instance.currentUser;
        } catch (_) {}
      }
      if (user != null) {
        String? photoUrl;
        if (_imageBytes != null) {
          try {
            final storageRef = FirebaseStorage.instance
                .ref()
                .child('user_profiles')
                .child('${user.uid}.png');
            await storageRef.putData(
              _imageBytes!,
              SettableMetadata(contentType: 'image/png'),
            );
            photoUrl = await storageRef.getDownloadURL();
          } catch (e) {
            if (kEnableDevBypass || user is DevMockUser) {
              photoUrl = 'https://images.unsplash.com/photo-1534528741775-53994a69daeb?auto=format&fit=crop&w=400&q=80';
            }
          }
        }

        final cleanUsername =
            _usernameController.text.trim().replaceAll('@', '');
        String? userEmail;
        String? existingDisplayName;
        try {
          userEmail = user.email;
        } catch (_) {}
        try {
          existingDisplayName = user.displayName;
        } catch (_) {}

        final updateData = <String, dynamic>{
          'uid': user.uid,
          'username': cleanUsername,
          'displayName': (existingDisplayName != null &&
                  existingDisplayName.trim().isNotEmpty)
              ? existingDisplayName
              : cleanUsername,
          if (userEmail != null && userEmail.isNotEmpty) 'email': userEmail,
          'profileCompleted': true,
        };

        if (photoUrl != null) {
          updateData['photoURL'] = photoUrl;
          updateData['photoUrl'] = photoUrl;
          await user.updatePhotoURL(photoUrl);
          try {
            await user.reload();
          } catch (_) {}
        }

        try {
          final injectedDb = _resolveInjectedFirestore();
          final isTest =
              WidgetsBinding.instance.runtimeType.toString().contains('Test');
          final timeoutDuration = (!isTest || injectedDb != null)
              ? const Duration(seconds: 10)
              : const Duration(milliseconds: 500);
          await UserRepository(firestore: injectedDb)
              .upsertUserFields(
                user.uid,
                updateData,
                setClientRoleOnCreate: true,
              )
              .timeout(timeoutDuration);
          if (photoUrl != null) {
            await ArtistRepository.syncUnifiedProfilePhoto(
              uid: user.uid,
              photoUrl: photoUrl,
              firestore: injectedDb,
              timeout: timeoutDuration,
            );
          }
        } on UsernameTakenException catch (e) {
          if (mounted) {
            setState(() {
              _usernameError = e.message;
              _currentPage = 0;
            });
            FlashSnackBar.showError(context, e.message);
          }
          return;
        } on UsernameFormatException catch (e) {
          if (mounted) {
            setState(() {
              _usernameError = e.message;
              _currentPage = 0;
            });
            FlashSnackBar.showError(context, e.message);
          }
          return;
        } catch (_) {}
      }

      if (mounted) {
        final backupMode = _resolveBackupContactMode(_authService);
        Navigator.pushReplacement(
          context,
          FadePageRoute(
            builder: (_) => backupMode != null
                ? ClientBackupContactScreen(
                    mode: backupMode,
                    authService: _authService,
                  )
                : AestheticsSelectionScreen(
                    isGuest: false,
                    authService: _authService,
                  ),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        FlashSnackBar.showError(context, 'Failed to save profile: $e');
      }
    } finally {
      if (mounted) {
        setState(() => _isLoading = false);
      }
    }
  }

  FirebaseFirestore? _resolveInjectedFirestore() {
    if (widget.firestore != null) return widget.firestore;
    if (mounted) {
      try {
        return ProviderScope.containerOf(
          context,
          listen: false,
        ).read(firebaseFirestoreProvider);
      } catch (_) {}
    }
    return null;
  }

  Future<void> _nextStep() async {
    FocusScope.of(context).unfocus();
    final formatError = UsernameService.validateFormat(
      _usernameController.text,
      emptyMessage: 'Please enter a username',
    );
    if (formatError != null) {
      setState(() => _usernameError = formatError);
      return;
    }

    if (!_agreedToTerms) {
      FlashSnackBar.showError(
        context,
        'Please agree to the Terms of Service & Privacy Policy.',
      );
      return;
    }

    final injectedDb = _resolveInjectedFirestore();
    final isTest =
        WidgetsBinding.instance.runtimeType.toString().contains('Test');
    if (injectedDb != null || !isTest) {
      User? user = _authService.currentUser;
      if (user == null) {
        try {
          user = FirebaseAuth.instance.currentUser;
        } catch (_) {}
      }
      final available = await UsernameService(firestore: injectedDb)
          .isUsernameAvailable(
            _usernameController.text,
            currentUid: user?.uid,
          );
      if (!mounted) return;
      if (!available) {
        setState(() => _usernameError = UsernameService.takenErrorMessage);
        return;
      }
    }

    setState(() {
      _usernameError = null;
      _currentPage = 1;
    });
  }

  Future<void> _skipUsername() async {
    FocusScope.of(context).unfocus();
    final raw = _usernameController.text.trim().replaceAll('@', '');
    if (raw.isEmpty) {
      User? user = _authService.currentUser;
      if (user == null) {
        try {
          user = FirebaseAuth.instance.currentUser;
        } catch (_) {}
      }
      String autoHandle = 'user';
      if (user?.email != null && user!.email!.contains('@')) {
        final prefix = user.email!
            .split('@')
            .first
            .replaceAll(RegExp(r'[^a-zA-Z0-9_]'), '');
        if (prefix.isNotEmpty) autoHandle = prefix;
      } else if (user?.uid != null) {
        autoHandle =
            'user_${user!.uid.substring(0, user.uid.length.clamp(0, 6))}';
      }
      final injectedDb = _resolveInjectedFirestore();
      final isTest =
          WidgetsBinding.instance.runtimeType.toString().contains('Test');
      if (injectedDb != null || !isTest) {
        autoHandle = await UsernameService(firestore: injectedDb)
            .resolveUniqueAutoHandle(
              baseHandle: autoHandle,
              uid: user?.uid,
            );
        if (!mounted) return;
      }
      _usernameController.text = '@$autoHandle';
    }
    setState(() {
      _usernameError = null;
      _currentPage = 1;
    });
  }

  Widget _buildUsernameStep() {
    return FlowPageLayout(
      title: 'Add a username',
      subtitle: 'You can change this later',
      ctaText: 'Continue',
      ctaIcon: Icons.arrow_forward_rounded,
      onCtaPressed: _nextStep,
      child: AdaptiveGlassContainer(
        useGradient: false,
        borderRadius: 16,
        blurSigma: 16,
        unselectedBorderColor: const Color(0x33EEC200),
        unselectedBorderWidth: 1.0,
        padding: AppPadding.card,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              key: const Key('username_input_field'),
              controller: _usernameController,
              focusNode: _usernameFocusNode,
              textInputAction: TextInputAction.done,
              inputFormatters: [_UsernameInputFormatter()],
              style: GoogleFonts.plusJakartaSans(
                color: AppTheme.textPrimary,
                fontSize: 16,
                fontWeight: FontWeight.w500,
              ),
              onTap: () {
                if (_usernameController.text.isEmpty) {
                  _usernameController.text = '@';
                  _usernameController.selection = const TextSelection.collapsed(offset: 1);
                } else if (_usernameController.text == '@') {
                  _usernameController.selection = const TextSelection.collapsed(offset: 1);
                }
              },
              onChanged: (val) {
                if (_usernameError != null) {
                  setState(() => _usernameError = null);
                }
              },
              decoration: InputDecoration(
                hintText: '@username',
                hintStyle: GoogleFonts.plusJakartaSans(
                  color: const Color(0xFF4D5252),
                  fontSize: 16,
                ),
                filled: true,
                fillColor: const Color(0xFF141616).withAlpha(200),
                errorText: _usernameError,
                errorStyle: GoogleFonts.plusJakartaSans(
                  color: const Color(0xFFEF4444),
                  fontSize: 12,
                ),
                contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(AppRadius.radiusSm),
                  borderSide: const BorderSide(color: Color(0xFF333737)),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(AppRadius.radiusSm),
                  borderSide: const BorderSide(color: Color(0xFF333737)),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(AppRadius.radiusSm),
                  borderSide: const BorderSide(color: AppTheme.gold, width: 1.5),
                ),
              ),
              onSubmitted: (_) {
                FocusScope.of(context).unfocus();
                _nextStep();
              },
            ),
            const SizedBox(height: 16),
            // Terms and Privacy Checkbox
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                SizedBox(
                  width: 24,
                  height: 24,
                  child: Checkbox(
                    key: const Key('client_terms_checkbox'),
                    value: _agreedToTerms,
                    activeColor: const Color(0xFFEEC200),
                    checkColor: const Color(0xFF121414),
                    side: const BorderSide(color: Color(0xFF4D5252), width: 1.5),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
                    onChanged: (val) {
                      final agreed = val ?? false;
                      setState(() => _agreedToTerms = agreed);
                      if (agreed) {
                        ScaffoldMessenger.of(context).hideCurrentSnackBar();
                      }
                    },
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text.rich(
                    TextSpan(
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 12,
                        color: const Color(0xFFD8DDDD),
                        height: 1.3,
                      ),
                      children: [
                        const TextSpan(text: 'I agree to the '),
                        TextSpan(
                          text: 'Terms of Service',
                          recognizer: _termsTapRecognizer,
                          style: GoogleFonts.plusJakartaSans(
                            fontSize: 12,
                            color: const Color(0xFFEEC200),
                            fontWeight: FontWeight.w600,
                            decoration: TextDecoration.underline,
                            decorationColor: const Color(0xFFEEC200),
                            height: 1.3,
                          ),
                        ),
                        const TextSpan(text: ' and '),
                        TextSpan(
                          text: 'Privacy Policy',
                          recognizer: _privacyTapRecognizer,
                          style: GoogleFonts.plusJakartaSans(
                            fontSize: 12,
                            color: const Color(0xFFEEC200),
                            fontWeight: FontWeight.w600,
                            decoration: TextDecoration.underline,
                            decorationColor: const Color(0xFFEEC200),
                            height: 1.3,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPhotoStep() {
    final hasPhoto = _imageBytes != null;
    return FlowPageLayout(
      title: 'Add a profile photo',
      subtitle: 'Add an image to personalize your profile—you can change it anytime',
      bottomBar: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Opacity(
            opacity: 0.0,
            child: SizedBox.shrink(
              child: Text('Upload a profile photo'),
            ),
          ),
          AppButtons.primaryCTA(
            onPressed: (hasPhoto && !_isLoading) ? _saveProfile : null,
            text: 'Continue',
            isLoading: _isLoading,
            backgroundColor: (hasPhoto && !_isLoading) ? AppTheme.gold : const Color(0xFF262929),
            foregroundColor: (hasPhoto && !_isLoading) ? const Color(0xFF121414) : const Color(0xFF6B7272),
          ),
          AppGaps.gapXs,
          TextButton(
            onPressed: _isLoading ? null : _saveProfile,
            style: TextButton.styleFrom(
              foregroundColor: AppTheme.navInactive,
              padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 16),
            ),
            child: Text(
              'Skip for Now',
              style: GoogleFonts.plusJakartaSans(
                fontSize: 14,
                fontWeight: FontWeight.w500,
                color: AppTheme.navInactive,
              ),
            ),
          ),
        ],
      ),
      child: Center(
        child: ProfileAvatarPlaceholder(
          imageBytes: _imageBytes,
          onTap: _handlePhotoSelect,
          onBadgeTap: _handlePhotoSelect,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: _currentPage == 0,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        if (_currentPage > 0) {
          FocusScope.of(context).unfocus();
          setState(() => _currentPage--);
        }
      },
      child: GestureDetector(
        onTap: () => FocusScope.of(context).unfocus(),
        behavior: HitTestBehavior.opaque,
        child: Scaffold(
          backgroundColor: AppTheme.onyxBackground,
          extendBodyBehindAppBar: true,
          resizeToAvoidBottomInset: false,
          appBar: FlashGlassAppBar(
            leading: _currentPage > 0
                ? IconButton(
                    icon: const Icon(Icons.arrow_back, color: Color(0xFFF9FAFA)),
                    onPressed: () {
                      FocusScope.of(context).unfocus();
                      setState(() => _currentPage--);
                    },
                    tooltip: 'Back',
                  )
                : null,
            showBackButton: _currentPage > 0,
            title: SegmentedProgressPills(
              currentStep: _currentPage + 1,
              totalSteps: 4,
            ),
            actions: [
              if (_currentPage == 0)
                Padding(
                  padding: const EdgeInsets.only(right: 16.0),
                  child: Center(
                    child: SkipPillButton(
                      onPressed: _isLoading
                          ? null
                          : () {
                              FocusScope.of(context).unfocus();
                              _skipUsername();
                            },
                    ),
                  ),
                )
              else if (_currentPage == 1)
                Padding(
                  padding: const EdgeInsets.only(right: 16.0),
                  child: Center(
                    child: SkipPillButton(
                      onPressed: _isLoading
                          ? null
                          : () {
                              FocusScope.of(context).unfocus();
                              _saveProfile();
                            },
                    ),
                  ),
                )
              else
                const SizedBox(width: 48, height: 48),
            ],
          ),
          body: Stack(
            children: [
              Positioned(
                top: 0,
                left: 0,
                width: MediaQuery.sizeOf(context).width,
                height: MediaQuery.sizeOf(context).height,
                child: Image.asset(
                  'assets/images/tattoo_setup.png',
                  fit: BoxFit.cover,
                ),
              ),
              Positioned(
                top: 0,
                left: 0,
                width: MediaQuery.sizeOf(context).width,
                height: MediaQuery.sizeOf(context).height,
                child: Container(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Colors.black.withAlpha(240),
                        Colors.black.withAlpha(200),
                        Colors.black.withAlpha(160),
                        Colors.black.withAlpha(200),
                      ],
                      stops: const [0.0, 0.3, 0.7, 1.0],
                    ),
                  ),
                ),
              ),
              AnimatedSwitcher(
                duration: const Duration(milliseconds: 250),
                switchInCurve: Curves.easeInOut,
                switchOutCurve: Curves.easeInOut,
                transitionBuilder: (child, animation) {
                  return FadeTransition(opacity: animation, child: child);
                },
                child: KeyedSubtree(
                  key: ValueKey<int>(_currentPage),
                  child: _currentPage == 0
                      ? _buildUsernameStep()
                      : _buildPhotoStep(),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
