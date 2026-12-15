import 'package:material_ui/material_ui.dart';

/// Window-width breakpoints (Material 3 window size classes).
abstract final class Breakpoints {
  /// At or above this width: navigation rail and list/detail split.
  static const double medium = 840;

  /// At or above this width: the navigation rail shows its labels.
  static const double expanded = 1200;

  /// True when the window is wide enough for the rail and split views.
  static bool isWide(BuildContext context) =>
      MediaQuery.sizeOf(context).width >= medium;

  /// True when the window is wide enough for an extended rail.
  static bool isExpanded(BuildContext context) =>
      MediaQuery.sizeOf(context).width >= expanded;
}
