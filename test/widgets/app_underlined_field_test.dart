import 'dart:io';

import 'package:flash_ink/widgets/app_underlined_field.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('isRedundantInputHint', () {
    test('flags exact and near-duplicate label/hint pairs', () {
      expect(
        isRedundantInputHint(
          label: 'Email or Phone Number',
          hintText: 'Email or mobile number',
        ),
        isTrue,
      );
      expect(
        isRedundantInputHint(
          label: 'Email or Phone Number',
          hintText: 'Email or phone number',
        ),
        isTrue,
      );
      expect(
        isRedundantInputHint(
          label: 'Email Address',
          hintText: 'Email address',
        ),
        isTrue,
      );
      expect(
        isRedundantInputHint(
          label: 'Password',
          hintText: 'Password',
        ),
        isTrue,
      );
      expect(
        isRedundantInputHint(
          label: 'Enter Password',
          hintText: 'Enter your account password',
        ),
        isTrue,
      );
      expect(
        isRedundantInputHint(
          label: 'Recovery Email',
          hintText: 'Secondary or recovery email',
        ),
        isTrue,
      );
      expect(
        isRedundantInputHint(
          label: 'New Phone Number',
          hintText: 'New phone number (e.g. +1 555 019 2834)',
        ),
        isTrue,
      );
      expect(
        isRedundantInputHint(
          label: 'Username',
          hintText: '@username',
        ),
        isTrue,
      );
    });

    test('allows concrete format examples, prompts, and empty hints', () {
      expect(
        isRedundantInputHint(
          label: 'Email or Phone Number',
          hintText: 'you@example.com or (555) 000-0000',
        ),
        isFalse,
      );
      expect(
        isRedundantInputHint(
          label: 'Email Address',
          hintText: 'you@example.com',
        ),
        isFalse,
      );
      expect(
        isRedundantInputHint(
          label: 'Password',
          hintText: '••••••••',
        ),
        isFalse,
      );
      expect(
        isRedundantInputHint(
          label: 'Verification Code',
          hintText: '123456',
        ),
        isFalse,
      );
      expect(
        isRedundantInputHint(
          label: 'Username',
          hintText: '@yourhandle',
        ),
        isFalse,
      );
      expect(
        isRedundantInputHint(
          label: 'Bio',
          hintText: 'Tell clients about your style and experience...',
        ),
        isFalse,
      );
      expect(
        isRedundantInputHint(
          label: 'Email Address',
          hintText: null,
        ),
        isFalse,
      );
    });
  });

  group('AppUnderlinedTextField guardrail', () {
    testWidgets('throws AssertionError when hintText duplicates label', (
      WidgetTester tester,
    ) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: AppUnderlinedTextField(
              label: 'Email Address',
              hintText: 'Email address',
            ),
          ),
        ),
      );

      final dynamic exception = tester.takeException();
      expect(exception, isA<AssertionError>());
    });

    testWidgets('renders cleanly when hintText is a format example', (
      WidgetTester tester,
    ) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: AppUnderlinedTextField(
              label: 'Email Address',
              hintText: 'you@example.com',
            ),
          ),
        ),
      );

      expect(tester.takeException(), isNull);
      expect(find.text('Email Address'), findsOneWidget);
      expect(find.text('you@example.com'), findsOneWidget);
    });
  });

  group('Repository-wide input label/hint hygiene', () {
    test('no labeled input field in lib/ repeats its label in hintText', () {
      final libDir = Directory('lib');
      expect(libDir.existsSync(), isTrue);

      final violations = <String>[];
      final underlinedFieldPattern = RegExp(
        r"AppUnderlinedTextField\(([\s\S]*?)\);",
      );
      final labelArgPattern = RegExp(r"label:\s*'([^']+)'");
      final hintArgPattern = RegExp(r"hintText:\s*'([^']+)'");
      final externalLabelPattern = RegExp(
        r"AppFieldLabel\(\s*'([^']+)'\s*\)\s*,\s*(?:const\s+)?(?:SizedBox[^,]*,\s*)?Text(?:Form)?Field\(([\s\S]{0,900}?)\)",
      );

      for (final entity in libDir.listSync(recursive: true)) {
        if (entity is! File || !entity.path.endsWith('.dart')) continue;
        final content = entity.readAsStringSync();

        for (final match in underlinedFieldPattern.allMatches(content)) {
          final block = match.group(1) ?? '';
          final label = labelArgPattern.firstMatch(block)?.group(1);
          final hint = hintArgPattern.firstMatch(block)?.group(1);
          if (isRedundantInputHint(label: label, hintText: hint)) {
            violations.add('${entity.path}: label="$label" hintText="$hint"');
          }
        }

        for (final match in externalLabelPattern.allMatches(content)) {
          final label = match.group(1);
          final fieldBlock = match.group(2) ?? '';
          final hint = hintArgPattern.firstMatch(fieldBlock)?.group(1);
          if (isRedundantInputHint(label: label, hintText: hint)) {
            violations.add('${entity.path}: label="$label" hintText="$hint"');
          }
        }
      }

      expect(
        violations,
        isEmpty,
        reason:
            'Found labeled input fields whose hintText repeats the label:\n'
            '${violations.join('\n')}',
      );
    });
  });
}
