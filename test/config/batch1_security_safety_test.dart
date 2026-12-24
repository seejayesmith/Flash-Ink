import 'dart:async';
import 'dart:io';

import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:flash_ink/config/dev_config.dart';
import 'package:flash_ink/models/studio_information.dart';
import 'package:flash_ink/repositories/artist_repository.dart';
import 'package:flash_ink/screens/artist_onboarding/artist_info_screen.dart';
import 'package:flash_ink/services/auth_service.dart';
import 'package:flash_ink/services/chat_service.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeTaskSnapshot implements TaskSnapshot {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeUploadTask implements UploadTask {
  final Future<TaskSnapshot> _future = Future<TaskSnapshot>.value(_FakeTaskSnapshot());

  @override
  Future<R> then<R>(
    FutureOr<R> Function(TaskSnapshot value) onValue, {
    Function? onError,
  }) {
    return _future.then(onValue, onError: onError);
  }

  @override
  Future<TaskSnapshot> catchError(
    Function onError, {
    bool Function(Object error)? test,
  }) {
    return _future.catchError(onError, test: test);
  }

  @override
  Future<TaskSnapshot> whenComplete(FutureOr<void> Function() action) {
    return _future.whenComplete(action);
  }

  @override
  Stream<TaskSnapshot> asStream() => _future.asStream();

  @override
  Future<TaskSnapshot> timeout(
    Duration timeLimit, {
    FutureOr<TaskSnapshot> Function()? onTimeout,
  }) {
    return _future.timeout(timeLimit, onTimeout: onTimeout);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeReference implements Reference {
  final _FakeFirebaseStorage _storage;
  final String _fullPath;

  _FakeReference(this._storage, this._fullPath);

  @override
  String get fullPath => _fullPath;

  @override
  Reference child(String path) {
    final normalized = _fullPath.isEmpty ? path : '$_fullPath/$path';
    return _FakeReference(_storage, normalized);
  }

  @override
  UploadTask putData(Uint8List data, [SettableMetadata? metadata]) {
    _storage.lastUploadedPath = _fullPath;
    _storage.lastUploadedBytes = data;
    _storage.lastUploadedMetadata = metadata;
    return _FakeUploadTask();
  }

  @override
  Future<String> getDownloadURL() async {
    return 'https://storage.example.test/$_fullPath';
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeFirebaseStorage implements FirebaseStorage {
  String? lastUploadedPath;
  Uint8List? lastUploadedBytes;
  SettableMetadata? lastUploadedMetadata;

  @override
  Reference ref([String? path]) => _FakeReference(this, path ?? '');

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeUserInfo implements UserInfo {
  @override
  final String providerId;

  _FakeUserInfo(this.providerId);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakePhoneArtistUser implements User {
  @override
  final String uid;

  @override
  final String? phoneNumber;

  @override
  final String? email = null;

  @override
  String? displayName;

  @override
  final List<UserInfo> providerData = [_FakeUserInfo('phone')];

  _FakePhoneArtistUser({
    required this.uid,
    required this.phoneNumber,
  });

  @override
  Future<void> updateDisplayName(String? name) async {
    displayName = name;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeArtistInfoAuthService implements AuthService {
  final User _user;

  _FakeArtistInfoAuthService(this._user);

  @override
  User? get currentUser => _user;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  group('[C-10] Release safety gate (kEnableDevBypass)', () {
    test('kEnableDevBypass is strictly gated on (!kReleaseMode || kAllowQaSkip) && !kIsProduction', () {
      expect(kAllowQaSkip, isFalse);
      expect(
        kEnableDevBypass,
        equals((!kReleaseMode || kAllowQaSkip) && !kIsProduction),
      );
      // In flutter test (debug mode) without IS_PRODUCTION=true, bypass stays available for tests.
      expect(kReleaseMode, isFalse);
      expect(kEnableDevBypass, equals(!kIsProduction));
    });

    test('dev_config.dart imports foundation and fail-closes release builds by default', () {
      final source = File('lib/config/dev_config.dart').readAsStringSync();
      expect(source, contains("import 'package:flutter/foundation.dart';"));
      expect(
        source,
        contains(
          "const bool kAllowQaSkip = bool.fromEnvironment('ALLOW_QA_SKIP', defaultValue: false);",
        ),
      );
      expect(
        source,
        contains(
          'const bool kEnableDevBypass = (!kReleaseMode || kAllowQaSkip) && !kIsProduction;',
        ),
      );
    });
  });

  group('[H-05] ChatService.uploadCustomRequestImage scoped path formatting', () {
    test('buildCustomRequestImagePath formats custom_requests/{userId}/{artistId}/{ts}_{file}', () {
      final path = ChatService.buildCustomRequestImagePath(
        userId: 'client_abc123',
        artistId: 'artist_xyz789',
        fileName: 'placement ref (1).jpg',
        timestampMs: 1700000000000,
      );

      expect(
        path,
        'custom_requests/client_abc123/artist_xyz789/1700000000000_placement_ref__1_.jpg',
      );
      expect(path.split('/').length, 4);
    });

    test('buildCustomRequestImagePath neutralizes path traversal in userId, artistId, and fileName', () {
      final path = ChatService.buildCustomRequestImagePath(
        userId: '../victim/uid',
        artistId: '../../other_artist',
        fileName: '../evil/file.png',
        timestampMs: 42,
      );

      final segments = path.split('/');
      expect(segments.length, 4);
      expect(segments[0], 'custom_requests');
      expect(segments[1], isNot(contains('..')));
      expect(segments[2], isNot(contains('..')));
      expect(segments[3], startsWith('42_'));
      expect(segments[3], isNot(contains('/')));
    });

    test('buildCustomRequestImagePath rejects empty userId or artistId', () {
      expect(
        () => ChatService.buildCustomRequestImagePath(
          userId: '   ',
          artistId: 'artist_1',
          fileName: 'ref.jpg',
        ),
        throwsArgumentError,
      );
      expect(
        () => ChatService.buildCustomRequestImagePath(
          userId: 'client_1',
          artistId: '   ',
          fileName: 'ref.jpg',
        ),
        throwsArgumentError,
      );
    });

    test('uploadCustomRequestImage writes to scoped participant path with raster MIME type', () async {
      final fakeStorage = _FakeFirebaseStorage();
      final payload = Uint8List.fromList([1, 2, 3, 4]);

      final url = await ChatService.uploadCustomRequestImage(
        userId: 'client_42',
        artistId: 'artist_99',
        bytes: payload,
        fileName: 'healed photo.heif',
        storage: fakeStorage,
      );

      expect(fakeStorage.lastUploadedPath, isNotNull);
      final uploadedPath = fakeStorage.lastUploadedPath!;
      final segments = uploadedPath.split('/');
      expect(segments.length, 4);
      expect(segments[0], 'custom_requests');
      expect(segments[1], 'client_42');
      expect(segments[2], 'artist_99');
      expect(segments[3], matches(RegExp(r'^\d+_healed_photo\.heif$')));
      expect(fakeStorage.lastUploadedBytes, payload);
      expect(fakeStorage.lastUploadedMetadata?.contentType, 'image/heif');
      expect(url, 'https://storage.example.test/$uploadedPath');
    });

    test('inferMimeType supports raster allowlist and does not return SVG MIME type', () {
      expect(ChatService.inferMimeType('a.jpg'), 'image/jpeg');
      expect(ChatService.inferMimeType('a.jpeg'), 'image/jpeg');
      expect(ChatService.inferMimeType('a.png'), 'image/png');
      expect(ChatService.inferMimeType('a.webp'), 'image/webp');
      expect(ChatService.inferMimeType('a.gif'), 'image/gif');
      expect(ChatService.inferMimeType('a.heic'), 'image/heic');
      expect(ChatService.inferMimeType('a.heif'), 'image/heif');
      expect(ChatService.inferMimeType('xss.svg'), 'application/octet-stream');
    });
  });

  group('[H-05, M-06, M-07, L-03] storage.rules hardening checks', () {
    late String rules;

    setUpAll(() {
      rules = File('storage.rules').readAsStringSync();
    });

    test('blocks anonymous auth and wildcard image/.* uploads', () {
      expect(rules, contains("request.auth.token.firebase.sign_in_provider != 'anonymous'"));
      expect(rules, isNot(contains("matches('image/.*')")));
      for (final mime in [
        'image/jpeg',
        'image/png',
        'image/webp',
        'image/gif',
        'image/heic',
        'image/heif',
      ]) {
        expect(rules, contains("'$mime'"));
      }
    });

    test('disables public bucket listing while preserving artist flash listAll for owner', () {
      expect(rules, isNot(contains('allow read: if true;')));
      expect(rules, contains('allow get: if true;'));
      expect(rules, contains('allow list: if false;'));
      expect(rules, contains('allow list: if isOwner(artistId);'));
    });

    test('enforces immutable chat_attachments and scoped custom_requests rules', () {
      expect(rules, contains('match /chat_attachments/{threadId}/{allPaths=**}'));
      expect(rules, contains('allow create: if isChatParticipant(threadId)'));
      expect(rules, contains('&& resource == null'));
      expect(rules, contains('allow update, delete: if false;'));

      expect(rules, contains('match /custom_requests/{userId}/{artistId}/{fileName}'));
      expect(
        rules,
        contains('(request.auth.uid == userId || request.auth.uid == artistId)'),
      );
    });
  });

  group('[H-08 / C-08] ArtistInfoScreen draft document hygiene', () {
    testWidgets(
      'does not write client-controlled rating or phoneVerified fields to /users or /artists drafts',
      (tester) async {
        final fakeFirestore = FakeFirebaseFirestore();
        final fakeAuth = _FakeArtistInfoAuthService(
          _FakePhoneArtistUser(
            uid: 'artist_draft_uid_1',
            phoneNumber: '+15551234567',
          ),
        );

        await tester.pumpWidget(
          MaterialApp(
            home: ArtistInfoScreen(
              authService: fakeAuth,
              firestore: fakeFirestore,
              initialPhone: '+15551234567',
              signInMethod: ArtistSignInMethod.phone,
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('artist_first_name_field')),
          'Elena',
        );
        await tester.enterText(
          find.byKey(const Key('artist_last_name_field')),
          'Vance',
        );
        await tester.enterText(
          find.byKey(const Key('artist_name_handle_field')),
          '@safe_artist',
        );
        await tester.ensureVisible(find.byType(Checkbox));
        await tester.tap(find.byType(Checkbox));
        await tester.pump();

        await tester.tap(find.byKey(const Key('continue_artist_info_button')));
        await tester.pumpAndSettle();

        final userDoc = await fakeFirestore
            .collection('users')
            .doc('artist_draft_uid_1')
            .get();
        final artistDoc = await fakeFirestore
            .collection('artists')
            .doc('artist_draft_uid_1')
            .get();

        expect(userDoc.exists, isTrue);
        expect(userDoc.data()!.containsKey('phoneVerified'), isFalse);

        expect(artistDoc.exists, isTrue);
        expect(artistDoc.data()!.containsKey('rating'), isFalse);
        expect(artistDoc.data()!.containsKey('phoneVerified'), isFalse);
      },
    );
  });

  group('[Hardened Rules Alignment] ArtistRepository & AuthService client writes', () {
    test('saveArtistOnboarding strips protected/PII keys and sets draft profileCompleted/isBooksOpen false', () async {
      final fakeFirestore = FakeFirebaseFirestore();
      final repo = ArtistRepository(firestore: fakeFirestore);

      await repo.saveArtistOnboarding(
        uid: 'artist_rules_uid_1',
        displayName: 'Nova Ink',
        username: 'nova_ink',
        email: 'nova@studio.com',
        phoneNumber: '+15550001111',
        isBooksOpen: true,
        studioInformation: const StudioInformation(
          name: 'Nova Studio',
          city: 'Portland',
          state: 'OR',
          latitude: 45.52,
          longitude: -122.67,
          isPrivateStudio: true,
          studioType: 'Private Studio',
        ),
      );

      final artistDoc = await fakeFirestore
          .collection('artists')
          .doc('artist_rules_uid_1')
          .get();
      expect(artistDoc.exists, isTrue);
      final data = artistDoc.data()!;
      expect(data['profileCompleted'], isFalse);
      expect(data['isBooksOpen'], isFalse);
      for (final forbidden in const [
        'rating',
        'isVerifiedStudio',
        'isVerified',
        'stripeAccountId',
        'stripePayoutsReady',
        'waitlistEntries',
        'email',
        'phoneNumber',
        'studioAddress',
        'entryCode',
      ]) {
        expect(
          data.containsKey(forbidden),
          isFalse,
          reason: 'Public /artists/{uid} write must not include $forbidden',
        );
      }
    });

    test('syncUnifiedProfilePhoto sets draft flags only on create and preserves them on update', () async {
      final fakeFirestore = FakeFirebaseFirestore();

      await ArtistRepository.syncUnifiedProfilePhoto(
        uid: 'artist_photo_create',
        photoUrl: 'https://example.com/a.jpg',
        firestore: fakeFirestore,
        createArtistIfMissing: true,
      );

      final created = await fakeFirestore
          .collection('artists')
          .doc('artist_photo_create')
          .get();
      expect(created.data()?['isBooksOpen'], isFalse);
      expect(created.data()?['profileCompleted'], isFalse);

      // Existing completed artist must keep profileCompleted/isBooksOpen untouched
      await fakeFirestore.collection('artists').doc('artist_photo_update').set({
        'id': 'artist_photo_update',
        'profileCompleted': true,
        'isBooksOpen': true,
      });

      await ArtistRepository.syncUnifiedProfilePhoto(
        uid: 'artist_photo_update',
        photoUrl: 'https://example.com/b.jpg',
        firestore: fakeFirestore,
        createArtistIfMissing: true,
      );

      final updated = await fakeFirestore
          .collection('artists')
          .doc('artist_photo_update')
          .get();
      expect(updated.data()?['avatarUrl'], 'https://example.com/b.jpg');
      expect(updated.data()?['profileCompleted'], isTrue);
      expect(updated.data()?['isBooksOpen'], isTrue);
    });

    test('AuthService.updatePhoneVerificationStatus writes phoneNumber without client phoneVerified', () async {
      final fakeFirestore = FakeFirebaseFirestore();
      final authService = AuthService(firestore: fakeFirestore);

      await authService.updatePhoneVerificationStatus(
        uid: 'phone_user_1',
        phoneNumber: '+15559998888',
      );

      final userDoc =
          await fakeFirestore.collection('users').doc('phone_user_1').get();
      expect(userDoc.exists, isTrue);
      expect(userDoc.data()?['phoneNumber'], '+15559998888');
      expect(userDoc.data()!.containsKey('phoneVerified'), isFalse);
      expect(userDoc.data()!.containsKey('updatedAt'), isTrue);
    });
  });
}
