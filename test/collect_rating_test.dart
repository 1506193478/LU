import 'package:flutter_test/flutter_test.dart';
import 'package:XL/modules/bangumi/bangumi_item.dart';
import 'package:XL/modules/collect/collect_rating.dart';

void main() {
  test('personal rating wins over community score', () {
    final item = BangumiItem.fromJson({
      'id': 1,
      'name': 'Test',
      'rating': {'score': 7.5},
      'interest': {'rate': 9, 'type': 3},
    });
    expect(CollectRating.of(item)?.personal, isTrue);
    expect(CollectRating.of(item)?.label, '我的 9 分');
  });
}
