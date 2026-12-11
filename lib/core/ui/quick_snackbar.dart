import 'package:flutter/material.dart';

/// How long transient undo / feedback snackbars stay on screen.
const Duration kQuickUndoDuration = Duration(seconds: 1);

/// Standard duration for informational snackbars without undo actions.
const Duration kDefaultFeedbackDuration = Duration(seconds: 2);

/// Displays a floating snackbar that always auto-dismisses after [duration],
/// even when an [action] (such as Undo) is present or accessible navigation
/// is enabled.
ScaffoldFeatureController<SnackBar, SnackBarClosedReason>
showQuickFeedbackSnackBar(
  ScaffoldMessengerState messenger, {
  required String message,
  SnackBarAction? action,
  Duration duration = kQuickUndoDuration,
  int maxLines = 1,
}) {
  messenger
    ..clearSnackBars()
    ..removeCurrentSnackBar();
  return messenger.showSnackBar(
    SnackBar(
      behavior: SnackBarBehavior.floating,
      duration: duration,
      persist: false,
      content: Text(
        message,
        maxLines: maxLines,
        overflow: TextOverflow.ellipsis,
      ),
      action: action,
    ),
  );
}
