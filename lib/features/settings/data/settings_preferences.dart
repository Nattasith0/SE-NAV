import 'package:shared_preferences/shared_preferences.dart';

class SettingsPreferences {
  SettingsPreferences._();

  static const String _vibrationKey =
      'navigation_vibration_enabled';

  static const String _soundKey =
      'navigation_sound_enabled';

  static const String _safetyReminderKey =
      'navigation_safety_reminder_enabled';

  static Future<bool> getVibrationEnabled() async {
    final preferences =
    await SharedPreferences.getInstance();

    return preferences.getBool(_vibrationKey) ?? true;
  }

  static Future<void> setVibrationEnabled(
      bool value,
      ) async {
    final preferences =
    await SharedPreferences.getInstance();

    await preferences.setBool(
      _vibrationKey,
      value,
    );
  }

  static Future<bool> getSoundEnabled() async {
    final preferences =
    await SharedPreferences.getInstance();

    return preferences.getBool(_soundKey) ?? true;
  }

  static Future<void> setSoundEnabled(
      bool value,
      ) async {
    final preferences =
    await SharedPreferences.getInstance();

    await preferences.setBool(
      _soundKey,
      value,
    );
  }

  static Future<bool>
  getSafetyReminderEnabled() async {
    final preferences =
    await SharedPreferences.getInstance();

    return preferences.getBool(
      _safetyReminderKey,
    ) ??
        true;
  }

  static Future<void> setSafetyReminderEnabled(
      bool value,
      ) async {
    final preferences =
    await SharedPreferences.getInstance();

    await preferences.setBool(
      _safetyReminderKey,
      value,
    );
  }

  static Future<void> reset() async {
    final preferences =
    await SharedPreferences.getInstance();

    await preferences.remove(_vibrationKey);
    await preferences.remove(_soundKey);
    await preferences.remove(
      _safetyReminderKey,
    );
  }
}