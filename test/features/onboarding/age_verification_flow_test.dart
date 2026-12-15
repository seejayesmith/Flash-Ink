import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
// ignore: depend_on_referenced_packages
import 'package:firebase_core_platform_interface/test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';

import 'package:flash_ink/features/auth/presentation/screens/support_escalation_screen.dart';
import 'package:flash_ink/features/onboarding/shared/age_denied_screen.dart';
import 'package:flash_ink/features/onboarding/shared/age_verification_screen.dart';
import 'package:flash_ink/providers/app_providers.dart';
import 'package:flash_ink/screens/artist_dashboard/artist_dashboard_screen.dart';
import 'package:flash_ink/screens/artist_onboarding/artist_info_screen.dart';
import 'package:flash_ink/screens/auth_routing.dart';
import 'package:flash_ink/screens/main_feed_screen.dart';
import 'package:flash_ink/screens/phone_verification_screen.dart';
import 'package:flash_ink/screens/profile_setup_screen.dart';
import 'package:flash_ink/screens/role_selection_screen.dart';
import 'package:flash_ink/screens/splash_screen.dart';
import 'package:flash_ink/services/age_verification_service.dart';
import 'package:flash_ink/services/auth_service.dart';
import 'package:flash_ink/widgets/guest_auth_prompt_bottom_sheet.dart';
import 'package:flash_ink/widgets/social_auth_buttons.dart';

class _AgeGateFakeIdTokenResult extends Fake implements IdTokenResult {
  @override
  final Map<String, dynamic>? claims;

  _AgeGateFakeIdTokenResult(this.claims);
}

class _AgeGateFakeUser extends Fake implements User {
  @override
  final String uid;
  @override
  final String? email;
  @override
  final bool emailVerified = true;
  @override
  final bool isAnonymous;
  @override
  final String? displayName = 'Flash Collector';
  @override
  final String? phoneNumber;
  @override
  final List<UserInfo> providerData = const [];
  final Map<String, dynamic>? customClaims;

  int refreshTokenCallCount = 0;

  _AgeGateFakeUser({
    required this.uid,
    this.email = 'user@flash.ink',
    this.phoneNumber,
    this.isAnonymous = false,
    this.customClaims,
  });

  @override
  Future<String?> getIdToken([bool forceRefresh = false]) async {
    if (forceRefresh) refreshTokenCallCount += 1;
    return 'fake_jwt_token';
  }

  @override
  Future<IdTokenResult> getIdTokenResult([bool forceRefresh = false]) async {
    return _AgeGateFakeIdTokenResult(customClaims);
  }
}

/// Non-Fake/non-Mock class name mimicking live `FirebaseFirestore.instance`
/// where `firestore.rules` blocks direct client writes to `ageVerified` and
/// `dateOfBirth`.
// ignore: subtype_of_sealed_class
class _LiveFirestoreRulesStub implements FirebaseFirestore {
  int writeAttempts = 0;

  @override
  CollectionReference<Map<String, dynamic>> collection(String collectionPath) {
    return _LiveCollectionStub(this);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

// ignore: subtype_of_sealed_class
class _LiveCollectionStub implements CollectionReference<Map<String, dynamic>> {
  final _LiveFirestoreRulesStub parentStub;
  _LiveCollectionStub(this.parentStub);

  @override
  DocumentReference<Map<String, dynamic>> doc([String? path]) {
    return _LiveDocStub(parentStub);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

// ignore: subtype_of_sealed_class
class _LiveDocStub implements DocumentReference<Map<String, dynamic>> {
  final _LiveFirestoreRulesStub parentStub;
  _LiveDocStub(this.parentStub);

  @override
  Future<void> set(Map<String, dynamic> data, [SetOptions? options]) async {
    parentStub.writeAttempts += 1;
    throw FirebaseException(
      plugin: 'cloud_firestore',
      code: 'permission-denied',
      message: 'Direct client writes to ageVerified/dateOfBirth are forbidden.',
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeHttpsCallableResult<T> extends Fake
    implements HttpsCallableResult<T> {
  @override
  final T data;

  _FakeHttpsCallableResult(this.data);
}

class _FakeHttpsCallable extends Fake implements HttpsCallable {
  final Future<Map<String, dynamic>> Function(dynamic parameters) handler;

  _FakeHttpsCallable(this.handler);

  @override
  Future<HttpsCallableResult<T>> call<T>([dynamic parameters]) async {
    final result = await handler(parameters);
    return _FakeHttpsCallableResult<T>(result as T);
  }
}

class _FakeFirebaseFunctions extends Fake implements FirebaseFunctions {
  final Future<Map<String, dynamic>> Function(String name, dynamic params)
      handler;

  _FakeFirebaseFunctions(this.handler);

  @override
  HttpsCallable httpsCallable(
    String name, {
    HttpsCallableOptions? options,
  }) {
    return _FakeHttpsCallable((params) => handler(name, params));
  }
}

class _AgeGateFakeAuthService extends AuthService {
  User? _user;
  int signOutCallCount = 0;
  final User? upgradedUserOnGoogle;
  final FirebaseFirestore? injectedDb;

  _AgeGateFakeAuthService({
    User? user,
    this.upgradedUserOnGoogle,
    this.injectedDb,
  }) {
    _user = user;
  }

  @override
  User? get currentUser => _user;

  @override
  Stream<User?> get authStateChanges => Stream.value(_user);

  @override
  Future<UserCredential> signInWithPhoneCredential({
    required String verificationId,
    required String smsCode,
  }) async {
    return _FakeUserCredential(_user);
  }

  @override
  Future<void> updatePhoneVerificationStatus({
    required String uid,
    required String phoneNumber,
  }) async {
    if (injectedDb != null) {
      await injectedDb!.collection('users').doc(uid).set({
        'uid': uid,
        'phoneNumber': phoneNumber,
      }, SetOptions(merge: true));
    }
  }

  @override
  Future<UserCredential?> linkWithGoogle() async {
    if (upgradedUserOnGoogle != null) {
      _user = upgradedUserOnGoogle;
    }
    return _FakeUserCredential(_user);
  }

  @override
  Future<String> getVerifiedRole({
    User? user,
    bool forceRefresh = false,
  }) async =>
      'client';

  @override
  Future<void> signOut() async {
    signOutCallCount += 1;
    _user = null;
  }
}

class _FakeUserCredential extends Fake implements UserCredential {
  @override
  final User? user;

  _FakeUserCredential(this.user);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setupFirebaseCoreMocks();

  setUpAll(() async {
    GoogleFonts.config.allowRuntimeFetching = false;
    await Firebase.initializeApp();
  });

  setUp(() {
    final binding = TestWidgetsFlutterBinding.ensureInitialized();
    binding.platformDispatcher.views.first.physicalSize =
        const Size(1080, 2400);
    binding.platformDispatcher.views.first.devicePixelRatio = 1.0;
  });

  tearDown(() {
    final binding = TestWidgetsFlutterBinding.ensureInitialized();
    binding.platformDispatcher.views.first.resetPhysicalSize();
    binding.platformDispatcher.views.first.resetDevicePixelRatio();
  });

  group('18+ DOB Age Gate & Access Denial Flow', () {
    testWidgets(
      'New client without DOB is routed to AgeVerificationScreen, and 18+ DOB proceeds to ProfileSetupScreen',
      (tester) async {
        final fakeDb = FakeFirebaseFirestore();
        final mockUser = _AgeGateFakeUser(uid: 'new_client_adult');
        final fakeAuth = _AgeGateFakeAuthService(user: mockUser);

        await tester.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () {
                  AuthRouting.routeUserAfterAuth(
                    context,
                    mockUser,
                    defaultRole: 'client',
                    authService: fakeAuth,
                    firestore: fakeDb,
                  );
                },
                child: const Text('Start'),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Start'));
        await tester.pumpAndSettle();

        expect(find.byType(AgeVerificationScreen), findsOneWidget);
        expect(find.text('Verify your age'), findsOneWidget);

        // Enter an invalid calendar date first -> inline error, stays on screen
        await tester.enterText(find.byKey(const Key('dob_month_field')), '02');
        await tester.enterText(find.byKey(const Key('dob_day_field')), '30');
        await tester.enterText(find.byKey(const Key('dob_year_field')), '1998');
        await tester.tap(find.byKey(const Key('dob_continue_button')));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('dob_error_text')), findsOneWidget);
        expect(find.byType(AgeVerificationScreen), findsOneWidget);

        // Enter a valid 18+ DOB
        await tester.enterText(find.byKey(const Key('dob_month_field')), '04');
        await tester.enterText(find.byKey(const Key('dob_day_field')), '19');
        await tester.enterText(find.byKey(const Key('dob_year_field')), '1998');
        await tester.tap(find.byKey(const Key('dob_continue_button')));
        await tester.pumpAndSettle();

        // Proceeds to client ProfileSetupScreen & persists verified DOB
        expect(find.byType(ProfileSetupScreen), findsOneWidget);
        final doc = await fakeDb.collection('users').doc(mockUser.uid).get();
        expect(doc.data()?['ageVerified'], isTrue);
        expect(doc.data()?['ageBlocked'], isFalse);
        expect(doc.data()?['dateOfBirth'], '1998-04-19');
      },
    );

    testWidgets(
      'New artist enters 18+ DOB and proceeds to ArtistInfoScreen',
      (tester) async {
        final fakeDb = FakeFirebaseFirestore();
        final mockUser = _AgeGateFakeUser(uid: 'new_artist_adult');
        final fakeAuth = _AgeGateFakeAuthService(user: mockUser);

        await tester.pumpWidget(
          MaterialApp(
            home: AgeVerificationScreen(
              user: mockUser,
              defaultRole: 'artist',
              authService: fakeAuth,
              firestore: fakeDb,
              nowProvider: () => DateTime(2026, 12, 5),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.enterText(find.byKey(const Key('dob_month_field')), '08');
        await tester.enterText(find.byKey(const Key('dob_day_field')), '12');
        await tester.enterText(find.byKey(const Key('dob_year_field')), '1995');
        await tester.tap(find.byKey(const Key('dob_continue_button')));
        await tester.pumpAndSettle();

        expect(find.byType(ArtistInfoScreen), findsOneWidget);
      },
    );

    testWidgets(
      'Under-18 DOB prompts confirmation first; tapping Edit date lets user correct typo without blocking',
      (tester) async {
        final fakeDb = FakeFirebaseFirestore();
        final mockUser = _AgeGateFakeUser(uid: 'adult_typo_user');
        final fakeAuth = _AgeGateFakeAuthService(user: mockUser);

        await tester.pumpWidget(
          MaterialApp(
            home: AgeVerificationScreen(
              user: mockUser,
              defaultRole: 'client',
              authService: fakeAuth,
              firestore: fakeDb,
              nowProvider: () => DateTime(2026, 12, 5),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Accidentally enters 2016 instead of 1996
        await tester.enterText(find.byKey(const Key('dob_month_field')), '04');
        await tester.enterText(find.byKey(const Key('dob_day_field')), '19');
        await tester.enterText(find.byKey(const Key('dob_year_field')), '2016');
        await tester.tap(find.byKey(const Key('dob_continue_button')));
        await tester.pumpAndSettle();

        // Confirmation dialog appears with readable date
        expect(find.byKey(const Key('dob_underage_confirm_dialog')), findsOneWidget);
        expect(find.textContaining('April 19, 2016'), findsOneWidget);

        // Tap Edit date -> stays on AgeVerificationScreen, not blocked or signed out
        await tester.tap(find.byKey(const Key('dob_confirm_edit_button')));
        await tester.pumpAndSettle();

        expect(find.byType(AgeVerificationScreen), findsOneWidget);
        expect(find.byType(AgeDeniedScreen), findsNothing);
        expect(fakeAuth.signOutCallCount, 0);
        final docBeforeFix =
            await fakeDb.collection('users').doc(mockUser.uid).get();
        expect(docBeforeFix.exists, isFalse);

        // Fix year to 1996 -> proceeds cleanly to ProfileSetupScreen
        await tester.enterText(find.byKey(const Key('dob_year_field')), '1996');
        await tester.tap(find.byKey(const Key('dob_continue_button')));
        await tester.pumpAndSettle();

        expect(find.byType(ProfileSetupScreen), findsOneWidget);
        final docAfterFix =
            await fakeDb.collection('users').doc(mockUser.uid).get();
        expect(docAfterFix.data()?['ageVerified'], isTrue);
        expect(docAfterFix.data()?['dateOfBirth'], '1996-04-19');
      },
    );

    testWidgets(
      'Under-18 DOB confirmed in dialog flags account as ageBlocked, signs user out, and shows AgeDeniedScreen',
      (tester) async {
        final fakeDb = FakeFirebaseFirestore();
        final mockUser = _AgeGateFakeUser(uid: 'underage_user_1');
        final fakeAuth = _AgeGateFakeAuthService(user: mockUser);

        await tester.pumpWidget(
          MaterialApp(
            home: AgeVerificationScreen(
              user: mockUser,
              defaultRole: 'client',
              authService: fakeAuth,
              firestore: fakeDb,
              nowProvider: () => DateTime(2026, 12, 5),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Born Dec 6, 2008 -> 17 years old on Dec 5, 2026
        await tester.enterText(find.byKey(const Key('dob_month_field')), '12');
        await tester.enterText(find.byKey(const Key('dob_day_field')), '06');
        await tester.enterText(find.byKey(const Key('dob_year_field')), '2008');
        await tester.tap(find.byKey(const Key('dob_continue_button')));
        await tester.pumpAndSettle();

        // Confirmation dialog appears; user taps Confirm
        expect(find.byKey(const Key('dob_underage_confirm_dialog')), findsOneWidget);
        expect(find.textContaining('December 6, 2008'), findsOneWidget);
        await tester.tap(find.byKey(const Key('dob_confirm_submit_button')));
        await tester.pumpAndSettle();

        expect(find.byType(AgeDeniedScreen), findsOneWidget);
        expect(find.byKey(const Key('age_denied_title')), findsOneWidget);
        expect(fakeAuth.signOutCallCount, 1);

        final doc = await fakeDb.collection('users').doc(mockUser.uid).get();
        expect(doc.data()?['ageBlocked'], isTrue);
        expect(doc.data()?['ageVerified'], isFalse);
        // Data minimization: minor's raw dateOfBirth must NOT be persisted.
        expect(doc.data()?.containsKey('dateOfBirth'), isFalse);
      },
    );

    testWidgets(
      'Previously ageBlocked account is immediately signed out and routed to AgeDeniedScreen on re-sign-in',
      (tester) async {
        final fakeDb = FakeFirebaseFirestore();
        final mockUser = _AgeGateFakeUser(uid: 'previously_blocked_user');
        final fakeAuth = _AgeGateFakeAuthService(user: mockUser);

        await fakeDb.collection('users').doc(mockUser.uid).set({
          'uid': mockUser.uid,
          'role': 'client',
          'ageBlocked': true,
          'ageVerified': false,
          'dateOfBirth': '2010-05-01',
        });

        await tester.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () {
                  AuthRouting.routeUserAfterAuth(
                    context,
                    mockUser,
                    defaultRole: 'client',
                    authService: fakeAuth,
                    firestore: fakeDb,
                  );
                },
                child: const Text('Re-Sign-In'),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Re-Sign-In'));
        await tester.pumpAndSettle();

        expect(find.byType(AgeDeniedScreen), findsOneWidget);
        expect(fakeAuth.signOutCallCount, 1);
      },
    );

    testWidgets(
      'Existing completed user without DOB is prompted once, then routed straight to MainFeedScreen',
      (tester) async {
        final fakeDb = FakeFirebaseFirestore();
        final mockUser = _AgeGateFakeUser(uid: 'legacy_client_no_dob');
        final fakeAuth = _AgeGateFakeAuthService(user: mockUser);

        await fakeDb.collection('users').doc(mockUser.uid).set({
          'uid': mockUser.uid,
          'role': 'client',
          'profileCompleted': true,
          'aesthetics': ['traditional'],
        });

        await tester.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () {
                  AuthRouting.routeUserAfterAuth(
                    context,
                    mockUser,
                    defaultRole: 'client',
                    authService: fakeAuth,
                    firestore: fakeDb,
                  );
                },
                child: const Text('Legacy Sign-In'),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Legacy Sign-In'));
        await tester.pumpAndSettle();

        expect(find.byType(AgeVerificationScreen), findsOneWidget);

        await tester.enterText(find.byKey(const Key('dob_month_field')), '07');
        await tester.enterText(find.byKey(const Key('dob_day_field')), '04');
        await tester.enterText(find.byKey(const Key('dob_year_field')), '1990');
        await tester.tap(find.byKey(const Key('dob_continue_button')));
        await tester.pumpAndSettle();

        expect(find.byType(MainFeedScreen), findsOneWidget);
      },
    );

    testWidgets(
      'Guest (anonymous) user bypasses AgeVerificationScreen and goes to MainFeedScreen',
      (tester) async {
        final fakeDb = FakeFirebaseFirestore();
        final guestUser = _AgeGateFakeUser(
          uid: 'guest_anon_1',
          email: null,
          isAnonymous: true,
        );
        final fakeAuth = _AgeGateFakeAuthService(user: guestUser);

        await tester.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () {
                  AuthRouting.routeUserAfterAuth(
                    context,
                    guestUser,
                    authService: fakeAuth,
                    firestore: fakeDb,
                  );
                },
                child: const Text('Guest'),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Guest'));
        await tester.pumpAndSettle();

        expect(find.byType(MainFeedScreen), findsOneWidget);
        expect(find.byType(AgeVerificationScreen), findsNothing);
      },
    );

    testWidgets(
      'SplashScreen routes unverified signed-in user to AgeVerificationScreen on cold start',
      (tester) async {
        final fakeDb = FakeFirebaseFirestore();
        final mockUser = _AgeGateFakeUser(uid: 'splash_unverified_1');
        final fakeAuth = _AgeGateFakeAuthService(user: mockUser);

        await fakeDb.collection('users').doc(mockUser.uid).set({
          'uid': mockUser.uid,
          'role': 'client',
          'profileCompleted': true,
          'aesthetics': ['traditional'],
        });

        await tester.pumpWidget(
          MaterialApp(
            home: SplashScreen(
              delay: Duration.zero,
              authService: fakeAuth,
              firestore: fakeDb,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(AgeVerificationScreen), findsOneWidget);
        expect(find.byType(MainFeedScreen), findsNothing);
      },
    );

    testWidgets(
      'SplashScreen signs out ageBlocked user and routes to AgeDeniedScreen on cold start',
      (tester) async {
        final fakeDb = FakeFirebaseFirestore();
        final mockUser = _AgeGateFakeUser(uid: 'splash_blocked_1');
        final fakeAuth = _AgeGateFakeAuthService(user: mockUser);

        await fakeDb.collection('users').doc(mockUser.uid).set({
          'uid': mockUser.uid,
          'role': 'client',
          'ageBlocked': true,
          'ageVerified': false,
        });

        await tester.pumpWidget(
          MaterialApp(
            home: SplashScreen(
              delay: Duration.zero,
              authService: fakeAuth,
              firestore: fakeDb,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(AgeDeniedScreen), findsOneWidget);
        expect(fakeAuth.signOutCallCount, 1);
      },
    );

    testWidgets(
      'GuestAuthPromptBottomSheet.ensureAuthenticated requires 18+ age verification after guest upgrade before allowing booking',
      (tester) async {
        final fakeDb = FakeFirebaseFirestore();
        final guestUser = _AgeGateFakeUser(
          uid: 'guest_upgrade_1',
          email: null,
          isAnonymous: true,
        );
        final upgradedUser = _AgeGateFakeUser(
          uid: 'guest_upgrade_1',
          email: 'upgraded@flash.ink',
          isAnonymous: false,
        );
        final fakeAuth = _AgeGateFakeAuthService(
          user: guestUser,
          upgradedUserOnGoogle: upgradedUser,
        );

        bool? result;
        await tester.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (context) => Scaffold(
                body: ElevatedButton(
                  onPressed: () async {
                    result = await GuestAuthPromptBottomSheet.ensureAuthenticated(
                      context,
                      actionType: AuthActionPromptType.bookFlash,
                      authService: fakeAuth,
                      firestore: fakeDb,
                      nowProvider: () => DateTime(2026, 12, 5),
                    );
                  },
                  child: const Text('Book Now'),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Book Now'));
        await tester.pumpAndSettle();

        // Guest prompt opens -> tap Google to upgrade account
        expect(find.text('Book Your Flash Piece'), findsOneWidget);
        await tester.tap(find.byType(GoogleLogo));
        await tester.pumpAndSettle();

        // Must land on AgeVerificationScreen before booking can proceed
        expect(find.byType(AgeVerificationScreen), findsOneWidget);
        expect(result, isNull);

        // Complete 18+ DOB -> pops true back to caller
        await tester.enterText(find.byKey(const Key('dob_month_field')), '04');
        await tester.enterText(find.byKey(const Key('dob_day_field')), '19');
        await tester.enterText(find.byKey(const Key('dob_year_field')), '1998');
        await tester.tap(find.byKey(const Key('dob_continue_button')));
        await tester.pumpAndSettle();

        expect(result, isTrue);
        final doc = await fakeDb.collection('users').doc(upgradedUser.uid).get();
        expect(doc.data()?['ageVerified'], isTrue);
        expect(doc.data()?['dateOfBirth'], '1998-04-19');
      },
    );

    testWidgets(
      'GuestAuthPromptBottomSheet.ensureAuthenticated blocks and routes to AgeDeniedScreen if signed-in user is ageBlocked',
      (tester) async {
        final fakeDb = FakeFirebaseFirestore();
        final blockedUser = _AgeGateFakeUser(uid: 'blocked_booker_1');
        final fakeAuth = _AgeGateFakeAuthService(user: blockedUser);

        await fakeDb.collection('users').doc(blockedUser.uid).set({
          'uid': blockedUser.uid,
          'role': 'client',
          'ageBlocked': true,
          'ageVerified': false,
        });

        bool? result;
        await tester.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (context) => Scaffold(
                body: ElevatedButton(
                  onPressed: () async {
                    result = await GuestAuthPromptBottomSheet.ensureAuthenticated(
                      context,
                      actionType: AuthActionPromptType.bookFlash,
                      authService: fakeAuth,
                      firestore: fakeDb,
                    );
                  },
                  child: const Text('Book Blocked'),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Book Blocked'));
        await tester.pumpAndSettle();

        expect(result, isFalse);
        expect(find.byType(AgeDeniedScreen), findsOneWidget);
        expect(fakeAuth.signOutCallCount, 1);
      },
    );

    testWidgets(
      'AgeVerificationScreen splits pasted 8-digit DOB across MM/DD/YYYY and surfaces backend error states cleanly',
      (tester) async {
        final mockUser = _AgeGateFakeUser(uid: 'paste_and_error_user');
        final fakeAuth = _AgeGateFakeAuthService(user: mockUser);
        final fakeFunctions = _FakeFirebaseFunctions((name, params) async {
          throw FirebaseFunctionsException(
            code: 'unavailable',
            message: 'Backend temporarily unavailable',
          );
        });

        await tester.pumpWidget(
          MaterialApp(
            home: AgeVerificationScreen(
              user: mockUser,
              authService: fakeAuth,
              ageVerificationService: AgeVerificationService(
                functions: fakeFunctions,
                nowProvider: () => DateTime(2026, 12, 5),
              ),
              nowProvider: () => DateTime(2026, 12, 5),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Paste a full formatted date into the month field
        await tester.enterText(
          find.byKey(const Key('dob_month_field')),
          '04/19/1998',
        );
        await tester.pumpAndSettle();

        final monthField = tester.widget<TextField>(
          find.byKey(const Key('dob_month_field')),
        );
        final dayField = tester.widget<TextField>(
          find.byKey(const Key('dob_day_field')),
        );
        final yearField = tester.widget<TextField>(
          find.byKey(const Key('dob_year_field')),
        );
        expect(monthField.controller?.text, '04');
        expect(dayField.controller?.text, '19');
        expect(yearField.controller?.text, '1998');

        // Submit -> Cloud Function unavailable error surfaces inline
        await tester.tap(find.byKey(const Key('dob_continue_button')));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('dob_error_text')), findsOneWidget);
        expect(find.byType(AgeVerificationScreen), findsOneWidget);
      },
    );

    testWidgets(
      'AgeDeniedScreen navigates to SupportEscalationScreen and RoleSelectionScreen',
      (tester) async {
        await tester.pumpWidget(
          const ProviderScope(
            child: MaterialApp(
              home: AgeDeniedScreen(initialEmail: 'minor@flash.ink'),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Tap Contact support
        await tester.tap(find.byKey(const Key('age_denied_support_button')));
        await tester.pumpAndSettle();
        expect(find.byType(SupportEscalationScreen), findsOneWidget);

        // Return to AgeDeniedScreen and tap Return to start
        Navigator.of(
          tester.element(find.byType(SupportEscalationScreen)),
        ).pop();
        await tester.pumpAndSettle();
        expect(find.byType(AgeDeniedScreen), findsOneWidget);

        await tester.tap(find.byKey(const Key('age_denied_return_button')));
        await tester.pumpAndSettle();
        expect(find.byType(RoleSelectionScreen), findsOneWidget);
      },
    );
  });

  group('AgeVerificationService Cloud Function integration', () {
    test('sends ISO DOB + timeZoneOffsetMinutes and refreshes ID token on verified', () async {
      final user = _AgeGateFakeUser(uid: 'cf_adult_1');
      Map<String, dynamic>? capturedParams;
      String? capturedFn;

      final service = AgeVerificationService(
        functions: _FakeFirebaseFunctions((name, params) async {
          capturedFn = name;
          capturedParams = Map<String, dynamic>.from(params as Map);
          return {'ageVerified': true, 'ageBlocked': false, 'dateOfBirth': '1998-04-19'};
        }),
        nowProvider: () => DateTime(2026, 12, 5, 10, 0),
      );

      final result = await service.submitDateOfBirth(
        user: user,
        birthDate: DateTime(1998, 4, 19),
      );

      expect(capturedFn, 'verifyDateOfBirth');
      expect(capturedParams?['dateOfBirth'], '1998-04-19');
      expect(capturedParams?['timeZoneOffsetMinutes'], isA<int>());
      expect(result.status, AgeVerificationStatus.verified);
      expect(user.refreshTokenCallCount, 1);
    });

    test('maps deniedUnderage, invalid-argument, permission-denied, and server errors', () async {
      final user = _AgeGateFakeUser(uid: 'cf_error_cases');

      final deniedService = AgeVerificationService(
        functions: _FakeFirebaseFunctions((_, _) async => {
              'ageVerified': false,
              'ageBlocked': true,
              'message': 'Must be 18+',
            }),
      );
      final denied = await deniedService.submitDateOfBirth(
        user: user,
        birthDate: DateTime(2012, 1, 1),
      );
      expect(denied.status, AgeVerificationStatus.deniedUnderage);
      expect(denied.isoDateOfBirth, isNull);

      final invalidArgService = AgeVerificationService(
        functions: _FakeFirebaseFunctions((_, _) async {
          throw FirebaseFunctionsException(
            code: 'invalid-argument',
            message: 'Date of birth cannot be in the future.',
          );
        }),
      );
      final invalidArg = await invalidArgService.submitDateOfBirth(
        user: user,
        birthDate: DateTime(2030, 1, 1),
      );
      expect(invalidArg.status, AgeVerificationStatus.error);
      expect(invalidArg.message, contains('future'));

      final permDeniedService = AgeVerificationService(
        functions: _FakeFirebaseFunctions((_, _) async {
          throw FirebaseFunctionsException(
            code: 'permission-denied',
            message: 'Restricted account',
          );
        }),
      );
      final permDenied = await permDeniedService.submitDateOfBirth(
        user: user,
        birthDate: DateTime(2012, 1, 1),
      );
      expect(permDenied.status, AgeVerificationStatus.deniedUnderage);
    });

    test(
      'passing a live-like FirebaseFirestore instance still invokes verifyDateOfBirth Cloud Function and never silently swallows rejected fallback writes',
      () async {
        final user = _AgeGateFakeUser(
          uid: 'phone_live_user',
          email: null,
          phoneNumber: '+15550192834',
        );
        final liveFirestoreStub = _LiveFirestoreRulesStub();
        int callableInvocations = 0;

        final workingService = AgeVerificationService(
          firestore: liveFirestoreStub,
          functions: _FakeFirebaseFunctions((name, params) async {
            callableInvocations += 1;
            expect(name, 'verifyDateOfBirth');
            return {
              'ageVerified': true,
              'ageBlocked': false,
              'dateOfBirth': '1991-06-15',
            };
          }),
          nowProvider: () => DateTime(2026, 12, 11),
        );

        expect(
          AgeVerificationService.isTestFirestoreDouble(liveFirestoreStub),
          isFalse,
        );

        final verifiedResult = await workingService.submitDateOfBirth(
          user: user,
          birthDate: DateTime(1991, 6, 15),
        );
        expect(callableInvocations, 1);
        expect(liveFirestoreStub.writeAttempts, 0);
        expect(verifiedResult.status, AgeVerificationStatus.verified);
        expect(verifiedResult.isoDateOfBirth, '1991-06-15');

        // If Cloud Function is unreachable (no injected functions double) and
        // live Firestore Security Rules reject direct client writes, it MUST
        // return AgeVerificationStatus.error rather than pretending verification
        // succeeded without persisting.
        final unpersistedService = AgeVerificationService(
          firestore: liveFirestoreStub,
          nowProvider: () => DateTime(2026, 12, 11),
        );
        final failedResult = await unpersistedService.submitDateOfBirth(
          user: user,
          birthDate: DateTime(1991, 6, 15),
        );
        expect(failedResult.status, AgeVerificationStatus.error);
      },
    );
  });

  group('Established age-verified accounts re-login (Phone OTP, Claims & Firestore)', () {
    testWidgets(
      'Established client logging back in via PhoneVerificationScreen text OTP is NOT asked for date of birth again',
      (tester) async {
        AuthService.invalidateSessionState();
        final fakeDb = FakeFirebaseFirestore();
        final phoneUser = _AgeGateFakeUser(
          uid: 'established_phone_client',
          email: null,
          phoneNumber: '+15550192834',
        );
        final fakeAuth = _AgeGateFakeAuthService(
          user: phoneUser,
          injectedDb: fakeDb,
        );

        await fakeDb.collection('users').doc(phoneUser.uid).set({
          'uid': phoneUser.uid,
          'role': 'client',
          'phoneNumber': '+15550192834',
          'profileCompleted': true,
          'aesthetics': ['traditional', 'blackwork'],
          'ageVerified': true,
          'ageBlocked': false,
          'dateOfBirth': '1991-06-15',
        });

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              firebaseFirestoreProvider.overrideWithValue(fakeDb),
            ],
            child: MaterialApp(
              home: PhoneVerificationScreen(
                phoneNumber: '+15550192834',
                verificationId: 'vid_established_client',
                role: 'client',
                authService: fakeAuth,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Enter 6-digit SMS OTP
        await tester.enterText(find.byType(TextField), '123456');
        await tester.pumpAndSettle();

        // Must skip AgeVerificationScreen completely and land on MainFeedScreen
        expect(find.byType(AgeVerificationScreen), findsNothing);
        expect(find.byType(MainFeedScreen), findsOneWidget);
      },
    );

    testWidgets(
      'Established artist logging back in via PhoneVerificationScreen text OTP skips AgeVerificationScreen and lands on ArtistDashboardScreen',
      (tester) async {
        AuthService.invalidateSessionState();
        final fakeDb = FakeFirebaseFirestore();
        final artistPhoneUser = _AgeGateFakeUser(
          uid: 'established_phone_artist',
          email: null,
          phoneNumber: '+15558889999',
        );
        final fakeAuth = _AgeGateFakeAuthService(
          user: artistPhoneUser,
          injectedDb: fakeDb,
        );

        await fakeDb.collection('users').doc(artistPhoneUser.uid).set({
          'uid': artistPhoneUser.uid,
          'role': 'client',
          'isArtist': true,
          'activeMode': 'artist',
          'phoneNumber': '+15558889999',
          'profileCompleted': true,
          'ageVerified': true,
          'ageBlocked': false,
        });
        await fakeDb.collection('artists').doc(artistPhoneUser.uid).set({
          'id': artistPhoneUser.uid,
          'name': 'Saam Ink',
          'profileCompleted': true,
          'isBooksOpen': false,
        });

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              firebaseFirestoreProvider.overrideWithValue(fakeDb),
            ],
            child: MaterialApp(
              home: PhoneVerificationScreen(
                phoneNumber: '+15558889999',
                verificationId: 'vid_established_artist',
                role: 'artist',
                authService: fakeAuth,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.enterText(find.byType(TextField), '654321');
        await tester.pumpAndSettle();

        expect(find.byType(AgeVerificationScreen), findsNothing);
        expect(find.byType(ArtistDashboardScreen), findsOneWidget);
      },
    );

    testWidgets(
      'Account with ageVerified: true in Firebase Auth Custom Claims skips AgeVerificationScreen even when Firestore dateOfBirth is absent',
      (tester) async {
        AuthService.invalidateSessionState();
        final fakeDb = FakeFirebaseFirestore();
        final claimVerifiedUser = _AgeGateFakeUser(
          uid: 'claim_verified_client',
          email: null,
          phoneNumber: '+15557776666',
          customClaims: const {'ageVerified': true, 'ageBlocked': false},
        );
        final fakeAuth = _AgeGateFakeAuthService(user: claimVerifiedUser);

        await fakeDb.collection('users').doc(claimVerifiedUser.uid).set({
          'uid': claimVerifiedUser.uid,
          'role': 'client',
          'profileCompleted': true,
          'aesthetics': ['fineline'],
        });

        await tester.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () {
                  AuthRouting.routeUserAfterAuth(
                    context,
                    claimVerifiedUser,
                    defaultRole: 'client',
                    authService: fakeAuth,
                    firestore: fakeDb,
                  );
                },
                child: const Text('Login With Claim'),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Login With Claim'));
        await tester.pumpAndSettle();

        expect(find.byType(AgeVerificationScreen), findsNothing);
        expect(find.byType(MainFeedScreen), findsOneWidget);
      },
    );
  });
}
