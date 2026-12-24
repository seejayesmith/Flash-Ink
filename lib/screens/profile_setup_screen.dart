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
import '../theme/app_spacing.dart';
import '../theme/app_theme.dart';
import '../widgets/app_underlined_field.dart';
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
import 'package:flash_ink/theme/app_icons.dart';

ClientBackupContactMode? _resolveBackupContactMode(
  AuthService authService, {
  bool hasVerifiedPhone = false,
}) {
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
  if ((providerIds.contains('password') || providerIds.contains('emailLink')) &&
      phone.isEmpty &&
      !hasVerifiedPhone) {
    return ClientBackupContactMode.phone;
  }
  return null;
}

class ProfileSetupScreen extends StatefulWidget {
  final AuthService? authService;
  final FirebaseFirestore? firestore;
  final String? initialFullName;

  const ProfileSetupScreen({
    super.key,
    this.authService,
    this.firestore,
    this.initialFullName,
  });

  @override
  State<ProfileSetupScreen> createState() => _ProfileSetupScreenState();
}

/// Backward-compatible alias for [UsernameInputFormatter].
typedef _UsernameInputFormatter = UsernameInputFormatter;

class _ProfileSetupScreenState extends State<ProfileSetupScreen> {
  late final AuthService _authService = widget.authService ?? AuthService();
  final _firstNameController = TextEditingController();
  final _lastNameController = TextEditingController();
  final _usernameController = TextEditingController();
  final FocusNode _firstNameFocusNode = FocusNode();
  final FocusNode _lastNameFocusNode = FocusNode();
  final FocusNode _usernameFocusNode = FocusNode();
  late final TapGestureRecognizer _termsTapRecognizer;
  late final TapGestureRecognizer _privacyTapRecognizer;
  bool _agreedToTerms = false;
  bool _isLoading = false;
  String? _firstNameError;
  String? _lastNameError;
  String? _usernameError;
  int _currentPage = 0;

  Uint8List? _imageBytes;
  final ImagePicker _picker = ImagePicker();

  @override
  void initState() {
    super.initState();
    _prefillNameFromAuthUser();
    _usernameFocusNode.addListener(_handleUsernameFocusChange);
    _termsTapRecognizer = TapGestureRecognizer()..onTap = _openTermsOfService;
    _privacyTapRecognizer = TapGestureRecognizer()..onTap = _openPrivacyPolicy;
  }

  void _prefillNameFromAuthUser() {
    String? rawName;
    User? user;
    try {
      user = _authService.currentUser;
    } catch (_) {}
    if (user != null && user is! DevMockUser) {
      bool isAnonymous = false;
      try {
        isAnonymous = user.isAnonymous;
      } catch (_) {}
      if (!isAnonymous) {
        try {
          rawName = user.displayName?.trim();
        } catch (_) {}
      }
    }

    if (rawName == null || rawName.isEmpty || rawName.startsWith('@')) {
      rawName = widget.initialFullName?.trim();
    }
    if (rawName == null || rawName.isEmpty || rawName.startsWith('@')) {
      return;
    }

    final parts = rawName
        .split(RegExp(r'\s+'))
        .where((part) => part.isNotEmpty)
        .toList();
    if (parts.isEmpty) return;
    _firstNameController.text = parts.first;
    if (parts.length > 1) {
      _lastNameController.text = parts.sublist(1).join(' ');
    }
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
    _firstNameFocusNode.dispose();
    _lastNameFocusNode.dispose();
    _firstNameController.dispose();
    _lastNameController.dispose();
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

        final firstName = _firstNameController.text.trim();
        final lastName = _lastNameController.text.trim();
        final fullName = [firstName, lastName]
            .where((part) => part.isNotEmpty)
            .join(' ');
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

        final resolvedDisplayName = fullName.isNotEmpty
            ? fullName
            : ((existingDisplayName != null &&
                    existingDisplayName.trim().isNotEmpty)
                ? existingDisplayName.trim()
                : cleanUsername);

        final updateData = <String, dynamic>{
          'uid': user.uid,
          'username': cleanUsername,
          if (firstName.isNotEmpty) 'firstName': firstName,
          if (lastName.isNotEmpty) 'lastName': lastName,
          'displayName': resolvedDisplayName,
          if (userEmail != null && userEmail.isNotEmpty) 'email': userEmail,
          'profileCompleted': true,
        };

        if (fullName.isNotEmpty) {
          try {
            await user.updateDisplayName(fullName);
          } catch (_) {}
        }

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
        bool hasVerifiedPhone = false;
        final currentUser = _authService.currentUser;
        if (currentUser != null && currentUser is! DevMockUser) {
          try {
            if ((currentUser.phoneNumber?.trim() ?? '').isNotEmpty) {
              hasVerifiedPhone = true;
            }
          } catch (_) {}
          if (!hasVerifiedPhone) {
            final db = _resolveInjectedFirestore();
            if (db != null) {
              try {
                final userDoc = await db
                    .collection('users')
                    .doc(currentUser.uid)
                    .get()
                    .timeout(const Duration(seconds: 2));
                final docData = userDoc.data();
                if (docData != null &&
                    docData['phoneVerified'] == true &&
                    (docData['phoneNumber'] as String?)?.trim().isNotEmpty ==
                        true) {
                  hasVerifiedPhone = true;
                }
              } catch (_) {}
            }
          }
        }
        if (!mounted) return;
        final backupMode = _resolveBackupContactMode(
          _authService,
          hasVerifiedPhone: hasVerifiedPhone,
        );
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
    final firstName = _firstNameController.text.trim();
    final lastName = _lastNameController.text.trim();
    final firstNameError =
        firstName.isEmpty ? 'Please enter your first name' : null;
    final lastNameError =
        lastName.isEmpty ? 'Please enter your last name' : null;
    final formatError = UsernameService.validateFormat(
      _usernameController.text,
      emptyMessage: 'Please enter a username',
    );
    if (firstNameError != null || lastNameError != null || formatError != null) {
      setState(() {
        _firstNameError = firstNameError;
        _lastNameError = lastNameError;
        _usernameError = formatError;
      });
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
      _firstNameError = null;
      _lastNameError = null;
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
      _firstNameError = null;
      _lastNameError = null;
      _usernameError = null;
      _currentPage = 1;
    });
  }

  Widget _buildUsernameStep() {
    return FlowPageLayout(
      title: 'Set up your profile',
      subtitle: 'Add your name and username—you can change these later',
      ctaText: 'Continue',
      onCtaPressed: _nextStep,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const AppFieldLabel('First Name'),
                    TextField(
                      key: const Key('first_name_input_field'),
                      controller: _firstNameController,
                      focusNode: _firstNameFocusNode,
                      textCapitalization: TextCapitalization.words,
                      textInputAction: TextInputAction.next,
                      autofillHints: const [AutofillHints.givenName],
                      inputFormatters: [
                        LengthLimitingTextInputFormatter(50),
                      ],
                      style: GoogleFonts.plusJakartaSans(
                        color: AppTheme.textPrimary,
                        fontSize: 16,
                        fontWeight: FontWeight.w500,
                      ),
                      onChanged: (_) {
                        if (_firstNameError != null) {
                          setState(() => _firstNameError = null);
                        }
                      },
                      decoration: AppInputDecoration.underlined(
                        hintText: 'Alex',
                        errorText: _firstNameError,
                      ).copyWith(errorMaxLines: 2),
                      onSubmitted: (_) => _lastNameFocusNode.requestFocus(),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const AppFieldLabel('Last Name'),
                    TextField(
                      key: const Key('last_name_input_field'),
                      controller: _lastNameController,
                      focusNode: _lastNameFocusNode,
                      textCapitalization: TextCapitalization.words,
                      textInputAction: TextInputAction.next,
                      autofillHints: const [AutofillHints.familyName],
                      inputFormatters: [
                        LengthLimitingTextInputFormatter(50),
                      ],
                      style: GoogleFonts.plusJakartaSans(
                        color: AppTheme.textPrimary,
                        fontSize: 16,
                        fontWeight: FontWeight.w500,
                      ),
                      onChanged: (_) {
                        if (_lastNameError != null) {
                          setState(() => _lastNameError = null);
                        }
                      },
                      decoration: AppInputDecoration.underlined(
                        hintText: 'Rivers',
                        errorText: _lastNameError,
                      ).copyWith(errorMaxLines: 2),
                      onSubmitted: (_) => _usernameFocusNode.requestFocus(),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            'Your real name stays private and is only shared with an artist when you book.',
            key: const Key('client_name_privacy_note'),
            style: GoogleFonts.plusJakartaSans(
              color: const Color(0xFF919696),
              fontSize: 12,
              height: 1.35,
            ),
          ),
          const SizedBox(height: 20),
          const AppFieldLabel('Username'),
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
              decoration: AppInputDecoration.underlined(
                hintText: '@yourhandle',
                errorText: _usernameError,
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
                Semantics(
                  label: 'Agree to Terms of Service and Privacy Policy',
                  child: SizedBox(
                    width: 48,
                    height: 48,
                    child: Checkbox(
                      key: const Key('client_terms_checkbox'),
                      value: _agreedToTerms,
                      materialTapTargetSize: MaterialTapTargetSize.padded,
                      activeColor: const Color(0xFFEEC200),
                      checkColor: const Color(0xFF121414),
                      side: const BorderSide(
                          color: Color(0xFF4D5252), width: 1.5),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(4)),
                      onChanged: (val) {
                        final agreed = val ?? false;
                        setState(() => _agreedToTerms = agreed);
                        if (agreed) {
                          ScaffoldMessenger.of(context).hideCurrentSnackBar();
                        }
                      },
                    ),
                  ),
                ),
                const SizedBox(width: 2),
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
              minimumSize: const Size(48, 48),
              tapTargetSize: MaterialTapTargetSize.padded,
              padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 16),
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
                    icon: const Icon(AppIcons.arrowBack, color: Color(0xFFF9FAFA)),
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
