import 'dart:async';

import 'package:flutter/material.dart';

/// Scrolls the page shown under [context] back to its top: what tapping the
/// open tab again does. Rows that scroll sideways, and tabs and shelves that
/// aren't on screen, keep their place.
void scrollPageToTop(BuildContext context) {
  final still = MediaQuery.disableAnimationsOf(context);
  void visit(Element element) {
    if (element is StatefulElement) {
      final state = element.state;
      if (state is ScrollableState &&
          state.axisDirection == AxisDirection.down) {
        _toTop(state.position, still: still);
        return;
      }
    }
    // Leaves out the other tabs, which stay built behind this one.
    element.debugVisitOnstageChildren(visit);
  }

  context.visitChildElements(visit);
}

void _toTop(ScrollPosition position, {required bool still}) {
  if (!position.hasPixels || !position.hasContentDimensions) return;
  final top = position.minScrollExtent;
  if (position.pixels <= top) return;
  if (still) return position.jumpTo(top);
  // From far down, only the last stretch is shown: hundreds of covers aren't
  // all built on the way up.
  final near = top + position.viewportDimension * 3;
  if (position.pixels > near) position.jumpTo(near);
  unawaited(
    position.animateTo(
      top,
      duration: const Duration(milliseconds: 350),
      curve: Curves.easeOutCubic,
    ),
  );
}
