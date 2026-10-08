import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:se_nav_ar/developer/localization_experiment/gps_localization_screen.dart';

import 'package:se_nav_ar/core/constants/app_colors.dart';
import 'package:se_nav_ar/features/settings/data/settings_preferences.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() {
    return _SettingsScreenState();
  }
}

class _SettingsScreenState extends State<SettingsScreen> {
  bool _isLoading = true;

  bool _vibrationEnabled = true;
  bool _soundEnabled = true;
  bool _safetyReminderEnabled = true;

  @override
  void initState() {
    super.initState();
    _loadSettings();
  }

  Future<void> _loadSettings() async {
    final vibration = await SettingsPreferences.getVibrationEnabled();

    final sound = await SettingsPreferences.getSoundEnabled();

    final safetyReminder = await SettingsPreferences.getSafetyReminderEnabled();

    if (!mounted) {
      return;
    }

    setState(() {
      _vibrationEnabled = vibration;
      _soundEnabled = sound;
      _safetyReminderEnabled = safetyReminder;
      _isLoading = false;
    });
  }

  Future<void> _updateVibration(bool value) async {
    setState(() {
      _vibrationEnabled = value;
    });

    await SettingsPreferences.setVibrationEnabled(value);
  }

  Future<void> _updateSound(bool value) async {
    setState(() {
      _soundEnabled = value;
    });

    await SettingsPreferences.setSoundEnabled(value);
  }

  Future<void> _updateSafetyReminder(bool value) async {
    setState(() {
      _safetyReminderEnabled = value;
    });

    await SettingsPreferences.setSafetyReminderEnabled(value);
  }

  Future<void> _resetSettings() async {
    final shouldReset = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          backgroundColor: AppColors.card,
          surfaceTintColor: Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(22),
            side: const BorderSide(color: AppColors.line),
          ),
          title: const Text(
            'Reset settings?',
            style: TextStyle(
              color: AppColors.text,
              fontWeight: FontWeight.w800,
            ),
          ),
          content: const Text(
            'Navigation preferences will return to their default values.',
            style: TextStyle(color: AppColors.muted, height: 1.5),
          ),
          actions: [
            TextButton(
              onPressed: () {
                Navigator.of(dialogContext).pop(false);
              },
              style: TextButton.styleFrom(foregroundColor: AppColors.cyan),
              child: const Text('Cancel'),
            ),
            TextButton(
              onPressed: () {
                Navigator.of(dialogContext).pop(true);
              },
              style: TextButton.styleFrom(foregroundColor: AppColors.danger),
              child: const Text('Reset'),
            ),
          ],
        );
      },
    );

    if (shouldReset != true) {
      return;
    }

    await SettingsPreferences.reset();

    if (!mounted) {
      return;
    }

    setState(() {
      _vibrationEnabled = true;
      _soundEnabled = true;
      _safetyReminderEnabled = true;
    });

    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('Settings have been reset.')));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,

      appBar: AppBar(
        backgroundColor: AppColors.background,
        foregroundColor: AppColors.text,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        leading: IconButton(
          onPressed: () {
            context.pop();
          },
          icon: const Icon(Icons.arrow_back_rounded),
        ),
        title: const Text(
          'Settings',
          style: TextStyle(
            color: AppColors.text,
            fontSize: 22,
            fontWeight: FontWeight.w800,
          ),
        ),
      ),

      body: _isLoading
          ? const Center(
              child: CircularProgressIndicator(color: AppColors.cyan),
            )
          : ListView(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
              children: [
                if (const bool.fromEnvironment('SE_NAV_GPS_EXPERIMENT'))
                  ListTile(
                    leading: const Icon(Icons.location_searching),
                    title: const Text('GPS Localization Test'),
                    subtitle: const Text('Developer experiment'),
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => const GpsLocalizationScreen(),
                      ),
                    ),
                  ),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(18),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(20),
                    gradient: const LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [Color(0xFF102A43), Color(0xFF0D1B2A)],
                    ),
                    border: Border.all(
                      color: AppColors.cyan.withValues(alpha: 0.14),
                    ),
                  ),
                  child: const Row(
                    children: [
                      Icon(Icons.tune_rounded, color: AppColors.cyan, size: 26),
                      SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          'Customize navigation feedback and app preferences.',
                          style: TextStyle(
                            color: AppColors.muted,
                            fontSize: 13,
                            height: 1.5,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),

                const SizedBox(height: 28),

                const _SectionTitle(title: 'Navigation'),

                const SizedBox(height: 12),

                _SettingsCard(
                  children: [
                    _SwitchSettingItem(
                      icon: Icons.vibration_rounded,
                      title: 'Vibration Feedback',
                      subtitle: 'Vibrate for important navigation instructions',
                      value: _vibrationEnabled,
                      onChanged: _updateVibration,
                    ),

                    const _SettingsDivider(),

                    _SwitchSettingItem(
                      icon: Icons.volume_up_outlined,
                      title: 'Sound Guidance',
                      subtitle: 'Allow sound guidance during navigation',
                      value: _soundEnabled,
                      onChanged: _updateSound,
                    ),

                    const _SettingsDivider(),

                    _SwitchSettingItem(
                      icon: Icons.health_and_safety_outlined,
                      title: 'Safety Reminder',
                      subtitle:
                          'Show walking safety reminders during navigation',
                      value: _safetyReminderEnabled,
                      onChanged: _updateSafetyReminder,
                    ),
                  ],
                ),

                const SizedBox(height: 28),

                const _SectionTitle(title: 'Application'),

                const SizedBox(height: 12),

                const _SettingsCard(
                  children: [
                    _StaticSettingItem(
                      icon: Icons.language_rounded,
                      title: 'Language',
                      value: 'English',
                    ),
                  ],
                ),

                const SizedBox(height: 28),

                const _SectionTitle(title: 'Preferences'),

                const SizedBox(height: 12),

                _SettingsCard(
                  children: [
                    _ActionSettingItem(
                      icon: Icons.restart_alt_rounded,
                      title: 'Reset Settings',
                      subtitle: 'Restore default preferences',
                      onTap: _resetSettings,
                    ),
                  ],
                ),

                const SizedBox(height: 28),

                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: AppColors.cyan.withValues(alpha: 0.06),
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(
                      color: AppColors.cyan.withValues(alpha: 0.16),
                    ),
                  ),
                  child: const Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(Icons.info_outline_rounded, color: AppColors.cyan),

                      SizedBox(width: 12),

                      Expanded(
                        child: Text(
                          'These preferences are stored locally on this device. Navigation feedback will be connected to the real AR module later.',
                          style: TextStyle(
                            color: AppColors.muted,
                            fontSize: 12,
                            height: 1.5,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  final String title;

  const _SectionTitle({required this.title});

  @override
  Widget build(BuildContext context) {
    return Text(
      title,
      style: const TextStyle(
        color: AppColors.text,
        fontSize: 17,
        fontWeight: FontWeight.w800,
      ),
    );
  }
}

class _SettingsCard extends StatelessWidget {
  final List<Widget> children;

  const _SettingsCard({required this.children});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: AppColors.line),
      ),
      child: Column(children: children),
    );
  }
}

class _SwitchSettingItem extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  const _SwitchSettingItem({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 10, 14),
      child: Row(
        children: [
          _SettingIcon(icon: icon),

          const SizedBox(width: 14),

          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    color: AppColors.text,
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                  ),
                ),

                const SizedBox(height: 4),

                Text(
                  subtitle,
                  style: const TextStyle(
                    color: AppColors.muted,
                    fontSize: 12,
                    height: 1.35,
                  ),
                ),
              ],
            ),
          ),

          const SizedBox(width: 8),

          Switch(
            value: value,
            onChanged: onChanged,
            activeThumbColor: AppColors.cyan,
            activeTrackColor: AppColors.primary.withValues(alpha: 0.55),
            inactiveThumbColor: AppColors.muted,
            inactiveTrackColor: AppColors.surfaceSoft,
            trackOutlineColor: WidgetStateProperty.all(AppColors.line),
          ),
        ],
      ),
    );
  }
}

class _StaticSettingItem extends StatelessWidget {
  final IconData icon;
  final String title;
  final String value;

  const _StaticSettingItem({
    required this.icon,
    required this.title,
    required this.value,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Row(
        children: [
          _SettingIcon(icon: icon),

          const SizedBox(width: 14),

          Expanded(
            child: Text(
              title,
              style: const TextStyle(
                color: AppColors.text,
                fontSize: 15,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),

          Text(
            value,
            style: const TextStyle(
              color: AppColors.cyan,
              fontSize: 13,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}

class _ActionSettingItem extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  const _ActionSettingItem({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(20),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            _SettingIcon(icon: icon),

            const SizedBox(width: 14),

            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                      color: AppColors.text,
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                    ),
                  ),

                  const SizedBox(height: 4),

                  Text(
                    subtitle,
                    style: const TextStyle(
                      color: AppColors.muted,
                      fontSize: 12,
                    ),
                  ),
                ],
              ),
            ),

            const Icon(Icons.chevron_right_rounded, color: AppColors.muted),
          ],
        ),
      ),
    );
  }
}

class _SettingIcon extends StatelessWidget {
  final IconData icon;

  const _SettingIcon({required this.icon});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 44,
      height: 44,
      decoration: BoxDecoration(
        color: AppColors.cyan.withValues(alpha: 0.09),
        borderRadius: BorderRadius.circular(13),
        border: Border.all(color: AppColors.cyan.withValues(alpha: 0.12)),
      ),
      child: Icon(icon, color: AppColors.cyan, size: 22),
    );
  }
}

class _SettingsDivider extends StatelessWidget {
  const _SettingsDivider();

  @override
  Widget build(BuildContext context) {
    return const Padding(
      padding: EdgeInsets.symmetric(horizontal: 16),
      child: Divider(height: 1, color: AppColors.line),
    );
  }
}
