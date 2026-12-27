import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';

/// The address of the page this context stands in; null in a page opened by hand (the map, a video, a bill photo, a
/// sheet), which has none.
///
/// Never call `GoRouterState.of` yourself (owner phone 2026-12-27, "the app hangs"): for a page opened by hand from
/// inside a tab (the Home chat) go_router looks for its address for ever and the whole app stands still.
GoRouterState? askodoxPageState(BuildContext context) {
  final route = ModalRoute.of(context);
  if (route == null || route.settings is! Page<Object?>) return null;
  // The same endless look for a tab's page whose top bar is first drawn while the page is already going away.
  if (!route.isActive && !identical(Navigator.of(context), Navigator.of(context, rootNavigator: true))) return null;
  try {
    return GoRouterState.of(context);
  } on GoError {
    return null;
  }
}
