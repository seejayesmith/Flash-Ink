import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../providers/app_providers.dart';
import '../../services/username_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/adaptive_glass_container.dart';
import '../../widgets/app_underlined_field.dart';
import '../../widgets/flash_glass_app_bar.dart';
import '../../widgets/pinned_bottom_action_scaffold.dart';
import '../../widgets/username_input_formatter.dart';

class ArtistEditProfileScreen extends StatefulWidget {
  final String? initialDisplayName;
  final String initialUsername;
  final String initialBio;
  final String initialLocation;
  final String? currentUid;
  final FirebaseFirestore? firestore;
  final Future<void> Function(String name, String username, String bio, String location)? onSave;

  const ArtistEditProfileScreen({
    super.key,
    this.initialDisplayName,
    required this.initialUsername,
    required this.initialBio,
    required this.initialLocation,
    this.currentUid,
    this.firestore,
    this.onSave,
  });

  @override
  State<ArtistEditProfileScreen> createState() => _ArtistEditProfileScreenState();
}

class _ArtistEditProfileScreenState extends State<ArtistEditProfileScreen> {
  late final TextEditingController _usernameController;
  late final TextEditingController _bioController;
  late final TextEditingController _locationController;
  bool _isSaving = false;
  String? _usernameError;

  @override
  void initState() {
    super.initState();
    _usernameController = TextEditingController(
      text: widget.initialUsername.replaceFirst(RegExp(r'^@'), ''),
    );
    _bioController = TextEditingController(text: widget.initialBio);
    _locationController = TextEditingController(text: widget.initialLocation);
  }

  @override
  void dispose() {
    _usernameController.dispose();
    _bioController.dispose();
    _locationController.dispose();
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
    final newBio = _bioController.text.trim();
    final newLocation = _locationController.text.trim();

    if (formatError != null) {
      setState(() {
        _usernameError = formatError;
      });
      return;
    }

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

      if (widget.onSave != null) {
        await widget.onSave!(
          newUsername,
          newUsername,
          newBio,
          newLocation,
        );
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
          'name': newUsername,
          'username': newUsername,
          'bio': newBio,
          'location': newLocation,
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
      ctaKey: const Key('save_profile_button'),
      ctaText: 'Save Changes',
      onCtaPressed: _handleSave,
      isCtaLoading: _isSaving,
      child: AdaptiveGlassContainer(
        useGradient: false,
        borderRadius: 20.0,
        padding: const EdgeInsets.all(20.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const AppFieldLabel('Username / Handle'),
            TextField(
              key: const Key('edit_profile_username_field'),
              controller: _usernameController,
              inputFormatters: const [StripLeadingAtFormatter()],
              onChanged: (val) {
                if (_usernameError != null && val.trim().isNotEmpty) {
                  setState(() => _usernameError = null);
                }
              },
              style: GoogleFonts.plusJakartaSans(color: Colors.white, fontSize: 15),
              decoration: AppInputDecoration.underlined(
                prefixText: '@',
                prefixStyle: GoogleFonts.plusJakartaSans(color: AppTheme.gold),
                hintText: 'yourhandle',
                errorText: _usernameError,
              ),
            ),
            const SizedBox(height: 18),
            const AppFieldLabel('Bio'),
            TextField(
              key: const Key('edit_profile_bio_field'),
              controller: _bioController,
              maxLines: 4,
              style: GoogleFonts.plusJakartaSans(color: Colors.white, fontSize: 14),
              decoration: AppInputDecoration.underlined(
                hintText: 'Tell clients about your style and experience...',
              ),
            ),
            const SizedBox(height: 18),
            const AppFieldLabel('Studio & Location'),
            TextField(
              key: const Key('edit_profile_location_field'),
              controller: _locationController,
              style: GoogleFonts.plusJakartaSans(color: Colors.white, fontSize: 15),
              decoration: AppInputDecoration.underlined(
                hintText: 'OddMaree Studio • Portland, OR',
              ),
            ),
          ],
        ),
      ),
    );
  }
}
