import 'package:flutter/widgets.dart';

/// Leaves the last item clear of system gestures without shortening the
/// viewport. Only this sliver needs to rebuild when navigation slides away.
class SliverBottomInset extends StatelessWidget {
  const SliverBottomInset({super.key});

  @override
  Widget build(BuildContext context) => SliverToBoxAdapter(
    child: SizedBox(height: MediaQuery.paddingOf(context).bottom),
  );
}
