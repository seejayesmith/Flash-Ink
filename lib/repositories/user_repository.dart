import 'package:cloud_firestore/cloud_firestore.dart';
import '../core/utils/distance_calculator.dart';
import '../models/user.dart';
import '../services/username_service.dart';

/// Live Firestore repository for Client and Artist user profiles (`/users/{uid}`).
///
/// Enforces Zero-Trust RBAC write constraints:
/// - Always stamps `'uid': uid` so `firestore.rules` ownership checks pass.
/// - Never writes `'isArtist'`, `'claimsUpdatedAt'`, or `'role': 'artist'` from client SDK.
/// - Automatically resolves geographic coordinates when `zipCode` or `cityState`
///   is persisted without explicit GPS `latitude`/`longitude`.
class UserRepository {
  final FirebaseFirestore? _injectedFirestore;

  const UserRepository({FirebaseFirestore? firestore})
      : _injectedFirestore = firestore;

  FirebaseFirestore? _resolveFirestore() {
    if (_injectedFirestore != null) return _injectedFirestore;
    try {
      return FirebaseFirestore.instance;
    } catch (_) {
      return null;
    }
  }

  /// Watches `/users/{uid}` in real time.
  Stream<UserProfile?> watchUserProfile(String uid) {
    if (uid.trim().isEmpty) return Stream.value(null);
    final db = _resolveFirestore();
    if (db == null) return Stream.value(null);

    try {
      return db.collection('users').doc(uid).snapshots().map((snapshot) {
        final data = snapshot.data();
        if (!snapshot.exists || data == null) return null;
        return UserProfile.fromJson(data, docId: snapshot.id);
      });
    } catch (_) {
      return Stream.value(null);
    }
  }

  /// Fetches `/users/{uid}` once.
  Future<UserProfile?> getUserProfile(String uid) async {
    if (uid.trim().isEmpty) return null;
    final db = _resolveFirestore();
    if (db == null) return null;

    final snapshot = await db.collection('users').doc(uid).get();
    final data = snapshot.data();
    if (!snapshot.exists || data == null) return null;
    return UserProfile.fromJson(data, docId: snapshot.id);
  }

  /// Atomically persists or updates Client onboarding fields on `/users/{uid}`,
  /// resolving coordinates from [zipCode] / [cityState] when GPS coordinates
  /// are not explicitly provided.
  Future<UserProfile> saveClientOnboarding({
    required String uid,
    String? email,
    String? firstName,
    String? lastName,
    String? displayName,
    String? username,
    String? photoUrl,
    List<String>? aesthetics,
    String? zipCode,
    String? cityState,
    int? travelRadiusMiles,
    double? latitude,
    double? longitude,
    bool? notificationsEnabled,
    bool profileCompleted = true,
  }) async {
    final cleanFirstName = firstName?.trim();
    final cleanLastName = lastName?.trim();
    final combinedFullName = [
      if (cleanFirstName != null && cleanFirstName.isNotEmpty) cleanFirstName,
      if (cleanLastName != null && cleanLastName.isNotEmpty) cleanLastName,
    ].join(' ');
    final resolvedDisplayName =
        (displayName != null && displayName.trim().isNotEmpty)
            ? displayName.trim()
            : (combinedFullName.isNotEmpty ? combinedFullName : null);

    double? resolvedLat = latitude;
    double? resolvedLng = longitude;
    String? resolvedCityState = cityState;

    if ((resolvedLat == null || resolvedLng == null) &&
        ((zipCode != null && zipCode.trim().isNotEmpty) ||
            (cityState != null && cityState.trim().isNotEmpty))) {
      final resolved = await DistanceCalculator.resolveCoordinates(
        postalCode: zipCode,
        freeformLocation: cityState,
      );
      if (resolved != null && resolved.isValid) {
        resolvedLat = resolved.latitude;
        resolvedLng = resolved.longitude;
        if ((resolvedCityState == null || resolvedCityState.trim().isEmpty) &&
            resolved.resolvedLabel != null) {
          resolvedCityState = resolved.resolvedLabel;
        }
      }
    }

    final db = _resolveFirestore();
    if (db == null) {
      return UserProfile(
        uid: uid,
        email: email ?? '',
        firstName: (cleanFirstName != null && cleanFirstName.isNotEmpty)
            ? cleanFirstName
            : null,
        lastName: (cleanLastName != null && cleanLastName.isNotEmpty)
            ? cleanLastName
            : null,
        displayName: resolvedDisplayName,
        username: username,
        photoUrl: photoUrl,
        createdAt: DateTime.now(),
        role: 'client',
        profileCompleted: profileCompleted,
        aesthetics: aesthetics ?? const [],
        zipCode: zipCode,
        cityState: resolvedCityState,
        travelRadiusMiles: travelRadiusMiles ?? 50,
        latitude: resolvedLat,
        longitude: resolvedLng,
        notificationsEnabled: notificationsEnabled ?? true,
      );
    }

    final docRef = db.collection('users').doc(uid);
    final existing = await docRef.get();
    final existingUsername = (existing.data()?['username'] ?? '').toString();

    String? resolvedUsername = username;
    if (resolvedUsername != null && resolvedUsername.trim().isNotEmpty) {
      resolvedUsername = await UsernameService(firestore: db).claimUsername(
        uid: uid,
        rawUsername: resolvedUsername,
        previousUsername: existingUsername,
      );
    }

    final payload = <String, dynamic>{
      'uid': uid,
      if (!existing.exists) 'role': 'client',
      if (!existing.exists) 'createdAt': FieldValue.serverTimestamp(),
      'email': ?email,
      if (cleanFirstName != null && cleanFirstName.isNotEmpty)
        'firstName': cleanFirstName,
      if (cleanLastName != null && cleanLastName.isNotEmpty)
        'lastName': cleanLastName,
      'displayName': ?resolvedDisplayName,
      'username': ?resolvedUsername,
      'photoUrl': ?photoUrl,
      'photoURL': ?photoUrl,
      'aesthetics': ?aesthetics,
      'zipCode': ?zipCode,
      'cityState': ?resolvedCityState,
      'travelRadiusMiles': ?travelRadiusMiles,
      'latitude': ?resolvedLat,
      'longitude': ?resolvedLng,
      'notificationsEnabled': ?notificationsEnabled,
      'profileCompleted': profileCompleted,
      'updatedAt': FieldValue.serverTimestamp(),
    };

    await docRef.set(payload, SetOptions(merge: true));
    final fresh = await docRef.get();
    return UserProfile.fromJson(fresh.data() ?? payload, docId: uid);
  }

  /// Safely merges permitted profile fields onto `/users/{uid}`.
  Future<void> upsertUserFields(
    String uid,
    Map<String, dynamic> fields, {
    bool setClientRoleOnCreate = false,
  }) async {
    if (uid.trim().isEmpty) return;
    final db = _resolveFirestore();
    if (db == null) return;

    final sanitized = Map<String, dynamic>.from(fields)
      ..remove('isArtist')
      ..remove('claimsUpdatedAt')
      ..remove('roles')
      ..remove('free_bookings_remaining')
      ..remove('freeBookingsRemaining')
      ..remove('phoneVerified');

    // Never allow client SDK to write 'role': 'artist' (forbidden by firestore.rules).
    if (sanitized['role'] != null && sanitized['role'] != 'client') {
      sanitized['onboardingRole'] = sanitized['role'];
      sanitized.remove('role');
    }

    final docRef = db.collection('users').doc(uid);
    final existing = await docRef.get();
    final existingUsername = (existing.data()?['username'] ?? '').toString();

    if (sanitized.containsKey('username')) {
      final rawUsername = (sanitized['username'] ?? '').toString().trim();
      if (rawUsername.isNotEmpty) {
        final claimedUsername =
            await UsernameService(firestore: db).claimUsername(
          uid: uid,
          rawUsername: rawUsername,
          previousUsername: existingUsername,
        );
        sanitized['username'] = claimedUsername;
      }
    }

    if (existing.exists) {
      // 'role' is immutable on update in firestore.rules.
      sanitized.remove('role');
    } else if (setClientRoleOnCreate && !sanitized.containsKey('role')) {
      sanitized['role'] = 'client';
    }

    sanitized['uid'] = uid;
    sanitized['updatedAt'] = FieldValue.serverTimestamp();
    if (!existing.exists && !sanitized.containsKey('createdAt')) {
      sanitized['createdAt'] = FieldValue.serverTimestamp();
    }

    await docRef.set(sanitized, SetOptions(merge: true));
  }

  /// Adds or removes a bookmarked flash piece ID on `/users/{uid}.savedFlashIds`.
  Future<void> setFlashPieceSaved(
    String uid, {
    required String flashId,
    required bool isSaved,
  }) async {
    final cleanUid = uid.trim();
    final cleanFlashId = flashId.trim();
    if (cleanUid.isEmpty || cleanFlashId.isEmpty) return;

    final db = _resolveFirestore();
    if (db == null) return;

    try {
      await db.collection('users').doc(cleanUid).set({
        'uid': cleanUid,
        'savedFlashIds': isSaved
            ? FieldValue.arrayUnion([cleanFlashId])
            : FieldValue.arrayRemove([cleanFlashId]),
        'updatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
    } catch (_) {
      // Non-fatal in offline/test environments without Firestore access.
    }
  }
}
