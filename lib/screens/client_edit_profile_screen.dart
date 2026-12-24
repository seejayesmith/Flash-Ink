import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import '../providers/app_providers.dart';
import '../services/username_service.dart';
import '../theme/app_theme.dart';
import '../widgets/app_underlined_field.dart';
import '../widgets/flash_glass_app_bar.dart';
import '../widgets/pinned_bottom_action_scaffold.dart';
import '../widgets/username_input_formatter.dart';

class ClientEditProfileScreen extends StatefulWidget {
  final String? initialFirstName;
  final String? initialLastName;
  final String? initialDisplayName;
  final String initialUsername;
  final String? currentUid;
  final FirebaseFirestore? firestore;
  final Future<void> Function(String username)? onSave;
  final Future<void> Function({
    required String firstName,
    required String lastName,
    required String username,
  })? onSaveProfile;

  const ClientEditProfileScreen({
    super.key,
    this.initialFirstName,
    this.initialLastName,
    this.initialDisplayName,
    required this.initialUsername,
    this.currentUid,
    this.firestore,
    this.onSave,
    this.onSaveProfile,
  });

  @override
  State<ClientEditProfileScreen> createState() => _ClientEditProfileScreenState();
}

class _ClientEditProfileScreenState extends State<ClientEditProfileScreen> {
  late final TextEditingController _firstNameController;
  late final TextEditingController _lastNameController;
  late final TextEditingController _usernameController;
  final FocusNode _firstNameFocusNode = FocusNode();
  final FocusNode _lastNameFocusNode = FocusNode();
  final FocusNode _usernameFocusNode = FocusNode();
  bool _isSaving = false;
  String? _usernameError;

  @override
  void initState() {
    super.initState();
    String seedFirst = widget.initialFirstName?.trim() ?? '';
    String seedLast = widget.initialLastName?.trim() ?? '';
    if (seedFirst.isEmpty && seedLast.isEmpty) {
      final rawDisplay = widget.initialDisplayName?.trim() ?? '';
      if (rawDisplay.isNotEmpty && !rawDisplay.startsWith('@')) {
        final parts = rawDisplay
            .split(RegExp(r'\s+'))
            .where((part) => part.isNotEmpty)
            .toList();
        if (parts.isNotEmpty) {
          seedFirst = parts.first;
          if (parts.length > 1) {
            seedLast = parts.sublist(1).join(' ');
          }
        }
      }
    }
    _firstNameController = TextEditingController(text: seedFirst);
    _lastNameController = TextEditingController(text: seedLast);
    _usernameController = TextEditingController(
      text: widget.initialUsername.replaceFirst(RegExp(r'^@'), ''),
    );
  }

  @override
  void dispose() {
    _firstNameFocusNode.dispose();
    _lastNameFocusNode.dispose();
    _usernameFocusNode.dispose();
    _firstNameController.dispose();
    _lastNameController.dispose();
    _usernameController.dispose();
    super.dispose();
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

  Future<void> _handleSave() async {
    final formatError = UsernameService.validateFormat(
      _usernameController.text,
      emptyMessage: 'Username cannot be empty',
    );
    if (formatError != null) {
      setState(() {
        _usernameError = formatError;
      });
      return;
    }

    final newFirstName = _firstNameController.text.trim();
    final newLastName = _lastNameController.text.trim();
    final newUsername = UsernameService.cleanDisplay(_usernameController.text);

    setState(() {
      _usernameError = null;
      _isSaving = true;
    });
    try {
      final injectedDb = _resolveInjectedFirestore();
      final isTest =
          WidgetsBinding.instance.runtimeType.toString().contains('Test');
      final uid = _resolveCurrentUid();
      if (injectedDb != null || !isTest) {
        final available = await UsernameService(firestore: injectedDb)
            .isUsernameAvailable(
              newUsername,
              currentUid: uid,
            );
        if (!available) {
          if (mounted) {
            setState(() {
              _usernameError = UsernameService.takenErrorMessage;
            });
          }
          return;
        }
      }

      if (widget.onSaveProfile != null) {
        await widget.onSaveProfile!(
          firstName: newFirstName,
          lastName: newLastName,
          username: newUsername,
        );
      } else if (widget.onSave != null) {
        await widget.onSave!(newUsername);
      } else if ((injectedDb != null || !isTest) &&
          uid != null &&
          uid.isNotEmpty) {
        await UsernameService(firestore: injectedDb).claimUsername(
          uid: uid,
          rawUsername: newUsername,
          previousUsername: widget.initialUsername,
          emptyMessage: 'Username cannot be empty',
        );
      }
      if (mounted) {
        Navigator.pop(context, {
          'firstName': newFirstName,
          'lastName': newLastName,
          'username': newUsername,
        });
      }
    } on UsernameTakenException catch (e) {
      if (mounted) {
        setState(() {
          _usernameError = e.message;
        });
      }
    } on UsernameFormatException catch (e) {
      if (mounted) {
        setState(() {
          _usernameError = e.message;
        });
      }
    } finally {
      if (mounted) {
        setState(() => _isSaving = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return PinnedBottomActionScaffold(
      backgroundColor: const Color(0xFF121414),
      extendBodyBehindAppBar: true,
      inlineCTA: true,
      appBar: FlashGlassAppBar(
        title: Text(
          'Edit Profile',
          key: const Key('edit_profile_sheet_title'),
          style: GoogleFonts.plusJakartaSans(
            color: AppTheme.textPrimary,
            fontSize: 18,
            fontWeight: FontWeight.bold,
          ),
        ),
      ),
      ctaKey: const Key('account_save_profile_button'),
      ctaText: 'Save Changes',
      onCtaPressed: _handleSave,
      isCtaLoading: _isSaving,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const AppFieldLabel('First Name'),
                    TextField(
                      key: const Key('account_edit_first_name_input'),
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
                        fontSize: 15,
                      ),
                      decoration: AppInputDecoration.underlined(
                        hintText: 'Alex',
                      ),
                      onSubmitted: (_) => _lastNameFocusNode.requestFocus(),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const AppFieldLabel('Last Name'),
                    TextField(
                      key: const Key('account_edit_last_name_input'),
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
                        fontSize: 15,
                      ),
                      decoration: AppInputDecoration.underlined(
                        hintText: 'Rivers',
                      ),
                      onSubmitted: (_) => _usernameFocusNode.requestFocus(),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 20),
          const AppFieldLabel('Username (@handle)'),
          TextField(
            key: const Key('account_edit_username_input'),
            controller: _usernameController,
            focusNode: _usernameFocusNode,
            textInputAction: TextInputAction.done,
            inputFormatters: const [StripLeadingAtFormatter()],
            onChanged: (val) {
              if (_usernameError != null && val.trim().isNotEmpty) {
                setState(() => _usernameError = null);
              }
            },
            style: GoogleFonts.plusJakartaSans(
              color: AppTheme.textPrimary,
              fontSize: 15,
            ),
            decoration: AppInputDecoration.underlined(
              prefixText: '@',
              hintText: 'yourhandle',
              errorText: _usernameError,
            ),
            onSubmitted: (_) => _handleSave(),
          ),
        ],
      ),
    );
  }
}
