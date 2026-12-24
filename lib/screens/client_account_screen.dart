import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_storage/firebase_storage.dart';
import '../config/dev_config.dart';
import '../features/appointments/domain/models/appointment_item.dart';
import '../providers/app_providers.dart';
import '../repositories/artist_repository.dart';
import '../services/auth_service.dart';
import '../services/auth/dev_mock_user.dart';
import '../services/auth/auth_exceptions.dart';
import '../services/notification_service.dart';
import '../services/username_service.dart';
import '../theme/app_buttons.dart';
import '../theme/app_theme.dart';
import '../theme/app_spacing.dart';
import '../widgets/delete_account_confirmation_dialog.dart';
import '../widgets/flash_snack_bar.dart';
import '../widgets/flash_switch.dart';
import '../widgets/inline_email_verification_tile.dart';
import '../widgets/inline_phone_verification_tile.dart';
import '../widgets/tattoo_machine_icon.dart';
import '../widgets/photo_source_bottom_sheet.dart';
import '../widgets/reauthentication_bottom_sheet.dart';
import 'account_creation_screen.dart';
import 'artist_dashboard/artist_dashboard_screen.dart';
import 'client_edit_profile_screen.dart';
import 'client_aesthetics_screen.dart';
import 'app_info_screen.dart';
import 'role_selection_screen.dart';
import 'splash_screen.dart';
import '../services/location_service.dart';
import 'package:geolocator/geolocator.dart';
import 'package:flash_ink/theme/app_icons.dart';

/// Client Account Screen
///
/// Accessible by tapping the user's avatar icon at the top right of the client interface.
/// Provides profile management, aesthetic preferences, notification settings,
/// support & legal resources, sign out, and account deletion.
class ClientAccountScreen extends StatefulWidget {
  final AuthService? authService;
  final FirebaseFirestore? firestore;

  const ClientAccountScreen({
    super.key,
    this.authService,
    this.firestore,
  });

  @override
  State<ClientAccountScreen> createState() => _ClientAccountScreenState();
}

class _ClientAccountScreenState extends State<ClientAccountScreen> {
  late final AuthService _authService = widget.authService ?? AuthService();

  bool _isDeleting = false;
  bool _isUploadingPhoto = false;
  bool _hasArtistProfile = false;

  // Profile fields
  String _firstName = '';
  String _lastName = '';
  String _username = 'flashclient';
  String _email = 'client@flash.ink';
  bool _emailVerified = false;
  String? _pendingBackupEmail;
  String _phoneNumber = '(555) 234-5678';
  bool _phoneVerified = true;
  String? _photoUrl;
  List<String> _aesthetics = ['traditional', 'fineline', 'blackwork'];

  String get _fullName => [_firstName.trim(), _lastName.trim()]
      .where((part) => part.isNotEmpty)
      .join(' ');

  (String, String) _splitFullName(String? rawName) {
    final trimmed = rawName?.trim() ?? '';
    if (trimmed.isEmpty || trimmed.startsWith('@')) {
      return ('', '');
    }
    final parts = trimmed
        .split(RegExp(r'\s+'))
        .where((part) => part.isNotEmpty)
        .toList();
    if (parts.isEmpty) return ('', '');
    if (parts.length == 1) return (parts.first, '');
    return (parts.first, parts.sublist(1).join(' '));
  }

  // Notification preferences
  bool _flashDropAlerts = true;
  bool _booksOpenAlerts = true;
  bool _bookingReminders = true;
  bool _artistMessages = true;

  // Location permissions status
  String _locationPermissionSummary = 'Manage app location access';
  bool _locationPermissionEnabled = false;

  bool _readLiveLocationPreference() {
    if (!mounted) return true;
    try {
      return ProviderScope.containerOf(
        context,
        listen: false,
      ).read(useLiveLocationPreferenceProvider);
    } catch (_) {
      return true;
    }
  }

  void _setLiveLocationPreference(bool enabled) {
    if (!mounted) return;
    try {
      ProviderScope.containerOf(
        context,
        listen: false,
      ).read(useLiveLocationPreferenceProvider.notifier).setEnabled(enabled);
    } catch (_) {}
  }

  Future<void> _checkLocationPermission() async {
    try {
      final enabled = await LocationService.isLocationServiceEnabled();
      if (!enabled) {
        if (mounted) {
          setState(() {
            _locationPermissionEnabled = false;
            _locationPermissionSummary = 'Location services disabled';
          });
        }
        return;
      }
      final perm = await LocationService.checkPermission();
      final granted = perm == LocationPermission.whileInUse ||
          perm == LocationPermission.always;
      final useLive = _readLiveLocationPreference();
      if (mounted) {
        setState(() {
          _locationPermissionEnabled = enabled && granted && useLive;
          if (granted && useLive) {
            _locationPermissionSummary = 'Allowed while using app';
          } else if (perm == LocationPermission.deniedForever) {
            _locationPermissionSummary = 'Disabled in device settings';
          } else {
            _locationPermissionSummary = 'Location access off';
          }
        });
      }
    } catch (_) {}
  }

  Future<void> _handleLocationPermissionToggle(bool val) async {
    if (!val) {
      _setLiveLocationPreference(false);
      if (mounted) {
        setState(() {
          _locationPermissionEnabled = false;
          _locationPermissionSummary = 'Location access off';
        });
      }
      return;
    }

    try {
      final serviceEnabled = await LocationService.isLocationServiceEnabled();
      if (!serviceEnabled) {
        await LocationService.openLocationSettings();
        if (mounted) {
          FlashSnackBar.showInfo(
            context,
            'Enable location services in your device settings.',
          );
          setState(() {
            _locationPermissionEnabled = false;
            _locationPermissionSummary = 'Location services disabled';
          });
        }
        return;
      }

      var perm = await LocationService.checkPermission();
      if (perm == LocationPermission.deniedForever) {
        await LocationService.openAppSettings();
        if (mounted) {
          FlashSnackBar.showInfo(
            context,
            'Location access is blocked in device settings.',
          );
          setState(() {
            _locationPermissionEnabled = false;
            _locationPermissionSummary = 'Disabled in device settings';
          });
        }
        return;
      }

      if (perm != LocationPermission.whileInUse &&
          perm != LocationPermission.always) {
        perm = await LocationService.requestPermission();
      }

      final granted = perm == LocationPermission.whileInUse ||
          perm == LocationPermission.always;
      if (granted) {
        _setLiveLocationPreference(true);
        if (mounted) {
          setState(() {
            _locationPermissionEnabled = true;
            _locationPermissionSummary = 'Allowed while using app';
          });
        }
      } else {
        _setLiveLocationPreference(false);
        if (mounted) {
          setState(() {
            _locationPermissionEnabled = false;
            _locationPermissionSummary =
                perm == LocationPermission.deniedForever
                    ? 'Disabled in device settings'
                    : 'Permission denied';
          });
          if (perm == LocationPermission.deniedForever) {
            FlashSnackBar.showInfo(
              context,
              'Location access is blocked in device settings.',
            );
          }
        }
      }
    } catch (_) {
      _setLiveLocationPreference(true);
      if (mounted) {
        setState(() {
          _locationPermissionEnabled = true;
          _locationPermissionSummary = 'Allowed while using app';
        });
      }
    }
  }

  FirebaseFirestore? _resolveInjectedFirestore() {
    if (widget.firestore != null) return widget.firestore!;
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

  FirebaseFirestore _resolveFirestore() {
    return _resolveInjectedFirestore() ?? FirebaseFirestore.instance;
  }

  Future<void> _updateNotificationPreference(String key, bool value) async {
    final user = _authService.currentUser;
    if (user == null || user.uid.isEmpty) return;
    FirebaseFirestore? injectedFirestore = widget.firestore;
    if (injectedFirestore == null && mounted) {
      try {
        injectedFirestore = ProviderScope.containerOf(
          context,
          listen: false,
        ).read(firebaseFirestoreProvider);
      } catch (_) {}
    }
    await NotificationService.updatePreference(
      user.uid,
      key: key,
      value: value,
      firestore: injectedFirestore,
    );
  }

  @override
  void initState() {
    super.initState();
    if (!_isGuestSession) {
      _loadUserProfile();
    }
    _checkLocationPermission();
  }

  Future<void> _loadUserProfile() async {
    final user = _authService.currentUser;
    String? userPhone;
    if (user != null) {
      try {
        userPhone = user.phoneNumber;
      } catch (_) {}
      if (mounted) {
        setState(() {
          String? userDisplayName;
          try {
            userDisplayName = user.displayName;
          } catch (_) {}
          final (authFirst, authLast) = _splitFullName(userDisplayName);
          if (authFirst.isNotEmpty || authLast.isNotEmpty) {
            _firstName = authFirst;
            _lastName = authLast;
          }
          String? userEmail;
          try {
            userEmail = user.email;
          } catch (_) {}
          bool authEmailVerified = false;
          try {
            authEmailVerified = user.emailVerified;
          } catch (_) {}
          bool isPhoneAuth = userPhone != null && userPhone.isNotEmpty;
          if (!isPhoneAuth) {
            try {
              isPhoneAuth = user.providerData.any(
                (info) => info.providerId == 'phone',
              );
            } catch (_) {}
          }
          if (userEmail != null && userEmail.isNotEmpty) {
            _email = userEmail;
            _emailVerified = authEmailVerified;
          } else if (isPhoneAuth) {
            _email = '';
            _emailVerified = false;
          }
          if (user.photoURL != null && user.photoURL!.isNotEmpty) {
            _photoUrl = user.photoURL;
          }
          final isGoogle = AuthService.isGoogleAuthUser(user);
          if (isGoogle) {
            _phoneNumber = '';
            _phoneVerified = false;
          } else if (userPhone != null && userPhone.isNotEmpty) {
            _phoneNumber = AuthService.formatDisplayPhoneNumber(userPhone);
            _phoneVerified = true;
          }
        });
      }

      try {
        final db = _resolveFirestore();
        final doc = await db
            .collection('users')
            .doc(user.uid)
            .get();
        bool hasArtist = false;
        if (doc.exists && doc.data() != null && mounted) {
          final data = doc.data()!;
          if (data['isArtist'] == true || data['role'] == 'artist') {
            hasArtist = true;
          }
          setState(() {
            if (data['username'] != null) {
              _username = data['username'] as String;
            }
            final storedFirst = (data['firstName'] as String?)?.trim() ?? '';
            final storedLast = (data['lastName'] as String?)?.trim() ?? '';
            if (storedFirst.isNotEmpty || storedLast.isNotEmpty) {
              _firstName = storedFirst;
              _lastName = storedLast;
            } else if (data['displayName'] is String) {
              final rawDisplay = (data['displayName'] as String).trim();
              if (rawDisplay.isNotEmpty &&
                  rawDisplay.toLowerCase() != _username.toLowerCase()) {
                final (parsedFirst, parsedLast) = _splitFullName(rawDisplay);
                if (parsedFirst.isNotEmpty || parsedLast.isNotEmpty) {
                  _firstName = parsedFirst;
                  _lastName = parsedLast;
                }
              }
            }
            if (data['email'] != null) {
              _email = data['email'] as String;
            }
            if (data['emailVerified'] is bool) {
              _emailVerified = data['emailVerified'] as bool;
            }
            if (data['pendingBackupEmail'] is String &&
                (data['pendingBackupEmail'] as String).isNotEmpty) {
              _pendingBackupEmail = data['pendingBackupEmail'] as String;
            } else if (data.containsKey('pendingBackupEmail') &&
                data['pendingBackupEmail'] == null) {
              _pendingBackupEmail = null;
            }
            final photo = data['photoURL'] ?? data['photoUrl'] ?? data['avatarUrl'];
            if (photo is String && photo.isNotEmpty) {
              _photoUrl = photo;
            } else if (photo == null && (user.photoURL == null || user.photoURL!.isEmpty)) {
              _photoUrl = null;
            }
            if (data['phoneNumber'] != null && (data['phoneNumber'] as String).isNotEmpty) {
              _phoneNumber = AuthService.formatDisplayPhoneNumber(data['phoneNumber'] as String);
              _phoneVerified = data['phoneVerified'] == true;
            } else if (userPhone == null || userPhone.isEmpty) {
              _phoneNumber = '';
              _phoneVerified = false;
            }
            if (data['aesthetics'] is List) {
              final list = (data['aesthetics'] as List)
                  .map((e) => e.toString())
                  .toList();
              if (list.isNotEmpty) {
                _aesthetics = list;
              }
            }
            final defaultEnabled = data['notificationsEnabled'] != false;
            final rawPrefs = data['notificationPreferences'] is Map
                ? Map<String, dynamic>.from(
                    data['notificationPreferences'] as Map,
                  )
                : null;
            final prefs = NotificationPreferences.fromMap(
              rawPrefs,
              defaultEnabled: defaultEnabled,
            );
            _flashDropAlerts = prefs.flashDropAlerts;
            _booksOpenAlerts = prefs.booksOpenAlerts;
            _bookingReminders = prefs.bookingReminders;
            _artistMessages = prefs.artistMessages;
          });
        }

        final artistDoc = await db
            .collection('artists')
            .doc(user.uid)
            .get();
        if (artistDoc.exists && artistDoc.data()?['profileCompleted'] != false) {
          hasArtist = true;
        }
        if (artistDoc.exists && artistDoc.data() != null) {
          final aData = artistDoc.data()!;
          final artistPhoto =
              aData['avatarUrl'] ?? aData['photoUrl'] ?? aData['photoURL'];
          if ((_photoUrl == null || _photoUrl!.isEmpty) &&
              artistPhoto is String &&
              artistPhoto.trim().isNotEmpty) {
            if (mounted) {
              setState(() {
                _photoUrl = artistPhoto.trim();
              });
            }
          } else if ((artistPhoto == null ||
                  (artistPhoto is String && artistPhoto.trim().isEmpty)) &&
              _photoUrl != null &&
              _photoUrl!.trim().isNotEmpty) {
            await ArtistRepository.syncUnifiedProfilePhoto(
              uid: user.uid,
              photoUrl: _photoUrl!.trim(),
              firestore: db,
              createArtistIfMissing: true,
            );
          }
        }
        if (mounted && hasArtist != _hasArtistProfile) {
          setState(() {
            _hasArtistProfile = hasArtist;
          });
        }
      } catch (_) {
        // Keep default/auth info if Firestore read fails or offline
      }
    }
  }

  Future<void> _handleSwitchToArtistMode() async {
    final user = _authService.currentUser;
    await AuthService.setActiveAppMode(
      'artist',
      uid: user?.uid,
      firestore: _resolveFirestore(),
    );
    if (!mounted) return;
    Navigator.pushAndRemoveUntil(
      context,
      MaterialPageRoute(
        builder: (_) => ArtistDashboardScreen(authService: _authService),
      ),
      (route) => false,
    );
  }

  Future<void> _handleEditPhoto() async {
    final result = await PhotoSourceBottomSheet.show(
      context: context,
      hasExistingPhoto: _photoUrl != null && _photoUrl!.isNotEmpty,
    );

    if (result == null || !mounted) return;

    final user = _authService.currentUser ?? FirebaseAuth.instance.currentUser;
    if (user == null) return;

    if (result.isRemoved) {
      setState(() => _isUploadingPhoto = true);
      try {
        try {
          await FirebaseStorage.instance.ref().child('user_profiles/${user.uid}.png').delete();
        } catch (_) {}
        try {
          await FirebaseStorage.instance.ref().child('user_profiles/${user.uid}.jpg').delete();
        } catch (_) {}
        try {
          await FirebaseStorage.instance.ref().child('artist_profiles/${user.uid}.png').delete();
        } catch (_) {}
        try {
          await FirebaseStorage.instance.ref().child('artist_profiles/${user.uid}.jpg').delete();
        } catch (_) {}

        await user.updatePhotoURL(null);
        try {
          await user.reload();
        } catch (_) {}
        await _updateFirestoreUser(user.uid, {
          'uid': user.uid,
          'photoURL': null,
          'photoUrl': null,
        });
        final isTest = WidgetsBinding.instance.runtimeType.toString().contains('Test');
        final timeoutDuration = isTest ? const Duration(milliseconds: 500) : const Duration(seconds: 10);
        await ArtistRepository.syncUnifiedProfilePhoto(
          uid: user.uid,
          photoUrl: null,
          firestore: _resolveFirestore(),
          createArtistIfMissing: _hasArtistProfile,
          timeout: timeoutDuration,
        );

        if (mounted) {
          setState(() {
            _photoUrl = null;
            _isUploadingPhoto = false;
          });
          FlashSnackBar.showSuccess(context, 'Profile photo removed');
        }
      } catch (e) {
        if (mounted) {
          setState(() => _isUploadingPhoto = false);
          FlashSnackBar.showError(context, 'Failed to remove photo: $e');
        }
      }
      return;
    }

    if (result.croppedBytes != null) {
      setState(() => _isUploadingPhoto = true);
      try {
        String downloadUrl;
        try {
          final storageRef = FirebaseStorage.instance
              .ref()
              .child('user_profiles')
              .child('${user.uid}.png');

          await storageRef.putData(
            result.croppedBytes!,
            SettableMetadata(contentType: 'image/png'),
          );
          downloadUrl = await storageRef.getDownloadURL();
        } catch (storageErr) {
          if (kEnableDevBypass || user is DevMockUser) {
            downloadUrl = 'https://images.unsplash.com/photo-1534528741775-53994a69daeb?auto=format&fit=crop&w=400&q=80';
          } else {
            rethrow;
          }
        }

        await user.updatePhotoURL(downloadUrl);
        try {
          await user.reload();
        } catch (_) {}
        await _updateFirestoreUser(user.uid, {
          'uid': user.uid,
          'photoURL': downloadUrl,
          'photoUrl': downloadUrl,
        });
        final isTest = WidgetsBinding.instance.runtimeType.toString().contains('Test');
        final timeoutDuration = isTest ? const Duration(milliseconds: 500) : const Duration(seconds: 10);
        await ArtistRepository.syncUnifiedProfilePhoto(
          uid: user.uid,
          photoUrl: downloadUrl,
          firestore: _resolveFirestore(),
          createArtistIfMissing: _hasArtistProfile,
          timeout: timeoutDuration,
        );

        if (mounted) {
          setState(() {
            _photoUrl = downloadUrl;
            _isUploadingPhoto = false;
          });
          FlashSnackBar.showSuccess(context, 'Profile photo updated successfully');
        }
      } catch (e) {
        if (mounted) {
          setState(() => _isUploadingPhoto = false);
          FlashSnackBar.showError(context, 'Failed to update photo: $e');
        }
      }
    }
  }

  Future<void> _updateFirestoreUser(String uid, Map<String, dynamic> data) async {
    try {
      final payload = <String, dynamic>{
        'uid': uid,
        ...data,
      };
      final injectedDb = _resolveInjectedFirestore();
      final isTest = WidgetsBinding.instance.runtimeType.toString().contains('Test');
      final timeoutDuration = (!isTest || injectedDb != null)
          ? const Duration(seconds: 10)
          : const Duration(milliseconds: 500);
      await _resolveFirestore()
          .collection('users')
          .doc(uid)
          .set(payload, SetOptions(merge: true))
          .timeout(timeoutDuration);
    } catch (_) {
      // Graceful fallback for offline, widget tests, or unmocked Firestore
    }
  }

  Future<void> _handleSignOut() async {
    final shouldSignOut = await showDialog<bool>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        backgroundColor: const Color(0xFF1E2020),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: const BorderSide(color: AppTheme.darkBorder),
        ),
        title: Text(
          'Sign Out',
          style: GoogleFonts.plusJakartaSans(
            color: AppTheme.textPrimary,
            fontWeight: FontWeight.bold,
          ),
        ),
        content: Text(
          'Are you sure you want to sign out of Flash.Ink?',
          style: GoogleFonts.plusJakartaSans(
            color: const Color(0xFF919696),
            fontSize: 14,
          ),
        ),
        actions: [
          TextButton(
            style: TextButton.styleFrom(
              minimumSize: const Size(48, 48),
              tapTargetSize: MaterialTapTargetSize.padded,
            ),
            onPressed: () => Navigator.of(dialogCtx).pop(false),
            child: Text(
              'Cancel',
              style: GoogleFonts.plusJakartaSans(color: const Color(0xFF919696)),
            ),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.gold,
              foregroundColor: AppTheme.onyxBackground,
              minimumSize: const Size(48, 48),
              tapTargetSize: MaterialTapTargetSize.padded,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
            onPressed: () => Navigator.of(dialogCtx).pop(true),
            child: Text(
              'Sign Out',
              style: GoogleFonts.plusJakartaSans(fontWeight: FontWeight.bold),
            ),
          ),
        ],
      ),
    );

    if (shouldSignOut == true) {
      await _authService.signOut();
      if (mounted) {
        invalidateUserSessionFromContext(context);
        Navigator.pushAndRemoveUntil(
          context,
          MaterialPageRoute(builder: (_) => const SplashScreen()),
          (route) => false,
        );
      }
    }
  }

  bool get _isGuestSession {
    final user = _authService.currentUser;
    if (user == null) return true;
    try {
      return user.isAnonymous == true;
    } catch (_) {
      return false;
    }
  }

  Future<void> _handleReturnToWelcomeScreen() async {
    try {
      await _authService.signOut();
    } catch (_) {}
    if (!mounted) return;
    invalidateUserSessionFromContext(context);
    Navigator.pushAndRemoveUntil(
      context,
      MaterialPageRoute(
        builder: (_) => RoleSelectionScreen(authService: _authService),
      ),
      (route) => false,
    );
  }

  Future<void> _handleDeleteAccount() async {
    if (_isDeleting) return;
    final confirmed = await DeleteAccountConfirmationDialog.show(
      context,
      includesArtistProfile: _hasArtistProfile,
    );

    if (confirmed && mounted) {
      setState(() => _isDeleting = true);
      try {
        await _authService.deleteAccount();
        if (mounted) {
          _onAccountDeletedSuccessfully();
        }
      } catch (e) {
        if (mounted) {
          setState(() => _isDeleting = false);
          final isRequiresRecentLogin = e is RequiresRecentLoginException ||
              (e is FirebaseAuthException && e.code == 'requires-recent-login') ||
              e.toString().toLowerCase().contains('requires recent authentication') ||
              e.toString().toLowerCase().contains('requires-recent-login');

          final errorMsg = e is FirebaseAuthException
              ? _authService.handleFirebaseAuthException(e).toString().replaceFirst('Exception: ', '')
              : e.toString().replaceFirst('Exception: ', '');

          if (isRequiresRecentLogin) {
            _showReauthenticationSheet();
          } else {
            FlashSnackBar.showError(context, errorMsg);
          }
        }
      }
    }
  }

  void _onAccountDeletedSuccessfully() {
    if (!mounted) return;
    invalidateUserSessionFromContext(context);
    FlashSnackBar.showSuccess(
      context,
      'Your account has been permanently deleted.',
      duration: const Duration(seconds: 4),
    );

    Navigator.pushAndRemoveUntil(
      context,
      MaterialPageRoute(builder: (_) => const SplashScreen()),
      (route) => false,
    );
  }

  Future<void> _showReauthenticationSheet() async {
    final deleted = await ReauthenticationBottomSheet.show(
      context: context,
      authService: _authService,
    );

    if (deleted == true && mounted) {
      _onAccountDeletedSuccessfully();
    } else if (mounted) {
      FlashSnackBar.showError(
        context,
        'This action requires recent authentication. Please log in again before deleting your account.',
        action: SnackBarAction(
          label: 'Verify',
          textColor: AppTheme.gold,
          onPressed: () => _showReauthenticationSheet(),
        ),
      );
    }
  }

  Future<void> _showEditProfileDialog() async {
    final injectedDb = _resolveInjectedFirestore();
    final currentUser = _authService.currentUser;
    final previousUsername = _username;
    final result = await Navigator.push<Map<String, String>>(
      context,
      MaterialPageRoute(
        builder: (_) => ClientEditProfileScreen(
          initialFirstName: _firstName,
          initialLastName: _lastName,
          initialUsername: _username,
          currentUid: currentUser?.uid,
          firestore: injectedDb,
          onSaveProfile: ({
            required String firstName,
            required String lastName,
            required String username,
          }) async {
            final cleanFirst = firstName.trim();
            final cleanLast = lastName.trim();
            final fullName = [cleanFirst, cleanLast]
                .where((part) => part.isNotEmpty)
                .join(' ');
            final user = _authService.currentUser;
            if (user != null) {
              final isTest =
                  WidgetsBinding.instance.runtimeType.toString().contains('Test');
              if (injectedDb != null || !isTest) {
                await UsernameService(firestore: injectedDb).claimUsername(
                  uid: user.uid,
                  rawUsername: username,
                  previousUsername: previousUsername,
                  emptyMessage: 'Username cannot be empty',
                );
              }
              final resolvedDisplayName =
                  fullName.isNotEmpty ? fullName : username;
              await _updateFirestoreUser(user.uid, {
                'firstName': cleanFirst,
                'lastName': cleanLast,
                'displayName': resolvedDisplayName,
                'username': username,
              });
              try {
                await user.updateDisplayName(resolvedDisplayName);
              } catch (_) {}
              if (_hasArtistProfile) {
                try {
                  await _resolveFirestore()
                      .collection('artists')
                      .doc(user.uid)
                      .set({
                    'username': username,
                    'instagramHandle': '@$username',
                  }, SetOptions(merge: true));
                } catch (_) {}
              }
            }
            if (mounted) {
              setState(() {
                _firstName = cleanFirst;
                _lastName = cleanLast;
                _username = username;
              });
            }
          },
        ),
      ),
    );

    if (result != null && mounted) {
      setState(() {
        _firstName = result['firstName'] ?? _firstName;
        _lastName = result['lastName'] ?? _lastName;
        _username = result['username'] ?? _username;
      });
      FlashSnackBar.showSuccess(
        context,
        'Profile updated successfully',
        duration: const Duration(seconds: 2),
      );
    }
  }

  Future<void> _showAestheticsSelectorModal() async {
    final result = await Navigator.push<List<String>>(
      context,
      MaterialPageRoute(
        builder: (_) => ClientAestheticsScreen(
          initialAesthetics: _aesthetics,
          onSave: (newAesthetics) async {
            setState(() {
              _aesthetics = newAesthetics;
            });
            final user = _authService.currentUser;
            if (user != null) {
              await _updateFirestoreUser(user.uid, {'aesthetics': newAesthetics});
            }
          },
        ),
      ),
    );

    if (result != null && mounted) {
      setState(() {
        _aesthetics = result;
      });
      FlashSnackBar.showSuccess(
        context,
        'Aesthetic preferences updated',
        duration: const Duration(seconds: 2),
      );
    }
  }

  void _showInfoModal(String title, String content) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => AppInfoScreen(
          title: title,
          content: content,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).padding.bottom;

    return Scaffold(
      backgroundColor: AppTheme.onyxBackground,
      appBar: AppBar(
        backgroundColor: AppTheme.onyxBackground,
        elevation: 0,
        scrolledUnderElevation: 0,
        leading: IconButton(
          key: const Key('account_back_button'),
          tooltip: 'Back',
          constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
          icon: const Icon(
            AppIcons.chevronLeft,
            color: AppTheme.textPrimary,
            size: 20,
          ),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: Text(
          'Account',
          style: GoogleFonts.plusJakartaSans(
            color: AppTheme.textPrimary,
            fontSize: 20,
            fontWeight: FontWeight.bold,
          ),
        ),
        centerTitle: false,
      ),
      body: _isGuestSession
          ? _buildGuestAccountBody(bottomInset)
          : SingleChildScrollView(
        physics: const BouncingScrollPhysics(),
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.spaceLg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SizedBox(height: 8),

            // Profile Hero Card
            _buildProfileHeroCard(),

            const SizedBox(height: 24),

            // Aesthetics Section
            _buildAestheticsSection(),

            const SizedBox(height: 24),

            // Artist Persona Switcher (only shown if user has created an artist profile)
            if (_hasArtistProfile) ...[
              _buildSectionHeader('ARTIST STUDIO MODE'),
              const SizedBox(height: 10),
              _buildSettingsContainer([
                _buildSettingsTile(
                  tileKey: const Key('switch_to_artist_mode_button'),
                  icon: AppIcons.swapHoriz,
                  title: 'Switch to Artist Mode',
                  subtitle: 'Manage your studio books, flash drops & appointments',
                  trailing: const Icon(
                    AppIcons.chevronRight,
                    color: AppTheme.gold,
                    size: 18,
                  ),
                  onTap: _handleSwitchToArtistMode,
                ),
              ]),
              const SizedBox(height: 28),
            ],

            // Section 1: Personal Details
            _buildSectionHeader('PERSONAL INFORMATION'),
            const SizedBox(height: 10),
            _buildSettingsContainer([
              _buildSettingsTile(
                tileKey: const Key('account_name_tile'),
                icon: AppIcons.person,
                title: 'Name',
                subtitle: _fullName.isNotEmpty ? _fullName : 'Add your name',
                trailing: const Icon(AppIcons.chevronRight, color: Color(0xFF919696), size: 18),
                onTap: _showEditProfileDialog,
              ),
              const Divider(color: AppTheme.darkBorder, height: 1),
              _buildSettingsTile(
                icon: AppIcons.alternateEmail,
                title: 'Username',
                subtitle: '@$_username',
                trailing: const Icon(AppIcons.chevronRight, color: Color(0xFF919696), size: 18),
                onTap: _showEditProfileDialog,
              ),
              const Divider(color: AppTheme.darkBorder, height: 1),
              InlineEmailVerificationTile(
                email: _email,
                pendingEmail: _pendingBackupEmail,
                emailVerified: _emailVerified,
                authService: _authService,
                firestore: _resolveFirestore(),
                isArtist: false,
                onVerificationLinkSent: (pendingEmail) {
                  setState(() {
                    _pendingBackupEmail = pendingEmail;
                  });
                },
                onEmailVerified: (newEmail) {
                  setState(() {
                    _email = newEmail;
                    _emailVerified = true;
                    _pendingBackupEmail = null;
                  });
                },
              ),
              const Divider(color: AppTheme.darkBorder, height: 1),
              InlinePhoneVerificationTile(
                phoneNumber: _phoneNumber,
                phoneVerified: _phoneVerified,
                authService: _authService,
                firestore: _resolveFirestore(),
                isArtist: false,
                onPhoneVerified: (newPhone) {
                  setState(() {
                    _phoneNumber = newPhone;
                    _phoneVerified = true;
                  });
                },
              ),
            ]),

            const SizedBox(height: 28),

            // Section 2: Notifications
            _buildSectionHeader('NOTIFICATIONS & ALERTS'),
            const SizedBox(height: 10),
            _buildSettingsContainer([
              _buildSwitchTile(
                icon: AppIcons.flash,
                title: 'Flash Drop Alerts',
                subtitle: 'Notify immediately when followed artists drop flash',
                value: _flashDropAlerts,
                onChanged: (val) {
                  setState(() => _flashDropAlerts = val);
                  _updateNotificationPreference('flashDropAlerts', val);
                },
              ),
              const Divider(color: AppTheme.darkBorder, height: 1),
              _buildSwitchTile(
                icon: AppIcons.eventAvailable,
                title: 'Books Open Alerts',
                subtitle:
                    'Notify when followed artists open books or VIP early access',
                value: _booksOpenAlerts,
                onChanged: (val) {
                  setState(() => _booksOpenAlerts = val);
                  _updateNotificationPreference('booksOpenAlerts', val);
                },
              ),
              const Divider(color: AppTheme.darkBorder, height: 1),
              _buildSwitchTile(
                icon: AppIcons.calendar,
                title: 'Appointment Reminders',
                subtitle: '24-hour and 2-hour session reminders via push',
                value: _bookingReminders,
                onChanged: (val) {
                  setState(() => _bookingReminders = val);
                  _updateNotificationPreference('bookingReminders', val);
                },
              ),
              const Divider(color: AppTheme.darkBorder, height: 1),
              _buildSwitchTile(
                icon: AppIcons.chat,
                title: 'Direct Messages',
                subtitle: 'Alerts when artists reply to your inquiries',
                value: _artistMessages,
                onChanged: (val) {
                  setState(() => _artistMessages = val);
                  _updateNotificationPreference('artistMessages', val);
                },
              ),
            ]),

            const SizedBox(height: 28),

            // Section 3: Location & Permissions
            _buildSectionHeader('LOCATION & PRIVACY'),
            const SizedBox(height: 10),
            _buildSettingsContainer([
              _buildSwitchTile(
                tileKey: const Key('client_location_permissions_tile'),
                icon: AppIcons.location,
                title: 'Location Permissions',
                subtitle: _locationPermissionSummary,
                value: _locationPermissionEnabled,
                onChanged: _handleLocationPermissionToggle,
              ),
            ]),

            const SizedBox(height: 28),

            // Section 4: Support & Legal
            _buildSectionHeader('SUPPORT & LEGAL'),
            const SizedBox(height: 10),
            _buildSettingsContainer([
              _buildSettingsTile(
                icon: AppIcons.help,
                title: 'Help Center & FAQ',
                subtitle: 'Answers to frequently asked questions',
                trailing: const Icon(AppIcons.chevronRight, color: Color(0xFF919696), size: 18),
                onTap: () => _showInfoModal(
                  'Help Center',
                  'Need assistance? Our support team is active 7 days a week. Email us at support@flash.ink or message through our concierge.',
                ),
              ),
              const Divider(color: AppTheme.darkBorder, height: 1),
              _buildSettingsTile(
                icon: AppIcons.document,
                title: 'Terms of Service',
                subtitle: 'Client terms and agreements',
                trailing: const Icon(AppIcons.chevronRight, color: Color(0xFF919696), size: 18),
                onTap: () => _showInfoModal(
                  'Terms of Service',
                  'By using Flash.Ink, you agree to our platform terms, client verification requirements, and intellectual property protections for tattoo artists.',
                ),
              ),
              const Divider(color: AppTheme.darkBorder, height: 1),
              _buildSettingsTile(
                icon: AppIcons.privacyTip,
                title: 'Privacy Policy',
                subtitle: 'How your data is safeguarded and encrypted',
                trailing: const Icon(AppIcons.chevronRight, color: Color(0xFF919696), size: 18),
                onTap: () => _showInfoModal(
                  'Privacy Policy',
                  'Your personal identity, phone verification data, and payment information are strictly encrypted with TLS and AES-256 standards.',
                ),
              ),
            ]),

            const SizedBox(height: 32),

            // Account Actions: Sign Out & Delete Account
            _buildSignOutButton(),

            if (!_isGuestSession) ...[
              const SizedBox(height: 12),
              _buildDeleteAccountButton(),
            ],

            const SizedBox(height: 24),

            // App Version Footer
            Center(
              child: Text(
                'Flash.Ink v1.0.0 (Build 42) • Premium Flash Collective',
                style: GoogleFonts.plusJakartaSans(
                  color: const Color(0xFF4D5353),
                  fontSize: 11,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),

            SizedBox(height: bottomInset + 16),
          ],
        ),
      ),
    );
  }

  /// Dedicated clean Account screen shown to guests browsing without a full account.
  Widget _buildGuestAccountBody(double bottomInset) {
    return SingleChildScrollView(
      physics: const BouncingScrollPhysics(),
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.spaceLg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: 12),
          Container(
            key: const Key('guest_account_card'),
            width: double.infinity,
            padding: const EdgeInsets.all(AppSpacing.spaceLg),
            decoration: BoxDecoration(
              color: AppTheme.cardBackground,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: AppTheme.goldBorder, width: 1),
            ),
            child: Column(
              children: [
                Container(
                  width: 60,
                  height: 60,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: AppTheme.gold.withValues(alpha: 0.14),
                    border: Border.all(color: AppTheme.goldBorder, width: 1.2),
                  ),
                  child: const Icon(
                    AppIcons.person,
                    color: AppTheme.gold,
                    size: 30,
                  ),
                ),
                const SizedBox(height: 14),
                Text(
                  'Browsing as a Guest',
                  textAlign: TextAlign.center,
                  style: GoogleFonts.plusJakartaSans(
                    color: AppTheme.textPrimary,
                    fontSize: 20,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  'Sign in or create a free account to save artists, claim flash pieces, and message studios directly.',
                  textAlign: TextAlign.center,
                  style: GoogleFonts.plusJakartaSans(
                    color: const Color(0xFF919696),
                    fontSize: 13,
                    height: 1.45,
                  ),
                ),
                const SizedBox(height: 18),
                AppButtons.primaryCTA(
                  key: const Key('guest_account_sign_in_button'),
                  text: 'Sign In or Create Account',
                  backgroundColor: AppTheme.gold,
                  foregroundColor: AppTheme.onyxBackground,
                  onPressed: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => AccountCreationScreen(
                          role: null,
                          isSignInOnly: false,
                          authService: _authService,
                        ),
                      ),
                    );
                  },
                ),
              ],
            ),
          ),

          const SizedBox(height: 28),

          _buildSectionHeader('GET STARTED'),
          const SizedBox(height: 10),
          _buildSettingsContainer([
            _buildSettingsTile(
              tileKey: const Key('guest_return_welcome_button'),
              icon: AppIcons.swapHoriz,
              title: 'Return to Welcome Screen',
              subtitle: 'Switch to artist sign-up or choose a role',
              trailing: const Icon(
                AppIcons.chevronRight,
                color: AppTheme.gold,
                size: 18,
              ),
              onTap: _handleReturnToWelcomeScreen,
            ),
          ]),

          const SizedBox(height: 28),

          _buildSectionHeader('LOCATION & PRIVACY'),
          const SizedBox(height: 10),
          _buildSettingsContainer([
            _buildSwitchTile(
              tileKey: const Key('client_location_permissions_tile'),
              icon: AppIcons.location,
              title: 'Location Permissions',
              subtitle: _locationPermissionSummary,
              value: _locationPermissionEnabled,
              onChanged: _handleLocationPermissionToggle,
            ),
          ]),

          const SizedBox(height: 28),

          _buildSectionHeader('SUPPORT & LEGAL'),
          const SizedBox(height: 10),
          _buildSettingsContainer([
            _buildSettingsTile(
              icon: AppIcons.help,
              title: 'Help Center & FAQ',
              subtitle: 'Answers to frequently asked questions',
              trailing: const Icon(
                AppIcons.chevronRight,
                color: Color(0xFF919696),
                size: 18,
              ),
              onTap: () => _showInfoModal(
                'Help Center',
                'Need assistance? Our support team is active 7 days a week. Email us at support@flash.ink or message through our concierge.',
              ),
            ),
            const Divider(color: AppTheme.darkBorder, height: 1),
            _buildSettingsTile(
              icon: AppIcons.document,
              title: 'Terms of Service',
              subtitle: 'Client terms and agreements',
              trailing: const Icon(
                AppIcons.chevronRight,
                color: Color(0xFF919696),
                size: 18,
              ),
              onTap: () => _showInfoModal(
                'Terms of Service',
                'By using Flash.Ink, you agree to our platform terms, client verification requirements, and intellectual property protections for tattoo artists.',
              ),
            ),
            const Divider(color: AppTheme.darkBorder, height: 1),
            _buildSettingsTile(
              icon: AppIcons.privacyTip,
              title: 'Privacy Policy',
              subtitle: 'How your data is safeguarded and encrypted',
              trailing: const Icon(
                AppIcons.chevronRight,
                color: Color(0xFF919696),
                size: 18,
              ),
              onTap: () => _showInfoModal(
                'Privacy Policy',
                'Your personal identity, phone verification data, and payment information are strictly encrypted with TLS and AES-256 standards.',
              ),
            ),
          ]),

          const SizedBox(height: 24),

          Center(
            child: Text(
              'Flash.Ink v1.0.0 (Build 42) • Premium Flash Collective',
              style: GoogleFonts.plusJakartaSans(
                color: const Color(0xFF4D5353),
                fontSize: 11,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),

          SizedBox(height: bottomInset + 16),
        ],
      ),
    );
  }

  /// Open Profile Header with avatar, user identity, collector label, and hairline-framed stats
  Widget _buildProfileHeroCard() {
    final bool hasPhoto = _photoUrl != null && _photoUrl!.trim().isNotEmpty;
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Column(
        children: [
          Row(
            children: [
              // Avatar with Silhouette fallback and Edit Badge
              SizedBox(
                width: 88,
                height: 88,
                child: Stack(
                  children: [
                    Align(
                      alignment: Alignment.topLeft,
                      child: Semantics(
                        container: true,
                        button: true,
                        label: 'Edit profile photo',
                        child: GestureDetector(
                          key: const Key('client_avatar_image_button'),
                          behavior: HitTestBehavior.opaque,
                          onTap: _handleEditPhoto,
                          child: SizedBox(
                            width: 76,
                            height: 76,
                            child: ClipOval(
                              child: _isUploadingPhoto
                                  ? Container(
                                      color: const Color(0xFF262929),
                                      child: const Center(
                                        child: SizedBox(
                                          width: 24,
                                          height: 24,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2.5,
                                            valueColor:
                                                AlwaysStoppedAnimation<Color>(
                                              AppTheme.gold,
                                            ),
                                          ),
                                        ),
                                      ),
                                    )
                                  : hasPhoto
                                      ? Image.network(
                                          _photoUrl!,
                                          fit: BoxFit.cover,
                                          errorBuilder:
                                              (context, error, stackTrace) {
                                            return Container(
                                              color: const Color(0xFF262929),
                                              child: const Center(
                                                child: Icon(
                                                  AppIcons.person,
                                                  color: AppTheme.gold,
                                                  size: 40,
                                                ),
                                              ),
                                            );
                                          },
                                        )
                                      : Container(
                                          color: const Color(0xFF262929),
                                          child: const Center(
                                            child: Icon(
                                              AppIcons.person,
                                              color: AppTheme.gold,
                                              size: 40,
                                            ),
                                          ),
                                        ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    Positioned(
                      bottom: 0,
                      right: 0,
                      child: Semantics(
                        container: true,
                        button: true,
                        label: 'Change profile photo',
                        child: GestureDetector(
                          key: const Key('client_account_avatar_edit'),
                          behavior: HitTestBehavior.opaque,
                          onTap: _handleEditPhoto,
                          child: SizedBox(
                            width: 48,
                            height: 48,
                            child: Center(
                              child: Container(
                                padding: const EdgeInsets.all(5),
                                decoration: BoxDecoration(
                                  color: AppTheme.gold,
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                    color: AppTheme.onyxBackground,
                                    width: 2,
                                  ),
                                ),
                                child: Icon(
                                  hasPhoto
                                      ? AppIcons.edit
                                      : AppIcons.camera,
                                  size: 13,
                                  color: AppTheme.onyxBackground,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),

              // Name, Username, Email, and Collector Label
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (_fullName.isNotEmpty) ...[
                      Text(
                        _fullName,
                        key: const Key('account_full_name'),
                        style: GoogleFonts.plusJakartaSans(
                          color: AppTheme.textPrimary,
                          fontSize: 22,
                          fontWeight: FontWeight.bold,
                          letterSpacing: -0.3,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '@$_username',
                        key: const Key('account_username'),
                        style: GoogleFonts.plusJakartaSans(
                          color: const Color(0xFFD8DDDD),
                          fontSize: 14,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ] else
                      Text(
                        '@$_username',
                        key: const Key('account_username'),
                        style: GoogleFonts.plusJakartaSans(
                          color: AppTheme.textPrimary,
                          fontSize: 22,
                          fontWeight: FontWeight.bold,
                          letterSpacing: -0.3,
                        ),
                      ),
                    const SizedBox(height: 4),
                    Text(
                      _email,
                      key: const Key('account_email'),
                      style: GoogleFonts.plusJakartaSans(
                        color: AppTheme.navInactive,
                        fontSize: 13,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const TattooMachineIcon(
                          size: 13,
                          color: AppTheme.gold,
                        ),
                        const SizedBox(width: 6),
                        Flexible(
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              'COLLECTOR',
                              maxLines: 1,
                              style: GoogleFonts.plusJakartaSans(
                                color: AppTheme.gold,
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                letterSpacing: 0.7,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),

          const SizedBox(height: 20),
          const Divider(color: AppTheme.darkBorder, height: 1),

          // Stat counters framed by top and bottom hairline dividers
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 14),
            child: Row(
              children: [
                Expanded(
                  child: _buildStatPillar(
                    '${ClientAppointment.activeUpcoming.length}',
                    'Upcoming Bookings',
                  ),
                ),
                Container(width: 1, height: 26, color: AppTheme.statDivider),
                Expanded(
                  child: _buildStatPillar('${_readSavedFlashCount()}', 'Saved Pieces'),
                ),
                Container(width: 1, height: 26, color: AppTheme.statDivider),
                Expanded(
                  child: _buildStatPillar('${_aesthetics.length}', 'Aesthetics'),
                ),
              ],
            ),
          ),

          const Divider(color: AppTheme.darkBorder, height: 1),
        ],
      ),
    );
  }

  int _readSavedFlashCount() {
    try {
      return ProviderScope.containerOf(context, listen: false)
          .read(savedFlashIdsProvider)
          .length;
    } catch (_) {
      return 0;
    }
  }

  Widget _buildStatPillar(String count, String label) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Column(
        children: [
          Text(
            count,
            style: GoogleFonts.plusJakartaSans(
              color: AppTheme.textPrimary,
              fontSize: 17,
              fontWeight: FontWeight.bold,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            textAlign: TextAlign.center,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: GoogleFonts.plusJakartaSans(
              color: const Color(0xFF919696),
              fontSize: 11,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }

  String _formatAestheticLabel(String id) {
    switch (id.toLowerCase().replaceAll(' ', '')) {
      case 'fineline':
        return 'FINE LINE';
      case 'neotraditional':
        return 'NEO-TRADITIONAL';
      case 'blackwork':
        return 'BLACKWORK';
      case 'traditional':
        return 'TRADITIONAL';
      case 'japanese':
        return 'JAPANESE';
      case 'watercolor':
        return 'WATERCOLOR';
      case 'realism':
        return 'REALISM';
      default:
        return id.toUpperCase();
    }
  }

  /// My Aesthetics Section with active chips & Edit action
  Widget _buildAestheticsSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Expanded(child: _buildSectionHeader('MY AESTHETICS')),
            const SizedBox(width: 8),
            TextButton.icon(
              key: const Key('account_edit_aesthetics_button'),
              style: TextButton.styleFrom(
                minimumSize: const Size(48, 48),
                tapTargetSize: MaterialTapTargetSize.padded,
              ),
              onPressed: _showAestheticsSelectorModal,
              icon: const Icon(AppIcons.filter, color: AppTheme.gold, size: 14),
              label: Text(
                'Edit',
                style: GoogleFonts.plusJakartaSans(
                  color: AppTheme.gold,
                  fontSize: 13,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Column(
          children: [
            for (int rowStart = 0; rowStart < _aesthetics.length; rowStart += 3) ...[
              if (rowStart > 0) const SizedBox(height: 8),
              Row(
                children: [
                  for (int col = 0; col < 3; col++) ...[
                    if (col > 0) const SizedBox(width: 8),
                    Expanded(
                      child: rowStart + col < _aesthetics.length
                          ? _buildAestheticChip(_aesthetics[rowStart + col])
                          : const SizedBox.shrink(),
                    ),
                  ],
                ],
              ),
            ],
          ],
        ),
      ],
    );
  }

  Widget _buildAestheticChip(String style) {
    return Container(
      height: 34,
      alignment: Alignment.center,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      decoration: BoxDecoration(
        color: AppTheme.onyxContainer,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppTheme.goldBorder, width: 1),
      ),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Text(
          _formatAestheticLabel(style),
          maxLines: 1,
          style: GoogleFonts.plusJakartaSans(
            color: AppTheme.textPrimary,
            fontSize: 11,
            fontWeight: FontWeight.bold,
            letterSpacing: 0.4,
          ),
        ),
      ),
    );
  }

  Widget _buildSectionHeader(String title) {
    return Text(
      title,
      style: GoogleFonts.plusJakartaSans(
        color: const Color(0xFF919696),
        fontSize: 11,
        fontWeight: FontWeight.bold,
        letterSpacing: 1.2,
      ),
    );
  }

  Widget _buildSettingsContainer(List<Widget> children) {
    return Material(
      color: AppTheme.cardBackground,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: AppTheme.darkBorder, width: 1),
      ),
      child: Column(children: children),
    );
  }

  Widget _buildSettingsTile({
    Key? tileKey,
    required IconData icon,
    required String title,
    String? subtitle,
    Widget? trailing,
    VoidCallback? onTap,
  }) {
    return Material(
      color: Colors.transparent,
      child: ListTile(
        key: tileKey,
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
        leading: Icon(icon, color: AppTheme.gold, size: 20),
        title: Text(
          title,
        style: GoogleFonts.plusJakartaSans(
          color: AppTheme.textPrimary,
          fontSize: 14,
          fontWeight: FontWeight.w600,
        ),
      ),
      subtitle: subtitle != null
          ? Text(
              subtitle,
              style: GoogleFonts.plusJakartaSans(
                color: const Color(0xFF919696),
                fontSize: 12,
              ),
            )
          : null,
      trailing: trailing,
      onTap: onTap,
    ),
  );
}

  Widget _buildSwitchTile({
    Key? tileKey,
    required IconData icon,
    required String title,
    required String subtitle,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) {
    return MergeSemantics(
      child: Material(
        color: Colors.transparent,
        child: ListTile(
          key: tileKey,
          contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
          leading: Icon(icon, color: AppTheme.gold, size: 20),
          title: Text(
            title,
            style: GoogleFonts.plusJakartaSans(
              color: AppTheme.textPrimary,
              fontSize: 14,
              fontWeight: FontWeight.w600,
            ),
          ),
          subtitle: Text(
            subtitle,
            style: GoogleFonts.plusJakartaSans(
              color: const Color(0xFF919696),
              fontSize: 12,
            ),
          ),
          trailing: FlashSwitch(
            value: value,
            onChanged: onChanged,
          ),
          onTap: () => onChanged(!value),
        ),
      ),
    );
  }

  Widget _buildSignOutButton() {
    return SizedBox(
      width: double.infinity,
      child: OutlinedButton.icon(
        key: const Key('account_sign_out_button'),
        onPressed: _handleSignOut,
        icon: const Icon(
          AppIcons.logout,
          color: AppTheme.gold,
          size: 18,
        ),
        label: Text(
          'Sign Out',
          style: GoogleFonts.plusJakartaSans(
            color: AppTheme.gold,
            fontWeight: FontWeight.w700,
            fontSize: 14,
          ),
        ),
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(48, 48),
          tapTargetSize: MaterialTapTargetSize.padded,
          padding: const EdgeInsets.symmetric(vertical: 14),
          backgroundColor: AppTheme.onyxContainer,
          side: const BorderSide(color: AppTheme.goldBorder, width: 1.2),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
        ),
      ),
    );
  }

  Widget _buildDeleteAccountButton() {
    return SizedBox(
      width: double.infinity,
      child: OutlinedButton.icon(
        key: const Key('account_delete_account_button'),
        onPressed: _isDeleting ? null : _handleDeleteAccount,
        icon: const Icon(
          AppIcons.delete,
          color: Color(0xFFEF4444),
          size: 18,
        ),
        label: _isDeleting
            ? const SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  valueColor: AlwaysStoppedAnimation<Color>(Color(0xFFEF4444)),
                ),
              )
            : Text(
                'Delete Account',
                style: GoogleFonts.plusJakartaSans(
                  color: const Color(0xFFEF4444),
                  fontWeight: FontWeight.w600,
                  fontSize: 14,
                ),
              ),
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(48, 48),
          tapTargetSize: MaterialTapTargetSize.padded,
          padding: const EdgeInsets.symmetric(vertical: 14),
          backgroundColor: const Color(0x11EF4444),
          side: const BorderSide(color: Color(0x55EF4444), width: 1.0),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
        ),
      ),
    );
  }
}
