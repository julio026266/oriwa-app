import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/services.dart';
import 'package:vibration/vibration.dart';

/// New-request alert: an engine-start sound plus a vibration pattern.
class OfferAlert {
  final _player = AudioPlayer();

  Future<void> ring() async {
    try {
      await _player.stop();
      await _player.play(AssetSource('sounds/engine_start.wav'), volume: 1.0);
    } catch (_) {
      SystemSound.play(SystemSoundType.alert);
    }
    try {
      if (await Vibration.hasVibrator() == true) {
        await Vibration.vibrate(pattern: [0, 450, 200, 450, 200, 900]);
      } else {
        await HapticFeedback.heavyImpact();
      }
    } catch (_) {
      await HapticFeedback.heavyImpact();
    }
  }

  void dispose() => _player.dispose();
}
