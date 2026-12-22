import 'package:flutter/material.dart';

import 'game.dart';

class AppSettings {
  AppSettings({
    this.crewName = 'Nong9 Live',
    this.metric = true,
    this.sfx = true,
    this.announcer = true,
    this.askAssist = true,
    this.askRebound = true,
    this.keepScreenOn = true,
    this.themeMode = ThemeMode.system,
    GameRules? defaultRules,
    this.lastLocation,
    this.minGamesForLeaders = 3,
    this.trackExtras = false,
  }) : defaultRules = defaultRules ?? GameRules(targetScore: 21);

  String crewName;

  /// cm/kg when true, ft-in/lb when false.
  bool metric;

  /// Sound effects while scoring (whistle on fouls, swish on buckets...).
  bool sfx;

  /// Text-to-speech announcer for big plays ("Mike for three!").
  bool announcer;

  /// After a made shot, ask who assisted.
  bool askAssist;

  /// After a missed shot, ask who got the rebound.
  bool askRebound;
  bool keepScreenOn;
  ThemeMode themeMode;
  GameRules defaultRules;
  String? lastLocation;
  int minGamesForLeaders;

  /// Whether the crew tracks rebounds, steals and blocks. Off: they're hidden everywhere and don't count towards
  /// MVPs; anything already recorded is kept and comes back when it's turned on.
  bool trackExtras;

  /// Whether the scorer asks who got the rebound after a miss.
  bool get asksRebound => trackExtras && askRebound;

  /// Settings the whole crew shares (synced to the cloud).
  Map<String, dynamic> crewJson() => {
        'crewName': crewName,
        'defaultRules': defaultRules.toJson(),
        'lastLocation': lastLocation,
        'minGamesForLeaders': minGamesForLeaders,
        'trackExtras': trackExtras,
      };

  void applyCrewJson(Map<String, dynamic> j) {
    if (j['crewName'] is String) crewName = j['crewName'] as String;
    if (j['defaultRules'] is Map) {
      defaultRules = GameRules.fromJson((j['defaultRules'] as Map).cast<String, dynamic>());
    }
    if (j.containsKey('lastLocation')) lastLocation = j['lastLocation'] as String?;
    if (j['minGamesForLeaders'] is num) minGamesForLeaders = (j['minGamesForLeaders'] as num).toInt();
    if (j['trackExtras'] is bool) trackExtras = j['trackExtras'] as bool;
  }

  /// Preferences that belong to this phone only (sounds, units, theme...).
  Map<String, dynamic> deviceJson() {
    final crew = crewJson().keys.toSet();
    return {
      for (final e in toJson().entries)
        if (!crew.contains(e.key)) e.key: e.value,
    };
  }

  void applyDeviceJson(Map<String, dynamic> j) {
    final d = AppSettings.fromJson(j);
    metric = d.metric;
    sfx = d.sfx;
    announcer = d.announcer;
    askAssist = d.askAssist;
    askRebound = d.askRebound;
    keepScreenOn = d.keepScreenOn;
    themeMode = d.themeMode;
  }

  Map<String, dynamic> toJson() => {
        'crewName': crewName,
        'metric': metric,
        'sfx': sfx,
        'announcer': announcer,
        'askAssist': askAssist,
        'askRebound': askRebound,
        'keepScreenOn': keepScreenOn,
        'themeMode': themeMode.name,
        'defaultRules': defaultRules.toJson(),
        'lastLocation': lastLocation,
        'minGamesForLeaders': minGamesForLeaders,
        'trackExtras': trackExtras,
      };

  factory AppSettings.fromJson(Map<String, dynamic> j) => AppSettings(
        crewName: j['crewName'] as String? ?? 'Nong9 Live',
        metric: j['metric'] as bool? ?? true,
        sfx: j['sfx'] as bool? ?? true,
        announcer: j['announcer'] as bool? ?? true,
        askAssist: j['askAssist'] as bool? ?? true,
        askRebound: j['askRebound'] as bool? ?? true,
        keepScreenOn: j['keepScreenOn'] as bool? ?? true,
        themeMode: ThemeMode.values.where((m) => m.name == j['themeMode']).firstOrNull ?? ThemeMode.system,
        defaultRules: j['defaultRules'] is Map
            ? GameRules.fromJson((j['defaultRules'] as Map).cast<String, dynamic>())
            : null,
        lastLocation: j['lastLocation'] as String?,
        minGamesForLeaders: (j['minGamesForLeaders'] as num?)?.toInt() ?? 3,
        trackExtras: j['trackExtras'] as bool? ?? false,
      );
}
