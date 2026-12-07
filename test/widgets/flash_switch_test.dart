import 'package:flash_ink/features/onboarding/client/client_notifications_screen.dart';
import 'package:flash_ink/theme/app_theme.dart';
import 'package:flash_ink/widgets/flash_switch.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('FlashSwitch platform-adaptive rendering', () {
    testWidgets('renders CupertinoSwitch with iOS colors on iOS', (
      WidgetTester tester,
    ) async {
      bool? toggledValue;

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.darkTheme().copyWith(platform: TargetPlatform.iOS),
          home: Scaffold(
            body: FlashSwitch(
              value: true,
              semanticLabel: 'Enable Push Notifications',
              onChanged: (val) => toggledValue = val,
            ),
          ),
        ),
      );

      expect(find.byType(CupertinoSwitch), findsOneWidget);
      expect(find.byType(Switch), findsNothing);

      final cupertinoSwitch =
          tester.widget<CupertinoSwitch>(find.byType(CupertinoSwitch));
      expect(cupertinoSwitch.activeTrackColor, equals(AppTheme.switchActive));
      expect(
        cupertinoSwitch.inactiveTrackColor,
        equals(AppTheme.switchInactive),
      );

      await tester.tap(find.byType(FlashSwitch));
      expect(toggledValue, isFalse);
    });

    testWidgets('renders CupertinoSwitch on macOS', (
      WidgetTester tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.darkTheme().copyWith(platform: TargetPlatform.macOS),
          home: Scaffold(
            body: FlashSwitch(
              value: false,
              onChanged: (_) {},
            ),
          ),
        ),
      );

      expect(find.byType(CupertinoSwitch), findsOneWidget);
      expect(find.byType(Switch), findsNothing);
    });

    testWidgets('renders Material 3 Switch with theme defaults on Android', (
      WidgetTester tester,
    ) async {
      bool? toggledValue;

      await tester.pumpWidget(
        MaterialApp(
          theme:
              AppTheme.darkTheme().copyWith(platform: TargetPlatform.android),
          home: Scaffold(
            body: FlashSwitch(
              value: false,
              semanticLabel: 'Enable Push Notifications',
              onChanged: (val) => toggledValue = val,
            ),
          ),
        ),
      );

      expect(find.byType(Switch), findsOneWidget);
      expect(find.byType(CupertinoSwitch), findsNothing);

      final materialSwitch = tester.widget<Switch>(find.byType(Switch));
      expect(materialSwitch.activeTrackColor, isNull);
      expect(materialSwitch.inactiveTrackColor, isNull);

      await tester.tap(find.byType(FlashSwitch));
      expect(toggledValue, isTrue);
    });
  });

  group('ClientNotificationsScreen toggle integration', () {
    testWidgets('uses FlashSwitch and adapts to iOS vs Android', (
      WidgetTester tester,
    ) async {
      // iOS check
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.darkTheme().copyWith(platform: TargetPlatform.iOS),
          home: const ClientNotificationsScreen(),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('notification_permission_switch')),
        findsOneWidget,
      );
      expect(find.byType(FlashSwitch), findsOneWidget);
      expect(find.byType(CupertinoSwitch), findsOneWidget);
      expect(find.byType(Switch), findsNothing);

      // Android check
      await tester.pumpWidget(
        MaterialApp(
          theme:
              AppTheme.darkTheme().copyWith(platform: TargetPlatform.android),
          home: const ClientNotificationsScreen(),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(FlashSwitch), findsOneWidget);
      expect(find.byType(Switch), findsOneWidget);
      expect(find.byType(CupertinoSwitch), findsNothing);
    });

    testWidgets('fades feature items and toggle card in from top to bottom', (
      WidgetTester tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.darkTheme().copyWith(platform: TargetPlatform.iOS),
          home: const ClientNotificationsScreen(),
        ),
      );

      double opacityOf(int index) => tester
          .widget<Opacity>(find.byKey(Key('notification_entrance_item_$index')))
          .opacity;

      // Initially all items start transparent before advancing the clock.
      expect(opacityOf(0), equals(0.0));
      expect(opacityOf(3), equals(0.0));

      // Mid-cascade: top feature has progressed further than lower items.
      await tester.pump(const Duration(milliseconds: 250));
      expect(opacityOf(0), greaterThan(0.0));
      expect(opacityOf(0), greaterThan(opacityOf(1)));
      expect(opacityOf(3), equals(0.0));

      // After full cascade settles, all 4 items are fully opaque.
      await tester.pumpAndSettle();
      for (int i = 0; i < 4; i++) {
        expect(opacityOf(i), equals(1.0));
      }
    });

    testWidgets('skips entrance animation when reduced motion is enabled', (
      WidgetTester tester,
    ) async {
      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: MaterialApp(
            theme: AppTheme.darkTheme().copyWith(platform: TargetPlatform.iOS),
            home: const ClientNotificationsScreen(),
          ),
        ),
      );

      for (int i = 0; i < 4; i++) {
        final opacity = tester
            .widget<Opacity>(find.byKey(Key('notification_entrance_item_$i')))
            .opacity;
        expect(opacity, equals(1.0));
      }
    });
  });
}
