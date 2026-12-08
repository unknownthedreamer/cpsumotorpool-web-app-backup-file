// ignore_for_file: avoid_web_libraries_in_flutter, deprecated_member_use

import 'dart:async';
import 'dart:html' as html;

import 'notification_audio_player.dart';

NotificationAudioPlayer createNotificationAudioPlayer() =>
    _WebNotificationAudioPlayer();

class _WebNotificationAudioPlayer implements NotificationAudioPlayer {
  final _audio = html.AudioElement(
    Uri.parse(
      html.document.baseUri ?? Uri.base.toString(),
    ).resolve('assets/assets/audio/mixkit-elevator-tone-2863.wav').toString(),
  )..preload = 'auto';

  Future<void>? _priming;
  bool _playing = false;
  StreamSubscription<html.MouseEvent>? _clicks;

  _WebNotificationAudioPlayer() {
    _clicks = html.document.onClick.listen((_) {
      if (!_playing && _priming == null) {
        _priming = _enablePlayback().whenComplete(() => _priming = null);
      }
    });
  }

  Future<void> _enablePlayback() async {
    try {
      _audio.volume = 0;
      await _audio.play();
      _audio.pause();
      _audio.currentTime = 0;
      await _clicks?.cancel();
    } catch (_) {
      // Retry on the next user gesture if the browser blocked playback.
    }
  }

  @override
  Future<void> play(NotificationSound sound, double volume) async {
    final priming = _priming;
    if (priming != null) await priming;
    _playing = true;

    try {
      _audio.volume = volume.clamp(0, 1).toDouble();
      if (_audio.currentTime != 0) _audio.currentTime = 0;
      await _audio.play();
      await _audio.onEnded.first.timeout(
        const Duration(seconds: 2),
        onTimeout: () => html.Event('timeout'),
      );
    } finally {
      _playing = false;
      _audio.pause();
    }
  }
}
