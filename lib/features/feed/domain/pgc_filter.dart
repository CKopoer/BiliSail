import '../../../domain/request_cancellation.dart';
import 'home_repository.dart';

enum PgcFollowStatus {
  all('全部'),
  planned('想看'),
  watching('在看'),
  watched('看过');

  const PgcFollowStatus(this.label);
  final String label;
}

final class PgcFilterGroup {
  const PgcFilterGroup({
    required this.field,
    required this.name,
    required this.options,
    this.reversibleOrders = const <String>{},
  });

  final String field;
  final String name;
  final List<({String name, String value})> options;
  final Set<String> reversibleOrders;

  bool get isOrder => field == 'order';

  String selectedValue(Map<String, String> selection) =>
      selection[field] ?? options.first.value;

  /// Only overrides travel with a query. The first option and descending
  /// direction are implicit, including when returning to the default order.
  Map<String, String>? select(Map<String, String> selection, String value) {
    final repeated = selectedValue(selection) == value;
    if (repeated && (!isOrder || !reversibleOrders.contains(value))) {
      return null;
    }
    final next = Map.of(selection);
    if (value == options.first.value) {
      next.remove(field);
    } else {
      next[field] = value;
    }
    if (isOrder) {
      if (repeated && selection['sort'] != '1') {
        next['sort'] = '1';
      } else {
        next.remove('sort');
      }
    }
    return Map.unmodifiable(next);
  }
}

abstract interface class HomePgcRepository {
  Future<List<PgcFilterGroup>> loadPgcFilters(
    HomeQuery query, {
    required RequestCancellation cancellation,
  });

  Future<HomePage> loadPgcIndex(
    HomeQuery query,
    Map<String, String> filters, {
    required int page,
    required RequestCancellation cancellation,
  });

  Future<HomePage> loadPgcFollows(
    HomeQuery query,
    PgcFollowStatus status, {
    required int page,
    required RequestCancellation cancellation,
  });
}
