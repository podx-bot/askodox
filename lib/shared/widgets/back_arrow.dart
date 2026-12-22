import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

/// The top bar's back arrow for pages that may open with nothing under them (a link, a push): one page back, else Home.
class AskodoxBackArrow extends StatelessWidget {
  const AskodoxBackArrow({super.key});

  @override
  Widget build(BuildContext context) => BackButton(
        onPressed: () => context.canPop() ? context.pop() : context.go('/'),
      );
}
