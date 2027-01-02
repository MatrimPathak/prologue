import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../state/library_controller.dart';

/// What a pull does: [also] after the latest from Chapter, never for longer
/// than [LibraryController.pullLimit] at a time. Says so when Chapter can't
/// be reached, so old progress isn't taken for the latest.
Future<void> refreshByPull(
  BuildContext context, {
  Future<void> Function()? also,
}) async {
  final library = context.read<LibraryController>();
  final messenger = ScaffoldMessenger.maybeOf(context);
  await library.pullToRefresh();
  if (library.chapterUnreachable) {
    messenger
      ?..hideCurrentSnackBar()
      ..showSnackBar(const SnackBar(content: Text(chapterUnreachableMessage)));
    return;
  }
  await also?.call().timeout(LibraryController.pullLimit, onTimeout: () {});
}

const chapterUnreachableMessage =
    "Couldn't reach Chapter, so this may not be the latest. Your listening is "
    'saved here and sent as soon as Chapter can be reached.';

/// Pulling the page down from its top gets the latest from Chapter.
///
/// [child] scrolls, and has [AlwaysScrollableScrollPhysics] so a short page
/// can be pulled too. A page that doesn't scroll goes in [PullToRefresh.still].
class PullToRefresh extends StatelessWidget {
  const PullToRefresh({
    required this.child,
    super.key,
    this.onRefresh,
    this.depth = 0,
    this.canPull,
  }) : _still = false;

  /// For a message or a spinner, which fills the page.
  const PullToRefresh.still({required this.child, super.key, this.onRefresh})
    : depth = 0,
      canPull = null,
      _still = true;

  final Widget child;

  /// What a pull does; [refreshByPull] when null.
  final Future<void> Function()? onRefresh;

  /// How many scrollables the pulled one is inside: 2 for a tab's list under
  /// a header that scrolls away.
  final int depth;

  /// Whether the page is at its top, where [depth]'s list alone can't tell:
  /// scrolling a header back into view isn't a pull.
  final bool Function()? canPull;
  final bool _still;

  @override
  Widget build(BuildContext context) => RefreshIndicator(
    onRefresh: onRefresh ?? () => refreshByPull(context),
    notificationPredicate: (n) =>
        n.depth == depth &&
        n.metrics.axis == Axis.vertical &&
        // Only where it starts: one let go elsewhere must still be ended.
        (n is! ScrollStartNotification || (canPull?.call() ?? true)),
    child: _still
        ? CustomScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            slivers: [SliverFillRemaining(hasScrollBody: false, child: child)],
          )
        : child,
  );
}
