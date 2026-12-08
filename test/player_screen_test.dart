import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:washa/models/channel.dart';
import 'package:washa/screens/player_screen.dart';

void main() {
  testWidgets('opens the fullscreen shell while secure playback resolves', (
    WidgetTester tester,
  ) async {
    final resolver = Completer<Channel?>();
    final fullscreenChanges = <bool>[];
    var resolverStarted = false;
    const channel = Channel(
      id: 1,
      name: 'Test channel',
      premium: false,
      imageUrl: '',
      live: true,
      category: 'Test',
      streamAvailable: true,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: PlayerScreen(
          channel: channel,
          channels: const [channel],
          onBack: () {},
          resolveStream: (_) {
            resolverStarted = true;
            return resolver.future;
          },
          onFullscreenChanged: fullscreenChanges.add,
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1));

    expect(resolverStarted, isTrue);
    expect(fullscreenChanges, contains(true));

    resolver.complete(null);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1));
  });

  testWidgets('leaves the player when the server denies access', (
    WidgetTester tester,
  ) async {
    var left = false;
    const channel = Channel(
      id: 2,
      name: 'Premium channel',
      premium: true,
      imageUrl: '',
      live: true,
      category: 'Test',
      streamAvailable: true,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: PlayerScreen(
          channel: channel,
          channels: const [channel],
          onBack: () => left = true,
          resolveStream: (_) async => null,
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1));

    expect(left, isTrue);
  });
}
