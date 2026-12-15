import 'package:flash_ink/widgets/card_expand_page_route.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('CardExpandPageRoute', () {
    testWidgets('expands from source card rect into destination page and pops cleanly',
        (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: Builder(
                builder: (cardContext) {
                  return GestureDetector(
                    onTap: () {
                      Navigator.of(cardContext).push(
                        CardExpandPageRoute(
                          page: const Scaffold(
                            body: Center(child: Text('Expanded Profile')),
                          ),
                          sourceRect:
                              CardExpandPageRoute.rectFromContext(cardContext),
                          sourceChild: const ColoredBox(
                            color: Color(0xFF171A1A),
                            child: Center(child: Text('Proxy Card')),
                          ),
                        ),
                      );
                    },
                    child: const SizedBox(
                      key: Key('source_card'),
                      width: 300,
                      height: 400,
                      child: ColoredBox(color: Color(0xFF171A1A)),
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.byKey(const Key('source_card')));
      await tester.pump();
      // Early in expansion: proxy card is visibly stretching open
      await tester.pump(const Duration(milliseconds: 80));
      expect(find.text('Proxy Card'), findsOneWidget);

      // Mid-transition: destination profile is cross-fading in without overflow
      await tester.pump(const Duration(milliseconds: 160));
      expect(find.text('Expanded Profile'), findsOneWidget);

      // Complete forward transition: proxy card has faded out, profile is active
      await tester.pumpAndSettle();
      expect(find.text('Proxy Card'), findsNothing);
      expect(find.text('Expanded Profile'), findsOneWidget);

      // Pop and complete reverse collapse transition
      Navigator.of(tester.element(find.text('Expanded Profile'))).pop();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 170));
      await tester.pumpAndSettle();

      expect(find.text('Expanded Profile'), findsNothing);
      expect(find.byKey(const Key('source_card')), findsOneWidget);
    });

    testWidgets('falls back to fade transition when disableAnimations is true',
        (tester) async {
      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => ElevatedButton(
                  onPressed: () {
                    Navigator.of(context).push(
                      CardExpandPageRoute(
                        page: const Scaffold(
                          body: Text('Reduced Motion Profile'),
                        ),
                        sourceRect: const Rect.fromLTWH(20, 100, 320, 420),
                      ),
                    );
                  },
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));

      expect(
        find.ancestor(
          of: find.text('Reduced Motion Profile'),
          matching: find.byType(FadeTransition),
        ),
        findsOneWidget,
      );
      expect(
        find.ancestor(
          of: find.text('Reduced Motion Profile'),
          matching: find.byType(OverflowBox),
        ),
        findsNothing,
      );
      await tester.pumpAndSettle();
      expect(find.text('Reduced Motion Profile'), findsOneWidget);
    });
  });
}
