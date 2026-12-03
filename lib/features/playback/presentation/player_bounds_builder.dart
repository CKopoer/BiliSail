import 'package:material_ui/material_ui.dart';

class PlayerBoundsBuilder extends StatefulWidget {
  const PlayerBoundsBuilder({
    super.key,
    required this.playerBounds,
    required this.builder,
  });

  final ValueGetter<Rect?> playerBounds;
  final Widget Function(BuildContext context, Rect? bounds) builder;

  @override
  State<PlayerBoundsBuilder> createState() => _PlayerBoundsBuilderState();
}

class _PlayerBoundsBuilderState extends State<PlayerBoundsBuilder> {
  Rect? _playerBounds;
  (Size, EdgeInsets, EdgeInsets)? _measuredMetrics;
  bool _measurementPending = false;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final media = MediaQuery.of(context);
      final metrics = (
        constraints.biggest,
        media.viewPadding,
        media.viewInsets,
      );
      if (!_measurementPending) {
        _measurementPending = true;
        // Global transforms can read ancestor sizes; measure after layout,
        // outside another render object's layout pass.
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _measurementPending = false;
          if (!mounted) return;
          final bounds = widget.playerBounds();
          if (_playerBounds != bounds || _measuredMetrics != metrics) {
            setState(() {
              _playerBounds = bounds;
              _measuredMetrics = metrics;
            });
          }
        });
      }
      return widget.builder(
        context,
        _measuredMetrics == metrics ? _playerBounds : null,
      );
    },
  );
}
