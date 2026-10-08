import 'package:flutter/foundation.dart';
import 'package:flutter_tts/flutter_tts.dart';

abstract interface class DriveTtsEngine {
  Future<bool> initialize();
  Future<void> speak(String text);
  Future<void> stop();
}

/// Android device speech only. Never select a voice that requires a network.
class FlutterDriveTtsEngine implements DriveTtsEngine {
  FlutterDriveTtsEngine({FlutterTts? tts}) : _tts = tts ?? FlutterTts();

  final FlutterTts _tts;
  Future<bool>? _initialization;
  bool _available = false;
  bool _configured = false;

  @override
  Future<bool> initialize() => _initialization ??= _initialize();

  Future<bool> _initialize() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return false;
    try {
      _available = await _configure().timeout(const Duration(seconds: 5));
      _configured = _available;
    } catch (_) {
      _available = false;
    }
    return _available;
  }

  Future<bool> _configure() async {
    final voices = await _tts.getVoices;
    if (voices is! List) return false;
    for (final voice in voices) {
      if (voice is! Map) continue;
      final locale = voice['locale'];
      final name = voice['name'];
      final network = voice['network_required'];
      // flutter_tts Android returns "0" / "1", not Dart booleans.
      final offline = network == '0' || network == 0 || network == false;
      if (locale is! String ||
          name is! String ||
          locale.replaceAll('_', '-').toLowerCase() != 'th-th' ||
          !offline ||
          voice['features'].toString().contains('notInstalled')) {
        continue;
      }
      if (await _tts.isLanguageInstalled(locale) != true) continue;
      if (await _tts.setLanguage(locale) != 1) return false;
      if (await _tts.setVoice({'name': name, 'locale': locale}) != 1) {
        return false;
      }
      await _tts.awaitSpeakCompletion(
        false,
      ); // Do not block cancellation on playback.
      await _tts.setQueueMode(
        0,
      ); // Latest instruction replaces the native queue.
      await _tts.setSpeechRate(.5);
      return true;
    }
    return false;
  }

  @override
  Future<void> speak(String text) async {
    if (!_available) return;
    try {
      final result = await _tts
          .speak(text, focus: true)
          .timeout(const Duration(seconds: 2));
      if (result != 1) _available = false;
    } catch (_) {
      _available = false;
    }
  }

  @override
  Future<void> stop() async {
    if (!_configured) return;
    try {
      await _tts.stop().timeout(const Duration(seconds: 2));
    } catch (_) {
      _available = false;
    }
  }
}
