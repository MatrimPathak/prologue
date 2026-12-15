import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import 'chapter_colors.dart';
import 'chapter_theme.dart';

typedef CoverSchemeLoader = Future<ColorScheme?> Function(
  String? coverUrl,
  String? coverFilePath,
  Brightness brightness,
);

/// Extracts a Material 3 [ColorScheme] from a cover image using Chapter's
/// `DynamicSchemeVariant.fidelity` approach.
Future<ColorScheme?> loadCoverScheme(
  String? coverUrl,
  String? coverFilePath,
  Brightness brightness,
) async {
  Future<ColorScheme?> fromProvider(ImageProvider provider) async {
    return ColorScheme.fromImageProvider(
      provider: provider,
      brightness: brightness,
      dynamicSchemeVariant: DynamicSchemeVariant.fidelity,
    ).timeout(const Duration(seconds: 10));
  }

  final url = coverUrl?.trim();
  if (url != null && url.isNotEmpty) {
    try {
      return await fromProvider(NetworkImage(url));
    } on Object {
      // Fall through to local cover file when offline or URL decode fails.
    }
  }

  final path = coverFilePath?.trim();
  if (path != null && path.isNotEmpty) {
    final file = File(path);
    if (file.existsSync()) {
      try {
        return await fromProvider(FileImage(file));
      } on Object {
        return null;
      }
    }
  }

  return null;
}

/// Applies Chapter's cover-derived [ThemeData] to [child]. Keeps the previous
/// cover colors until the new cover's scheme finishes decoding, and falls back
/// seamlessly to the surrounding theme when no cover scheme is available.
class CoverThemed extends StatefulWidget {
  const CoverThemed({
    required this.coverUrl,
    required this.child,
    this.coverFilePath,
    this.tinted = false,
    this.loader = loadCoverScheme,
    super.key,
  });

  final String? coverUrl;
  final String? coverFilePath;
  final bool tinted;
  final CoverSchemeLoader loader;
  final Widget child;

  static final Map<(String, Brightness), ColorScheme> _cache = {};

  @visibleForTesting
  static void clearCache() => _cache.clear();

  @override
  State<CoverThemed> createState() => _CoverThemedState();
}

class _CoverThemedState extends State<CoverThemed> {
  ColorScheme? _activeScheme;
  Brightness? _lastBrightness;
  String? _activeKey;
  int _requestToken = 0;

  String? get _sourceKey {
    final url = widget.coverUrl?.trim();
    if (url != null && url.isNotEmpty) return 'url:$url';
    final path = widget.coverFilePath?.trim();
    if (path != null && path.isNotEmpty) return 'file:$path';
    return null;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncScheme();
  }

  @override
  void didUpdateWidget(covariant CoverThemed oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.coverUrl != widget.coverUrl ||
        oldWidget.coverFilePath != widget.coverFilePath) {
      _syncScheme();
    }
  }

  void _syncScheme() {
    final brightness = Theme.of(context).brightness;
    final key = _sourceKey;
    if (key == _activeKey && _lastBrightness == brightness) return;

    _activeKey = key;
    _lastBrightness = brightness;
    if (key == null) {
      _requestToken++;
      if (_activeScheme != null) {
        setState(() => _activeScheme = null);
      }
      return;
    }

    final cached = CoverThemed._cache[(key, brightness)];
    if (cached != null) {
      _requestToken++;
      if (_activeScheme != cached) {
        setState(() => _activeScheme = cached);
      }
      return;
    }

    if (_activeScheme != null && _activeScheme!.brightness != brightness) {
      _activeScheme = null;
    }

    final token = ++_requestToken;
    widget.loader(widget.coverUrl, widget.coverFilePath, brightness).then((
      scheme,
    ) {
      if (!mounted || token != _requestToken) return;
      if (scheme != null) {
        CoverThemed._cache[(key, brightness)] = scheme;
      }
      setState(() => _activeScheme = scheme);
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = _activeScheme?.brightness == theme.brightness
        ? _activeScheme
        : null;
    return Theme(
      data: scheme == null
          ? theme
          : ChapterTheme.fromColors(
              ChapterColors.fromScheme(
                scheme,
                base: context.chapterColors,
                tinted: widget.tinted,
              ),
              theme.brightness,
            ),
      child: widget.child,
    );
  }
}
