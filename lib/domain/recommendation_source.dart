enum RecommendationSource { web, app, desktop }

enum AppRecommendationColumn {
  single(1),
  dual(2);

  const AppRecommendationColumn(this.count);
  final int count;
}
