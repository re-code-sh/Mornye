import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mornye/services/home_extension_requests.dart';
import 'package:mornye/services/platform_bridge.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('cooldown', () {
    test('a failure cools for the span, then asks again', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final failedAt = DateTime(2026, 12, 12, 1, 15);

      expect(homeExtensionCooling(prefs, 'topPicks:x', now: failedAt), isFalse);
      await recordHomeExtensionFailure(prefs, 'topPicks:x', now: failedAt);
      expect(homeExtensionCooling(prefs, 'topPicks:x', now: failedAt), isTrue);
      expect(
        homeExtensionCooling(
          prefs,
          'topPicks:x',
          now: failedAt.add(homeExtensionCooldown),
        ),
        isFalse,
      );
      // Another extension is not cooled by this one's failure.
      expect(
        homeExtensionCooling(prefs, 'recommendations:y', now: failedAt),
        isFalse,
      );

      await clearHomeExtensionFailure(prefs, 'topPicks:x');
      expect(homeExtensionCooling(prefs, 'topPicks:x', now: failedAt), isFalse);
    });
  });

  group('deadline', () {
    const channel = MethodChannel('com.zarz.mornye/backend');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    late List<MethodCall> calls;

    setUp(() {
      calls = [];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        if (call.method == 'cancelExtensionRequest') return null;
        // An unreachable extension: the answer never comes.
        return Completer<String>().future;
      });
    });
    tearDown(() => messenger.setMockMethodCallHandler(channel, null));

    test('related tracks past the deadline are cancelled', () async {
      await expectLater(
        PlatformBridge.getExtensionRelatedTracks('example.related', const [
          {'name': 'Seed'},
        ], deadline: const Duration(milliseconds: 50)),
        throwsA(isA<TimeoutException>()),
      );
      final asked = calls.firstWhere(
        (call) => call.method == 'getExtensionRelatedTracks',
      );
      final cancelled = calls.firstWhere(
        (call) => call.method == 'cancelExtensionRequest',
      );
      expect(
        (cancelled.arguments as Map)['request_id'],
        (asked.arguments as Map)['request_id'],
      );
    });

    test('a home feed past the deadline reads as a failure', () async {
      final result = await PlatformBridge.getExtensionHomeFeed(
        'example.feed',
        deadline: const Duration(milliseconds: 50),
      );
      expect(result, isNull);
      expect(
        calls.map((call) => call.method),
        contains('cancelExtensionRequest'),
      );
    });

    test('metadata search carries its deadline to the native side', () async {
      await expectLater(
        PlatformBridge.searchTracksWithMetadataProvider(
          'example.search',
          'query',
          deadline: const Duration(milliseconds: 50),
        ),
        throwsA(isA<TimeoutException>()),
      );
      final asked = calls.single;
      expect((asked.arguments as Map)['timeout_ms'], 50);
    });

    test('an answer inside the deadline is kept', () async {
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return jsonEncode([
          {'id': 'one', 'name': 'One'},
        ]);
      });
      final results = await PlatformBridge.getExtensionRelatedTracks(
        'example.related',
        const [
          {'name': 'Seed'},
        ],
        deadline: const Duration(seconds: 5),
      );
      expect(results.single['name'], 'One');
      expect(
        calls.map((call) => call.method),
        isNot(contains('cancelExtensionRequest')),
      );
    });
  });
}
