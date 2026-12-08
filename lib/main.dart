import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:just_audio_media_kit/just_audio_media_kit.dart';
import 'package:media_kit/media_kit.dart';

import 'app.dart';
import 'screens/capture_guard_screen.dart';
import 'services/capture_guard.dart';
import 'services/push_notification_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Refuse to start (no API calls, no player) while a traffic-capture app
  // such as HttpCanary or Reqable is installed and enabled.
  final captureApps = await CaptureGuard.findCaptureApps();
  if (captureApps.isNotEmpty) {
    runApp(CaptureGuardScreen(
      initialApps: captureApps,
      onAllowed: _startWasha,
    ));
    return;
  }
  await _startWasha();
}

Future<void> _startWasha() async {
  // just_audio has no built-in Linux/Windows backend — media_kit bridges it.
  // Android and iOS use just_audio's own players, so media_kit's native
  // libraries are neither bundled nor needed there.
  if (!kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.linux ||
          defaultTargetPlatform == TargetPlatform.windows)) {
    MediaKit.ensureInitialized();
    JustAudioMediaKit.ensureInitialized();
  }
  runApp(const WashaApp());
  unawaited(_initializePushNotifications());
}

/// FCM + Supasoka shared topics — must not block first frame.
Future<void> _initializePushNotifications() async {
  try {
    await PushNotificationService.initialize();
  } catch (e, st) {
    if (kDebugMode) debugPrint('Washa FCM init failed: $e\n$st');
  }
}
