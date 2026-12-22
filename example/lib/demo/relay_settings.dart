import 'package:fitbit_air/fitbit_air.dart';

enum VibrationPreset {
  single('single', 'One pulse', 'At your Air’s current strength'),
  // The Air only pulses when its strength changes, so it keeps this one.
  low('low', 'One pulse · Low', 'Your Air stays on low afterwards'),
  high('high', 'One pulse · High', 'Your Air stays on high afterwards'),
  doublePulse('double', 'Two pulses', 'At your Air’s current strength'),
  triple('triple', 'Three pulses', 'At your Air’s current strength'),
  quadruple('quadruple', 'Four pulses', 'At your Air’s current strength'),
  mute('mute', 'Silent', 'No vibration');

  const VibrationPreset(this.id, this.label, this.description);
  final String id;
  final String label;
  final String description;
  int get pulses => switch (this) {
    mute => 0,
    doublePulse => 2,
    triple => 3,
    quadruple => 4,
    _ => 1,
  };
  HapticIntensity? get intensity => switch (this) {
    low => HapticIntensity.low,
    high => HapticIntensity.high,
    _ => null,
  };
  static VibrationPreset parse(Object? value) =>
      values.firstWhere((item) => item.id == value, orElse: () => single);
}

class AppNotificationRule {
  const AppNotificationRule({
    required this.enabled,
    this.preset,
    this.repeatSeconds = 0,
  });
  final int repeatSeconds;
  final bool enabled;
  final VibrationPreset? preset;
}

/// Names for common chat apps, used until the phone's app list has loaded. Chat
/// rules also work for apps not listed here.
const knownChatApps = {
  'com.whatsapp': 'WhatsApp',
  'com.whatsapp.w4b': 'WhatsApp Business',
  'org.thoughtcrime.securesms': 'Signal',
  'org.telegram.messenger': 'Telegram',
  'org.telegram.messenger.web': 'Telegram',
  'com.facebook.orca': 'Messenger',
  'com.google.android.apps.messaging': 'Messages',
  'com.google.android.apps.dynamite': 'Google Chat',
  'com.Slack': 'Slack',
  'com.discord': 'Discord',
  'com.microsoft.teams': 'Teams',
  'ch.threema.app': 'Threema',
  'com.viber.voip': 'Viber',
  'im.vector.app': 'Element',
  'com.instagram.android': 'Instagram',
  'jp.naver.line.android': 'LINE',
  'com.tencent.mm': 'WeChat',
  'com.samsung.android.messaging': 'Samsung Messages',
};

/// A chat saved on this phone, in any chat app. [preset] null uses the app vibration.
class SavedChat {
  const SavedChat({
    required this.id,
    required this.label,
    required this.packageName,
    this.nameMatch = false,
    this.preset,
  });
  final String id;
  final String label;
  final String packageName;

  /// Matched by exact chat name because the app gave no conversation ID.
  final bool nameMatch;
  final VibrationPreset? preset;

  factory SavedChat.fromMap(Map map) => SavedChat(
    id: map['id'] as String,
    label: map['label'] as String? ?? 'Chat',
    packageName: map['packageName'] as String? ?? 'com.whatsapp',
    nameMatch: map['kind'] == 'name',
    preset: map['preset'] == null ? null : VibrationPreset.parse(map['preset']),
  );
}

/// A person picked from the phone's contacts whose calls may ring the Air.
class PickedCaller {
  const PickedCaller({
    required this.id,
    required this.label,
    this.numberCount = 0,
    this.hint,
  });
  final String id;
  final String label;

  /// How many of the contact's numbers were picked.
  final int numberCount;

  /// The last digits of a number, to tell two callers of the same name apart.
  final String? hint;

  factory PickedCaller.fromMap(Map map) => PickedCaller(
    id: map['id'] as String,
    label: map['label'] as String? ?? 'Caller',
    numberCount: map['numberCount'] as int? ?? 0,
    hint: map['hint'] as String?,
  );
}

/// Messages containing any of [words] get [preset]; [VibrationPreset.mute] silences them.
class KeywordRule {
  const KeywordRule({required this.words, required this.preset});
  final List<String> words;
  final VibrationPreset preset;

  /// Limits enforced by the phone as well.
  static const maxRules = 20, maxWords = 20, maxWordLength = 40;

  factory KeywordRule.fromMap(Map map) => KeywordRule(
    words: [for (final word in map['words'] as List? ?? const []) '$word'],
    preset: VibrationPreset.parse(map['preset']),
  );
  Map<String, Object?> toMap() => {'words': words, 'preset': preset.id};
}

/// A named set of rules, such as "Only family". Names stay on this phone.
class RelayMode {
  const RelayMode({
    required this.id,
    required this.name,
    this.icon = 'home',
    this.selectedApps = const {},
    this.calls = false,
    this.appCalls = true,
    this.onlySavedApps = const {},
    this.savedChats = 0,
    this.onlyCallers = false,
    this.callers = 0,
  });
  final String id;
  final String name;

  /// What this mode lets buzz, for its summary.
  final Set<String> selectedApps;
  final bool calls;
  final bool appCalls;

  /// Selected apps where only saved chats buzz, and how many chats those are.
  final Set<String> onlySavedApps;
  final int savedChats;

  /// Only [callers] picked people ring.
  final bool onlyCallers;
  final int callers;

  /// One of [RelayModeLimits.icons]; anything else is drawn as `home`.
  final String icon;

  factory RelayMode.fromMap(Map map) => RelayMode(
    id: map['id'] as String,
    name: map['name'] as String? ?? 'Mode',
    icon: map['icon'] as String? ?? 'home',
    selectedApps: {
      for (final pkg in map['selectedApps'] as List? ?? const []) '$pkg',
    },
    calls: map['calls'] == true,
    appCalls: map['appCalls'] != false,
    onlySavedApps: {
      for (final pkg in map['onlySavedApps'] as List? ?? const []) '$pkg',
    },
    savedChats: map['savedChats'] as int? ?? 0,
    onlyCallers: map['onlyCallers'] == true,
    callers: map['callers'] as int? ?? 0,
  );
}

/// Limits enforced by the phone as well.
abstract final class RelayModeLimits {
  static const maxModes = 8, maxName = 32;
  static const icons = [
    'home',
    'work',
    'people',
    'person',
    'bedtime',
    'fitness',
    'car',
    'mail',
    'star',
    'focus',
  ];
}

class RelaySettings {
  const RelaySettings({
    this.modes = const [],
    this.activeModeId,
    this.defaultPreset = VibrationPreset.single,
    this.apps = const {},
    this.chats = const [],
    this.onlySavedChats = const {},
    this.pauseUntil = 0,
    this.quietEnabled = false,
    this.onlyWhileAsleep = false,
    this.startMinute = 1320,
    this.endMinute = 420,
    this.silenceReason,
    this.callAlertsSupported = false,
    this.callAlertsEnabled = false,
    this.callAppCalls = true,
    this.callPreset = VibrationPreset.single,
    this.callRing = true,
    this.callOnlyCallers = false,
    this.callers = const [],
    this.callUrgentCallers = false,
    this.callRepeatCallers = false,
    this.toneEnabled = false,
    this.toneUrgent,
    this.toneNegative,
    this.toneNeutral,
    this.keywordRules = const [],
  });

  /// Every mode in the user's order; empty before the phone answers.
  final List<RelayMode> modes;

  /// The mode whose rules these settings are. Quiet hours belong to every mode.
  final String? activeModeId;
  RelayMode? get activeMode =>
      modes.where((mode) => mode.id == activeModeId).firstOrNull;

  final VibrationPreset defaultPreset;
  final Map<String, AppNotificationRule> apps;
  final List<SavedChat> chats;

  /// Apps where only saved chats buzz.
  final Set<String> onlySavedChats;
  final int pauseUntil;
  final bool quietEnabled;
  final bool onlyWhileAsleep;
  final int startMinute;
  final int endMinute;
  final String? silenceReason;

  final bool callAlertsSupported;
  final bool callAlertsEnabled;

  /// Calls from calling apps (WhatsApp, Signal, Telegram, …), even when
  /// regular messages from those apps are muted.
  final bool callAppCalls;
  final VibrationPreset callPreset;

  /// Ring until the call stops ringing (default); otherwise [callPreset] once.
  final bool callRing;

  /// Only [callers] ring; everyone else's calls stay quiet.
  final bool callOnlyCallers;
  final List<PickedCaller> callers;

  /// During quiet hours and pauses, [callers] still ring.
  final bool callUrgentCallers;

  /// During quiet hours and pauses, someone calling again within 15 minutes rings.
  final bool callRepeatCallers;

  /// Message tone presets; null keeps the app or chat vibration.
  final bool toneEnabled;
  final VibrationPreset? toneUrgent;
  final VibrationPreset? toneNegative;
  final VibrationPreset? toneNeutral;

  /// Checked in order before message tone; the first match decides.
  final List<KeywordRule> keywordRules;

  /// Whether message text is checked on the phone at all.
  bool get readsMessageText => toneEnabled || keywordRules.isNotEmpty;

  factory RelaySettings.fromMap(Map map) {
    final appMap = map['apps'] as Map? ?? {};
    VibrationPreset? optional(Object? value) =>
        value == null ? null : VibrationPreset.parse(value);
    return RelaySettings(
      modes: [
        for (final mode in map['modes'] as List? ?? const [])
          RelayMode.fromMap(mode as Map),
      ],
      activeModeId: map['activeMode'] as String?,
      defaultPreset: VibrationPreset.parse(map['defaultPreset']),
      apps: appMap.map((key, value) {
        final rule = value as Map;
        return MapEntry(
          key as String,
          AppNotificationRule(
            enabled: rule['enabled'] == true,
            repeatSeconds: rule['repeatSeconds'] as int? ?? 0,
            preset: rule['preset'] == null
                ? null
                : VibrationPreset.parse(rule['preset']),
          ),
        );
      }),
      chats: [
        for (final chat in map['chats'] as List? ?? const [])
          SavedChat.fromMap(chat as Map),
      ],
      onlySavedChats: {
        for (final pkg in map['onlySavedChats'] as List? ?? const []) '$pkg',
      },
      pauseUntil: map['pauseUntil'] as int? ?? 0,
      quietEnabled: map['quietEnabled'] == true,
      onlyWhileAsleep: map['onlyWhileAsleep'] == true,
      startMinute: map['startMinute'] as int? ?? 1320,
      endMinute: map['endMinute'] as int? ?? 420,
      silenceReason: map['silenceReason'] as String?,
      callAlertsSupported: map['callAlertsSupported'] == true,
      callAlertsEnabled: map['callAlertsEnabled'] == true,
      callAppCalls: map['callAppCalls'] != false,
      callPreset: optional(map['callPreset']) ?? VibrationPreset.single,
      callRing: map['callRing'] != false,
      callOnlyCallers: map['callOnlyCallers'] == true,
      callers: [
        for (final caller in map['callers'] as List? ?? const [])
          PickedCaller.fromMap(caller as Map),
      ],
      callUrgentCallers: map['callUrgentCallers'] == true,
      callRepeatCallers: map['callRepeatCallers'] == true,
      toneEnabled: map['toneEnabled'] == true,
      toneUrgent: optional(map['toneUrgent']),
      toneNegative: optional(map['toneNegative']),
      toneNeutral: optional(map['toneNeutral']),
      keywordRules: [
        for (final rule in map['keywordRules'] as List? ?? const [])
          KeywordRule.fromMap(rule as Map),
      ],
    );
  }
}
