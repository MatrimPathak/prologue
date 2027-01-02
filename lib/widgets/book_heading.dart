import 'package:flutter/material.dart';

import '../models/audiobook.dart';
import '../theme/chapter_tokens.dart';
import 'book_cover.dart';

/// A subtitle in one line, cut short with "…". Tapping it shows the rest.
class SubtitleLine extends StatefulWidget {
  const SubtitleLine(this.text, {required this.style, super.key});

  final String text;
  final TextStyle? style;

  @override
  State<SubtitleLine> createState() => _SubtitleLineState();
}

class _SubtitleLineState extends State<SubtitleLine> {
  bool _open = false;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final painter = TextPainter(
        text: TextSpan(text: widget.text, style: widget.style),
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
        maxLines: 1,
      )..layout(maxWidth: box.maxWidth);
      final cut = painter.didExceedMaxLines;
      painter.dispose();
      final text = Text(
        widget.text,
        textAlign: TextAlign.center,
        maxLines: _open ? null : 1,
        overflow: _open ? null : TextOverflow.ellipsis,
        style: widget.style,
      );
      if (!cut) return text;
      return Semantics(
        expanded: _open,
        child: GestureDetector(
          // Screen readers are read all of it either way.
          excludeFromSemantics: true,
          behavior: HitTestBehavior.opaque,
          onTap: () => setState(() => _open = !_open),
          child: text,
        ),
      );
    },
  );
}

/// [cover], which opens [book]'s as large as the screen allows when tapped.
/// A tap anywhere closes it. As on Chapter's book page.
class EnlargingCover extends StatelessWidget {
  const EnlargingCover({required this.cover, required this.book, super.key});

  final Widget cover;
  final Audiobook book;

  void _open(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final width = size.width - 2 * ChapterSpacing.gutter;
    showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Close the cover',
      barrierColor: Colors.black87,
      transitionDuration: const Duration(milliseconds: 200),
      transitionBuilder: (_, animation, _, child) => FadeTransition(
        opacity: animation,
        child: ScaleTransition(
          scale: Tween(begin: 0.9, end: 1.0).animate(animation),
          child: child,
        ),
      ),
      pageBuilder: (dialog, _, _) => Center(
        child: Semantics(
          button: true,
          hint: 'Close the cover',
          child: GestureDetector(
            key: const Key('large-cover'),
            onTap: () => Navigator.of(dialog).pop(),
            child: BookCover(
              book: book,
              size: width,
              maxWidth: width,
              maxHeight: size.height - 2 * ChapterSpacing.xxxl,
            ),
          ),
        ),
      ),
    ).ignore();
  }

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    hint: 'Show the cover full size',
    child: GestureDetector(onTap: () => _open(context), child: cover),
  );
}
