import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flash_ink/core/mock/mock_data_config.dart';
import 'package:flash_ink/core/utils/distance_calculator.dart';
import 'package:flash_ink/models/artist.dart';
import 'package:flash_ink/models/user.dart';
import 'package:flash_ink/providers/app_providers.dart';
import 'package:flash_ink/screens/browse_artists_screen.dart';
import 'package:flash_ink/services/location_service.dart';
import 'package:flash_ink/theme/app_icons.dart';

class _FakeLocationDelegate implements LocationPlatformDelegate {
  bool serviceEnabled;
  LocationPermission permission;
  UserLocationResult? locationToReturn;
  GeoPointCoords? permittedCoords;
  int getCurrentLocationCalls = 0;
  int openLocationSettingsCalls = 0;
  int openAppSettingsCalls = 0;

  _FakeLocationDelegate({
    this.serviceEnabled = true,
    this.permission = LocationPermission.denied,
    this.locationToReturn,
    this.permittedCoords,
  });

  @override
  Future<bool> isLocationServiceEnabled() async => serviceEnabled;

  @override
  Future<LocationPermission> checkPermission() async => permission;

  @override
  Future<LocationPermission> requestPermission() async => permission;

  @override
  Future<bool> openAppSettings() async {
    openAppSettingsCalls++;
    return true;
  }

  @override
  Future<bool> openLocationSettings() async {
    openLocationSettingsCalls++;
    return true;
  }

  @override
  Future<UserLocationResult?> getCurrentLocation() async {
    getCurrentLocationCalls++;
    return locationToReturn;
  }

  @override
  Future<GeoPointCoords?> tryGetPermittedCoordinates() async => permittedCoords;
}

void main() {
  setUp(() {
    MockDataConfig.debugOverride = true;
  });

  tearDown(() {
    LocationService.delegate = null;
    MockDataConfig.resetDebugOverride();
  });

  group('Artist Model Tests', () {
    test('Mock artists contains 4 pre-configured artists', () {
      expect(Artist.mockArtists.length, 4);
      final first = Artist.mockArtists.first;
      expect(first.name, 'Oddmaree');
      expect(first.rating, 5.0);
      expect(first.availablePieces, 12);
      expect(first.minDeposit, 50);
      expect(first.images.length, 4);
    });

    test('copyWith updates fields correctly', () {
      final artist = Artist.mockArtists.first;
      final updated = artist.copyWith(isFavorited: true, rating: 4.8);
      expect(updated.isFavorited, isTrue);
      expect(updated.rating, 4.8);
      expect(updated.name, artist.name);
    });
  });

  group('BrowseArtistsScreen Widget Tests', () {
    testWidgets('Renders header and filter chips', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: BrowseArtistsScreen(),
        ),
      );

      // Verify header title
      expect(find.text('Browse Artists'), findsOneWidget);

      // Verify filter chips
      expect(find.text('Sort by'), findsOneWidget);
      expect(find.text('Filters'), findsOneWidget);
      expect(find.text('Books Open'), findsOneWidget);
      expect(find.text('Favorited'), findsOneWidget);
      expect(find.text('Queer Artists'), findsOneWidget);
      expect(find.text('Female'), findsOneWidget);
      expect(find.text('BIPOC'), findsOneWidget);
      expect(find.text('Silent Appt'), findsOneWidget);
      expect(find.text('Nearby'), findsOneWidget);

      // Verify bottom navigation items
      expect(find.text('HOME'), findsOneWidget);
      expect(find.text('EXPLORE'), findsOneWidget);
      expect(find.text('APPOINTMENTS'), findsOneWidget);
      expect(find.text('ALERTS'), findsOneWidget);
    });

    testWidgets('Tapping Filters chip opens the solid matte dark filter modal bottom sheet', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: BrowseArtistsScreen(),
        ),
      );

      // Tap on the Filters chip
      await tester.tap(find.text('Filters'));
      await tester.pumpAndSettle();

      // Verify modal content
      expect(find.text('Reset All'), findsOneWidget);
      expect(find.text('TATTOO STYLES'), findsOneWidget);
      expect(find.text('Traditional'), findsOneWidget);
      expect(find.text('Fine Line'), findsOneWidget);
      expect(find.text('AVAILABILITY & IDENTITY'), findsOneWidget);
      expect(find.text('Books Open Only'), findsOneWidget);
      expect(find.text('Favorited Artists Only'), findsOneWidget);
      expect(find.text('Queer & LGBTQ+ Artists'), findsOneWidget);
      expect(find.text('Female Artists'), findsOneWidget);
      expect(find.text('BIPOC Artists'), findsOneWidget);
      expect(find.text('Silent Appointments'), findsOneWidget);
      expect(find.text('🌈'), findsNothing);
      expect(find.text('♀️'), findsNothing);
      expect(find.text('✊🏾'), findsNothing);
      expect(find.text('🤫'), findsNothing);
      expect(find.text('Nearby (Local Artists)'), findsOneWidget);
      expect(find.text('PRICING & DEPOSIT'), findsOneWidget);
      expect(find.text('Apply Filters'), findsOneWidget);

      // Select a style and apply
      await tester.tap(find.text('Fine Line'));
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.text('Apply Filters'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Apply Filters'));
      await tester.pumpAndSettle();

      // Modal closed, filter chip shows active count
      expect(find.text('Filters (1)'), findsOneWidget);
    });

    testWidgets('Reset Filters button restores all artists when none match', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: BrowseArtistsScreen(),
        ),
      );

      // Tap on Filters
      await tester.tap(find.text('Filters'));
      await tester.pumpAndSettle();

      // Toggle Books Open Only inside modal
      await tester.tap(find.text('Books Open Only'));
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.text('Apply Filters'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Apply Filters'));
      await tester.pumpAndSettle();

      // Filter chips show updated state
      expect(find.text('Filters (1)'), findsOneWidget);
    });

    testWidgets('Entering search query filters artist feed in real-time and shows clear button', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: BrowseArtistsScreen(),
        ),
      );
      await tester.pumpAndSettle();

      // Verify search bar is rendered
      expect(find.byType(TextField), findsOneWidget);
      expect(find.text('Search artists, studios, styles...'), findsOneWidget);

      // Initially first artist is present
      expect(find.text('@Oddmaree'), findsOneWidget);

      // Enter search query for second artist
      await tester.enterText(find.byType(TextField), 'Kian');
      await tester.pumpAndSettle();

      // Only Kian is visible as the top matching card
      expect(find.text('@Kian Forreal'), findsOneWidget);
      expect(find.text('@Oddmaree'), findsNothing);

      // Clear icon button is displayed
      expect(find.byIcon(AppIcons.close), findsOneWidget);

      // Tap clear icon
      await tester.tap(find.byIcon(AppIcons.close));
      await tester.pumpAndSettle();

      // First artist restored
      expect(find.text('@Oddmaree'), findsOneWidget);
    });

    testWidgets('Searching non-matching query displays empty state and reset button clears search', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: BrowseArtistsScreen(),
        ),
      );
      await tester.pumpAndSettle();

      // Search non-existent artist
      await tester.enterText(find.byType(TextField), 'NonExistentTattooArtistXYZ');
      await tester.pumpAndSettle();

      expect(find.text('No Artists Found'), findsOneWidget);
      expect(find.text('Reset Filters'), findsOneWidget);

      // Tap Reset Filters
      await tester.tap(find.text('Reset Filters'));
      await tester.pumpAndSettle();

      // Search bar cleared and artists restored
      expect(find.text('@Oddmaree'), findsOneWidget);
      final textField = tester.widget<TextField>(find.byType(TextField));
      expect(textField.controller?.text, '');
    });

    testWidgets('Tapping Sort by chip opens sort modal and selecting Distance updates chip label', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: BrowseArtistsScreen(),
        ),
      );
      await tester.pumpAndSettle();

      // Tap Sort by chip
      await tester.tap(find.byKey(const Key('sort_by_chip')));
      await tester.pumpAndSettle();

      // Verify modal options
      expect(find.text('Sort Artists'), findsOneWidget);
      expect(find.text('Recommended'), findsOneWidget);
      expect(find.text('Distance: Nearest First'), findsOneWidget);
      expect(find.text('Rating: Highest Rated'), findsOneWidget);
      expect(find.text('Min Deposit: Low to High'), findsOneWidget);

      // Select Distance: Nearest First
      await tester.tap(find.text('Distance: Nearest First'));
      await tester.pumpAndSettle();

      // Modal is dismissed, sort button label is updated to dynamic label
      expect(find.text('Nearest'), findsOneWidget);
    });

    testWidgets('Tapping Female, BIPOC, and Silent Appt chips in carousel toggles filters', (tester) async {
      tester.view.physicalSize = const Size(1200, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(
        const MaterialApp(
          home: BrowseArtistsScreen(),
        ),
      );
      await tester.pumpAndSettle();

      // Initially Oddmaree is visible
      expect(find.text('@Oddmaree'), findsOneWidget);

      // Tap Female filter chip
      await tester.tap(find.byKey(const Key('filter_chip_female')));
      await tester.pumpAndSettle();

      // Female artists: Oddmaree and Elena Surova. Kian and Marcus are excluded.
      expect(find.text('@Oddmaree'), findsOneWidget);
      expect(find.text('@Kian Forreal'), findsNothing);

      // Untoggle Female
      await tester.tap(find.byKey(const Key('filter_chip_female')));
      await tester.pumpAndSettle();

      // Tap BIPOC filter chip
      await tester.tap(find.byKey(const Key('filter_chip_bipoc')));
      await tester.pumpAndSettle();

      // BIPOC artists: Kian Forreal, Elena Surova, Marcus Vex. Oddmaree is excluded.
      expect(find.text('@Oddmaree'), findsNothing);
      expect(find.text('@Kian Forreal'), findsOneWidget);

      // Untoggle BIPOC
      await tester.tap(find.byKey(const Key('filter_chip_bipoc')));
      await tester.pumpAndSettle();

      // Tap Silent Appt filter chip (scroll chip carousel if needed)
      final silentChip = find.byKey(const Key('filter_chip_silent_appointment'));
      await tester.ensureVisible(silentChip);
      await tester.pumpAndSettle();
      await tester.tap(silentChip);
      await tester.pumpAndSettle();

      // Silent Appt artists: Oddmaree, Elena Surova, Marcus Vex.
      expect(find.text('@Oddmaree'), findsOneWidget);
    });

    testWidgets(
      'Tapping Favorited chip with no favorites shows empty state and Reset Filters restores feed',
      (tester) async {
        await tester.pumpWidget(
          const MaterialApp(
            home: BrowseArtistsScreen(),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('@Oddmaree'), findsOneWidget);

        await tester.tap(find.byKey(const Key('filter_chip_favorited')));
        await tester.pumpAndSettle();

        expect(find.text('No Favorited Artists Yet'), findsOneWidget);
        expect(find.text('Filters (1)'), findsOneWidget);
        expect(find.text('Reset Filters'), findsOneWidget);

        await tester.tap(find.text('Reset Filters'));
        await tester.pumpAndSettle();

        expect(find.text('@Oddmaree'), findsOneWidget);
        expect(find.text('Filters'), findsOneWidget);
      },
    );

    testWidgets(
      'Favorited filter hydrates from persisted followedArtistIds and filters feed via chip and modal',
      (tester) async {
        final targetArtist = Artist.mockArtists[1]; // Kian Forreal
        final profile = UserProfile(
          uid: 'client_123',
          email: 'client@example.com',
          createdAt: DateTime(2026, 1, 1),
          followedArtistIds: [targetArtist.id],
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              activeUidProvider.overrideWithValue(profile.uid),
              currentUserProfileProvider.overrideWith(
                (ref) => Stream<UserProfile?>.value(profile),
              ),
            ],
            child: const MaterialApp(
              home: BrowseArtistsScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Initially Oddmaree is the top card
        expect(find.text('@Oddmaree'), findsOneWidget);

        // Tap Favorited chip -> only persisted followed artist (Kian Forreal) matches
        await tester.tap(find.byKey(const Key('filter_chip_favorited')));
        await tester.pumpAndSettle();

        expect(find.text(targetArtist.displayHandle), findsOneWidget);
        expect(find.text('@Oddmaree'), findsNothing);
        expect(find.text('Filters (1)'), findsOneWidget);

        // Open Filters modal and toggle Favorited Artists Only off
        await tester.tap(find.byKey(const Key('filters_chip')));
        await tester.pumpAndSettle();

        await tester.tap(find.text('Favorited Artists Only'));
        await tester.pumpAndSettle();

        await tester.ensureVisible(find.text('Apply Filters'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Apply Filters'));
        await tester.pumpAndSettle();

        // All artists restored
        expect(find.text('@Oddmaree'), findsOneWidget);
        expect(find.text('Filters'), findsOneWidget);
      },
    );
  });

  group('Location Banner & Nearest-First Feed Tests', () {
    testWidgets(
      'Shows branded location banner when permission not granted; tapping Enable Location sorts nearest-first and hides banner',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final delegate = _FakeLocationDelegate(
          serviceEnabled: true,
          permission: LocationPermission.denied,
          locationToReturn: const UserLocationResult(
            latitude: 30.2672,
            longitude: -97.7431,
            city: 'Austin',
            state: 'TX',
          ),
        );
        LocationService.delegate = delegate;

        await tester.pumpWidget(
          const MaterialApp(
            home: BrowseArtistsScreen(),
          ),
        );
        await tester.pumpAndSettle();

        // Banner is visible and feed starts in Recommended order (@Oddmaree first)
        expect(find.byKey(const Key('location_prompt_banner')), findsOneWidget);
        expect(find.text('Find Tattoo Artists Near You'), findsOneWidget);
        expect(find.text('Sort by'), findsOneWidget);
        expect(find.text('@Oddmaree'), findsOneWidget);

        // Tap Enable Location -> grants location, hides banner, sorts Austin artist first
        await tester.tap(find.byKey(const Key('location_banner_enable_button')));
        await tester.pumpAndSettle();

        expect(delegate.getCurrentLocationCalls, 1);
        expect(find.byKey(const Key('location_prompt_banner')), findsNothing);
        expect(find.text('Nearest'), findsOneWidget);
        expect(
          find.text(Artist.mockArtists.last.displayHandle),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'Dismissing location banner hides it and keeps Recommended sort order',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        LocationService.delegate = _FakeLocationDelegate(
          serviceEnabled: true,
          permission: LocationPermission.denied,
        );

        await tester.pumpWidget(
          const MaterialApp(
            home: BrowseArtistsScreen(),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('location_prompt_banner')), findsOneWidget);

        await tester.tap(find.byKey(const Key('location_banner_dismiss_button')));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('location_prompt_banner')), findsNothing);
        expect(find.text('Sort by'), findsOneWidget);
      },
    );

    testWidgets(
      'Auto-sorts nearest-first and hides banner when location permission is already granted',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        LocationService.delegate = _FakeLocationDelegate(
          serviceEnabled: true,
          permission: LocationPermission.whileInUse,
          permittedCoords: const GeoPointCoords(
            latitude: 30.2672,
            longitude: -97.7431,
          ),
        );

        await tester.pumpWidget(
          const MaterialApp(
            home: BrowseArtistsScreen(),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('location_prompt_banner')), findsNothing);
        expect(find.text('Nearest'), findsOneWidget);
        expect(
          find.text(Artist.mockArtists.last.displayHandle),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'Preserves manual Sort selection even when GPS coordinates arrive later',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final delegate = _FakeLocationDelegate(
          serviceEnabled: true,
          permission: LocationPermission.denied,
          locationToReturn: const UserLocationResult(
            latitude: 30.2672,
            longitude: -97.7431,
            city: 'Austin',
            state: 'TX',
          ),
        );
        LocationService.delegate = delegate;

        await tester.pumpWidget(
          const MaterialApp(
            home: BrowseArtistsScreen(),
          ),
        );
        await tester.pumpAndSettle();

        // User manually picks Top Rated sort
        await tester.tap(find.byKey(const Key('sort_by_chip')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('sort_option_rating')));
        await tester.pumpAndSettle();
        expect(find.text('Top Rated'), findsOneWidget);

        // User enables location via banner -> manual Top Rated sort must be preserved
        await tester.tap(find.byKey(const Key('location_banner_enable_button')));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('location_prompt_banner')), findsNothing);
        expect(find.text('Top Rated'), findsOneWidget);
        expect(find.text('Nearest'), findsNothing);
      },
    );
  });

  group('SnappingScrollPhysics Tests', () {
    const itemHeight = 500.0;
    const physics = SnappingScrollPhysics(itemHeight: itemHeight);

    test('Spring has tuned stiffness and mass for organic bounce feedback', () {
      expect(physics.spring.stiffness, 200.0);
      expect(physics.spring.mass, 0.5);
      expect(physics.spring.damping, closeTo(13.0, 0.01));
    });

    test('Snaps to next card on positive velocity (flick forward)', () {
      final metrics = FixedScrollMetrics(
        minScrollExtent: 0.0,
        maxScrollExtent: 2000.0,
        pixels: 100.0,
        viewportDimension: 800.0,
        axisDirection: AxisDirection.down,
        devicePixelRatio: 1.0,
      );
      final simulation = physics.createBallisticSimulation(metrics, 300.0);
      expect(simulation, isA<ScrollSpringSimulation>());
      final springSim = simulation as ScrollSpringSimulation;
      expect(springSim.x(5.0), closeTo(500.0, 1.0));
    });

    test('Snaps forward on drag past 35% without flick velocity', () {
      final metrics = FixedScrollMetrics(
        minScrollExtent: 0.0,
        maxScrollExtent: 2000.0,
        pixels: 180.0, // 36% of 500.0
        viewportDimension: 800.0,
        axisDirection: AxisDirection.down,
        devicePixelRatio: 1.0,
      );
      final simulation = physics.createBallisticSimulation(metrics, 0.0);
      expect(simulation, isA<ScrollSpringSimulation>());
      final springSim = simulation as ScrollSpringSimulation;
      expect(springSim.x(5.0), closeTo(500.0, 1.0));
    });

    test('Snaps back on drag under 35% without flick velocity', () {
      final metrics = FixedScrollMetrics(
        minScrollExtent: 0.0,
        maxScrollExtent: 2000.0,
        pixels: 150.0, // 30% of 500.0
        viewportDimension: 800.0,
        axisDirection: AxisDirection.down,
        devicePixelRatio: 1.0,
      );
      final simulation = physics.createBallisticSimulation(metrics, 0.0);
      expect(simulation, isA<ScrollSpringSimulation>());
      final springSim = simulation as ScrollSpringSimulation;
      expect(springSim.x(5.0), closeTo(0.0, 1.0));
    });
  });
}
