import 'dart:io';

import 'package:flutter/material.dart';

import '../models/audiobook.dart';
import '../theme/chapter_theme.dart';
import '../theme/chapter_tokens.dart';
import '../theme/chapter_typography.dart';

class BookCover extends StatefulWidget {
  const BookCover({
    super.key,
    required this.book,
    this.size = 64,
    this.maxWidth,
    this.maxHeight,
    this.borderRadius = ChapterRadius.cover,
    this.bookAspect = false,
  });

  final Audiobook book;
  final double size;
  final double? maxWidth;
  final double? maxHeight;
  final double borderRadius;
  final bool bookAspect;

  /// Computes rendered cover dimensions preserving [aspectRatio] (`width / height`)
  /// inside `[maxWidth, maxHeight]`.
  static Size computeCoverSize({
    required double aspectRatio,
    required double maxWidth,
    double? maxHeight,
  }) {
    final safeRatio = aspectRatio.clamp(0.55, 1.4).toDouble();
    final effectiveMaxHeight = maxHeight ?? (maxWidth / safeRatio);
    var width = maxWidth;
    var height = width / safeRatio;
    if (height > effectiveMaxHeight) {
      height = effectiveMaxHeight;
      width = height * safeRatio;
    }
    return Size(width, height);
  }

  /// Normalizes natural image width/height ratios so near-square artwork (`1:1`)
  /// renders cleanly without rounding drift.
  static double normalizeAspectRatio(double rawRatio) {
    if (!rawRatio.isFinite || rawRatio <= 0) return 1.0;
    if ((rawRatio - 1.0).abs() <= 0.12) return 1.0;
    return rawRatio.clamp(0.55, 1.4).toDouble();
  }

  @override
  State<BookCover> createState() => _BookCoverState();
}

class _BookCoverState extends State<BookCover> {
  ImageStream? _imageStream;
  ImageStreamListener? _streamListener;
  double? _resolvedAspectRatio;
  String? _resolvedSourceKey;

  @override
  void initState() {
    super.initState();
    _resolveActiveImageAspectRatio();
  }

  @override
  void didUpdateWidget(covariant BookCover oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.book.displayCoverUrl != widget.book.displayCoverUrl ||
        oldWidget.book.coverPath != widget.book.coverPath) {
      _resolvedAspectRatio = null;
      _resolvedSourceKey = null;
      _resolveActiveImageAspectRatio();
    }
  }

  @override
  void dispose() {
    _detachStream();
    super.dispose();
  }

  void _detachStream() {
    if (_imageStream != null && _streamListener != null) {
      _imageStream!.removeListener(_streamListener!);
    }
    _imageStream = null;
    _streamListener = null;
  }

  void _resolveActiveImageAspectRatio() {
    final url = widget.book.displayCoverUrl;
    if (url != null && url.isNotEmpty) {
      _listenToProvider(NetworkImage(url), sourceKey: 'net:$url');
      return;
    }
    _resolveLocalFallback();
  }

  void _resolveLocalFallback() {
    final path = widget.book.coverPath;
    if (path != null && path.isNotEmpty && File(path).existsSync()) {
      _listenToProvider(FileImage(File(path)), sourceKey: 'file:$path');
    } else {
      _detachStream();
    }
  }

  void _listenToProvider(ImageProvider provider, {required String sourceKey}) {
    if (_resolvedSourceKey == sourceKey && _imageStream != null) return;
    _detachStream();
    _resolvedSourceKey = sourceKey;
    final stream = provider.resolve(ImageConfiguration.empty);
    final listener = ImageStreamListener(
      (info, _) {
        final width = info.image.width;
        final height = info.image.height;
        if (width <= 0 || height <= 0 || !mounted) return;
        final nextRatio = BookCover.normalizeAspectRatio(width / height);
        if (_resolvedAspectRatio == null ||
            (nextRatio - _resolvedAspectRatio!).abs() > 0.01) {
          setState(() => _resolvedAspectRatio = nextRatio);
        }
      },
      onError: (_, _) {
        if (!mounted) return;
        if (sourceKey.startsWith('net:')) {
          _resolveLocalFallback();
        }
      },
    );
    _imageStream = stream;
    _streamListener = listener;
    stream.addListener(listener);
  }

  double get _effectiveAspectRatio {
    if (_resolvedAspectRatio != null) return _resolvedAspectRatio!;
    if (widget.bookAspect &&
        widget.book.displayCoverUrl == null &&
        !widget.book.hasLocalCover) {
      return ChapterSizes.coverAspectRatio;
    }
    return widget.book.defaultCoverAspectRatio;
  }

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(widget.borderRadius);
    final coverFilePath = widget.book.coverPath;
    final coverUrl = widget.book.displayCoverUrl;

    final maxWidth = widget.maxWidth ?? widget.size;
    final dimensions = BookCover.computeCoverSize(
      aspectRatio: _effectiveAspectRatio,
      maxWidth: maxWidth,
      maxHeight: widget.maxHeight,
    );

    Widget content;
    if (coverUrl != null && coverUrl.isNotEmpty) {
      content = Image.network(
        coverUrl,
        width: dimensions.width,
        height: dimensions.height,
        fit: BoxFit.cover,
        frameBuilder: (context, child, frame, wasSynchronouslyLoaded) {
          if (wasSynchronouslyLoaded || frame != null) return child;
          return _localFileOrGenerated(context, coverFilePath, dimensions);
        },
        errorBuilder: (_, _, _) =>
            _localFileOrGenerated(context, coverFilePath, dimensions),
      );
    } else {
      content = _localFileOrGenerated(context, coverFilePath, dimensions);
    }

    return Container(
      width: dimensions.width,
      height: dimensions.height,
      decoration: BoxDecoration(
        borderRadius: radius,
        boxShadow: ChapterShadows.cover,
      ),
      clipBehavior: Clip.antiAlias,
      child: content,
    );
  }

  Widget _localFileOrGenerated(
    BuildContext context,
    String? coverFilePath,
    Size dimensions,
  ) {
    if (coverFilePath != null && File(coverFilePath).existsSync()) {
      return Image.file(
        File(coverFilePath),
        width: dimensions.width,
        height: dimensions.height,
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) => _generatedCover(context, dimensions),
      );
    }
    return _generatedCover(context, dimensions);
  }

  Widget _generatedCover(BuildContext context, Size dimensions) {
    final colors = context.chapterColors;
    final palette = colors.coverPlaceholders;
    final bg =
        palette[widget.book.displayTitle.hashCode.abs() % palette.length];
    final compact = dimensions.width < 110 || dimensions.height < 110;

    return Container(
      width: dimensions.width,
      height: dimensions.height,
      color: bg,
      padding: EdgeInsets.all(compact ? ChapterSpacing.xs : ChapterSpacing.md),
      child: compact
          ? Center(
              child: Text(
                _initials(widget.book.displayTitle),
                style: Theme.of(context).textTheme.titleLarge?.copyWith(
                  color: colors.ink,
                  fontFamily: ChapterTypography.serif,
                ),
                textScaler: TextScaler.noScaling,
              ),
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.headphones_rounded,
                      color: colors.inkMuted,
                      size: (dimensions.width * 0.13).clamp(14, 24),
                    ),
                    const Spacer(),
                    if (widget.book.fileExtension.isNotEmpty)
                      Text(
                        widget.book.fileExtension,
                        style: Theme.of(context).textTheme.labelSmall
                            ?.copyWith(color: colors.inkMuted),
                      ),
                  ],
                ),
                // The title takes the room left, so small covers cut it short
                // instead of overflowing.
                Flexible(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Flexible(
                        child: Text(
                          widget.book.displayTitle,
                          maxLines: dimensions.height < 200 ? 3 : 4,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.titleLarge
                              ?.copyWith(
                                color: colors.ink,
                                fontFamily: ChapterTypography.serif,
                                fontSize: (dimensions.width / 9.5).clamp(
                                  13,
                                  24,
                                ),
                                height: 1.18,
                              ),
                          textScaler: TextScaler.noScaling,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        widget.book.displayAuthor,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall
                            ?.copyWith(color: colors.inkMuted),
                        textScaler: TextScaler.noScaling,
                      ),
                    ],
                  ),
                ),
              ],
            ),
    );
  }

  static String _initials(String title) {
    final parts = title
        .trim()
        .split(RegExp(r'\s+'))
        .where((w) => w.isNotEmpty)
        .take(2)
        .toList();
    if (parts.isEmpty) return 'AB';
    return parts.map((w) => w[0].toUpperCase()).join();
  }
}
