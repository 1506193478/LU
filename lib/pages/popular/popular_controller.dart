import 'dart:math';
import 'package:XL/request/apis/bangumi_api.dart';
import 'package:XL/modules/bangumi/bangumi_item.dart';
import 'package:XL/services/network/bangumi_acceleration.dart';
import 'package:XL/services/storage/snapshot_cache.dart';
import 'package:mobx/mobx.dart';

part 'popular_controller.g.dart';

class PopularController = _PopularController with _$PopularController;

abstract class _PopularController with Store {
  static const int _trendPageSize = 24;

  int _trendOffset = 0;

  @observable
  String currentTag = '';

  @observable
  ObservableList<BangumiItem> bangumiList = ObservableList.of([]);

  @observable
  ObservableList<BangumiItem> trendList = ObservableList.of([]);

  double scrollOffset = 0.0;

  @observable
  bool isLoadingMore = false;

  @observable
  bool isTimeOut = false;

  /// 离线快照状态：正在显示缓存且刷新失败时为 true，页面挂提示条。
  /// 不是 observable——isLoadingMore/isTimeOut 的变化会带起 Observer 重建。
  bool trendStale = false;
  DateTime? trendSnapshotAt;

  /// 先把上次的热门快照画出来（stale-while-revalidate 的 stale 部分）。
  void loadCachedTrend() {
    if (trendList.isNotEmpty) return;
    final snap = SnapshotCache.read('popularTrend');
    if (snap == null) return;
    final (savedAt, payload) = snap;
    final items = bangumiListFromSnapshot(payload);
    if (items.isEmpty) return;
    trendList.addAll(items);
    trendSnapshotAt = savedAt;
    trendStale = true;
  }

  bool get _bangumiMirrorEnabled =>
      BangumiAcceleration.current == BangumiAcceleration.mirror;

  void setCurrentTag(String s) {
    currentTag = s;
  }

  void clearBangumiList() {
    bangumiList.clear();
  }

  // Async actions commit each segment between awaits as one transaction,
  // batching the completion writes into a single notification.
  @action
  Future<void> queryBangumiByTrend({String type = 'add'}) async {
    if (type == 'init') {
      trendList.clear();
      _trendOffset = 0;
    }
    isLoadingMore = true;
    final result = _bangumiMirrorEnabled
        ? await BangumiApi.getBangumiMirrorPopularSubjects(
            limit: _trendPageSize,
            offset: _trendOffset,
          )
        : await BangumiApi.getBangumiTrendsList(
            limit: _trendPageSize,
            offset: _trendOffset,
          );
    if (result.isNotEmpty) {
      _trendOffset += _trendPageSize;
    }
    final existingIds = trendList.map((item) => item.id).toSet();
    trendList.addAll(result.where((item) => existingIds.add(item.id)));
    isLoadingMore = false;
    isTimeOut = trendList.isEmpty;
  }

  @action
  Future<void> queryBangumiByTag({String type = 'add'}) async {
    // init 也不先清空，拉到再替换，避免切标签闪空。
    final bool refresh = type == 'init';
    isLoadingMore = true;
    var tag = currentTag;
    var result = _bangumiMirrorEnabled
        ? await BangumiApi.getBangumiMirrorPopularSubjects(
            tag: tag,
            offset: bangumiList.length,
          )
        : await BangumiApi.getBangumiList(
            rank: Random().nextInt(8000) + 1,
            tag: tag,
          );
    if (result.isNotEmpty) {
      if (refresh) bangumiList.clear();
      bangumiList.addAll(result);
    }
    isLoadingMore = false;
    isTimeOut = bangumiList.isEmpty && currentTag.isNotEmpty;
  }
}
