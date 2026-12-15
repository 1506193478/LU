import 'package:XL/modules/bangumi/bangumi_item.dart';

/// Personal rating takes priority over the community score in the collect
/// library, matching Kazumi upstream.
class CollectRating {
  const CollectRating({required this.score, required this.personal});

  final double score;
  final bool personal;

  String get label => personal
      ? '我的 ${score.toStringAsFixed(score % 1 == 0 ? 0 : 1)} 分'
      : '${score.toStringAsFixed(1)} 分';

  static CollectRating? of(BangumiItem item) {
    final personal = item.interest?.rate ?? 0;
    if (personal > 0) {
      return CollectRating(score: personal.toDouble(), personal: true);
    }
    if (item.ratingScore > 0) {
      return CollectRating(score: item.ratingScore, personal: false);
    }
    return null;
  }

  static double sortScore(BangumiItem item) => of(item)?.score ?? 0;
}
