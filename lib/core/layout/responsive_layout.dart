import 'package:flutter/widgets.dart';

/// Breakpoint helpers for adapting layouts across phones, tablets, and desktop.
class ResponsiveLayout {
  const ResponsiveLayout._();

  static const double tabletBreakpoint = 600;
  static const double desktopBreakpoint = 1024;

  static bool isTabletOrLarger(BuildContext context) {
    return MediaQuery.sizeOf(context).width >= tabletBreakpoint;
  }

  static bool isDesktop(BuildContext context) {
    return MediaQuery.sizeOf(context).width >= desktopBreakpoint;
  }
}
