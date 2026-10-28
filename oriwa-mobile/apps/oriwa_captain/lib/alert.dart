import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/services.dart';

/// New-request alert: an engine-start sound plus a buzz pattern.
class OfferAlert {
  final _player = AudioPlayer();

  Future<void> ring() async {
    try {
      await _player.stop();
      await _player.play(AssetSource('sounds/engine_start.wav'), volume: 1.0);
    } catch (_) {
      SystemSound.play(SystemSoundType.alert);
    }
    // Buzz-buzz-buzz: long-press vibrations spaced out so they are felt in a pocket.
    for (var i = 0; i < 4; i++) {
      try { await HapticFeedback.vibrate(); } catch (_) {}
      await Future<void>.delayed(const Duration(milliseconds: 350));
    }
  }

  void dispose() => _player.dispose();
}
