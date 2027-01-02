enum ChapterConnectionMode { disabled, devEmulator, production }

enum LibrarySortOrder { recent, series, title, author, progress, duration }

enum LibraryFilter { all, listening, unstarted, completed }

enum ThemePreference { system, light, dark }

class AppSettings {
  const AppSettings({
    this.audiobooksFolderPath,
    this.includeSubfolders = false,
    this.skipBackSeconds = 15,
    this.skipForwardSeconds = 30,
    this.defaultPlaybackSpeed = 1.0,
    this.gridView = false,
    this.sortOrder = LibrarySortOrder.recent,
    this.themePreference = ThemePreference.system,
    this.chapterViewEnabled = true,
    this.pauseAfterChapter = false,
    this.chapterMode = ChapterConnectionMode.disabled,
    this.chapterEmulatorHost = '10.0.2.2',
    this.chapterUserId,
    this.chapterUserEmail,
    this.missedChaptersRepaired = false,
    this.chapterUserName,
    this.chapterPhotoUrl,
    this.analyticsConsent = false,
    this.crashConsent = false,
  });

  final String? audiobooksFolderPath;
  final bool includeSubfolders;
  final int skipBackSeconds;
  final int skipForwardSeconds;
  final double defaultPlaybackSpeed;
  final bool gridView;
  final LibrarySortOrder sortOrder;
  final ThemePreference themePreference;
  final bool chapterViewEnabled;
  final bool pauseAfterChapter;
  final ChapterConnectionMode chapterMode;
  final String chapterEmulatorHost;
  final String? chapterUserId;
  final String? chapterUserEmail;

  /// Whether books that got their chapters mid-listen were corrected (once).
  final bool missedChaptersRepaired;

  /// The reader's name and photo from their Google account.
  final String? chapterUserName;
  final String? chapterPhotoUrl;

  /// Off until the reader turns them on in Settings.
  final bool analyticsConsent;
  final bool crashConsent;

  AppSettings copyWith({
    String? audiobooksFolderPath,
    bool clearFolderPath = false,
    bool? includeSubfolders,
    int? skipBackSeconds,
    int? skipForwardSeconds,
    double? defaultPlaybackSpeed,
    bool? gridView,
    LibrarySortOrder? sortOrder,
    ThemePreference? themePreference,
    bool? chapterViewEnabled,
    bool? pauseAfterChapter,
    ChapterConnectionMode? chapterMode,
    String? chapterEmulatorHost,
    String? chapterUserId,
    bool clearChapterUser = false,
    String? chapterUserEmail,
    bool? missedChaptersRepaired,
    String? chapterUserName,
    String? chapterPhotoUrl,
    bool? analyticsConsent,
    bool? crashConsent,
  }) {
    return AppSettings(
      audiobooksFolderPath: clearFolderPath
          ? null
          : (audiobooksFolderPath ?? this.audiobooksFolderPath),
      includeSubfolders: includeSubfolders ?? this.includeSubfolders,
      skipBackSeconds: skipBackSeconds ?? this.skipBackSeconds,
      skipForwardSeconds: skipForwardSeconds ?? this.skipForwardSeconds,
      defaultPlaybackSpeed: defaultPlaybackSpeed ?? this.defaultPlaybackSpeed,
      gridView: gridView ?? this.gridView,
      sortOrder: sortOrder ?? this.sortOrder,
      themePreference: themePreference ?? this.themePreference,
      chapterViewEnabled: chapterViewEnabled ?? this.chapterViewEnabled,
      pauseAfterChapter: pauseAfterChapter ?? this.pauseAfterChapter,
      chapterMode: chapterMode ?? this.chapterMode,
      chapterEmulatorHost: chapterEmulatorHost ?? this.chapterEmulatorHost,
      chapterUserId: clearChapterUser
          ? null
          : (chapterUserId ?? this.chapterUserId),
      chapterUserEmail: clearChapterUser
          ? null
          : (chapterUserEmail ?? this.chapterUserEmail),
      missedChaptersRepaired:
          missedChaptersRepaired ?? this.missedChaptersRepaired,
      chapterUserName: clearChapterUser
          ? null
          : (chapterUserName ?? this.chapterUserName),
      chapterPhotoUrl: clearChapterUser
          ? null
          : (chapterPhotoUrl ?? this.chapterPhotoUrl),
      analyticsConsent: analyticsConsent ?? this.analyticsConsent,
      crashConsent: crashConsent ?? this.crashConsent,
    );
  }

  Map<String, dynamic> toJson() => {
    'audiobooksFolderPath': audiobooksFolderPath,
    'includeSubfolders': includeSubfolders,
    'skipBackSeconds': skipBackSeconds,
    'skipForwardSeconds': skipForwardSeconds,
    'defaultPlaybackSpeed': defaultPlaybackSpeed,
    'gridView': gridView,
    'sortOrder': sortOrder.name,
    'themePreference': themePreference.name,
    'chapterViewEnabled': chapterViewEnabled,
    'pauseAfterChapter': pauseAfterChapter,
    'chapterMode': chapterMode.name,
    'chapterEmulatorHost': chapterEmulatorHost,
    'chapterUserId': chapterUserId,
    'chapterUserEmail': chapterUserEmail,
    'missedChaptersRepaired': missedChaptersRepaired,
    'chapterUserName': chapterUserName,
    'chapterPhotoUrl': chapterPhotoUrl,
    'analyticsConsent': analyticsConsent,
    'crashConsent': crashConsent,
  };

  factory AppSettings.fromJson(Map<String, dynamic> json) {
    final modeName = json['chapterMode'] as String?;
    final mode = ChapterConnectionMode.values.firstWhere(
      (m) => m.name == modeName,
      orElse: () => ChapterConnectionMode.disabled,
    );
    final sortOrderName = json['sortOrder'] as String?;
    final sortOrder = LibrarySortOrder.values.firstWhere(
      (o) => o.name == sortOrderName,
      orElse: () => LibrarySortOrder.recent,
    );
    final themeName = json['themePreference'] as String?;
    final themePreference = ThemePreference.values.firstWhere(
      (t) => t.name == themeName,
      orElse: () => ThemePreference.system,
    );
    return AppSettings(
      audiobooksFolderPath: json['audiobooksFolderPath'] as String?,
      includeSubfolders: (json['includeSubfolders'] as bool?) ?? false,
      skipBackSeconds: (json['skipBackSeconds'] as num?)?.toInt() ?? 15,
      skipForwardSeconds: (json['skipForwardSeconds'] as num?)?.toInt() ?? 30,
      defaultPlaybackSpeed:
          (json['defaultPlaybackSpeed'] as num?)?.toDouble() ?? 1.0,
      gridView: (json['gridView'] as bool?) ?? false,
      sortOrder: sortOrder,
      themePreference: themePreference,
      chapterViewEnabled: (json['chapterViewEnabled'] as bool?) ?? true,
      pauseAfterChapter: (json['pauseAfterChapter'] as bool?) ?? false,
      chapterMode: mode,
      chapterEmulatorHost:
          (json['chapterEmulatorHost'] as String?) ?? '10.0.2.2',
      chapterUserId: json['chapterUserId'] as String?,
      chapterUserEmail: json['chapterUserEmail'] as String?,
      missedChaptersRepaired:
          (json['missedChaptersRepaired'] as bool?) ?? false,
      chapterUserName: json['chapterUserName'] as String?,
      chapterPhotoUrl: json['chapterPhotoUrl'] as String?,
      analyticsConsent: json['analyticsConsent'] == true,
      crashConsent: json['crashConsent'] == true,
    );
  }
}
