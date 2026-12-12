import 'package:XL/modules/bangumi/bangumi_item.dart';
import 'package:XL/request/apis/bangumi_api.dart';
import 'package:XL/utils/anime_season.dart';
import 'package:XL/repositories/collect_repository.dart';
import 'package:XL/modules/collect/collect_type.dart';
import 'package:XL/services/network/bangumi_acceleration.dart';
import 'package:XL/services/logging/logger.dart';
import 'package:XL/services/storage/snapshot_cache.dart';
import 'package:mobx/mobx.dart';

part 'timeline_controller.g.dart';

enum TimelineSort { popularity, rating, defaultOrder }

class TimelineController = _TimelineController with _$TimelineController;

abstract class _TimelineController with Store {
  _TimelineController(this._collectRepository);

  final ICollectRepository _collectRepository;

  @observable
  ObservableList<List<BangumiItem>> bangumiCalendar =
      ObservableList<List<BangumiItem>>();

  @readonly
  DateTime _selectedDate = DateTime.now();

  @observable
  bool isLoading = false;

  @observable
  bool isTimeOut = false;

  /// 离线快照状态（非 observable，isLoading/isTimeOut 变化带起重建）。
  bool calendarStale = false;
  DateTime? calendarSnapshotAt;

  static String _snapshotKey(DateTime date) =>
      'timelineCalendar.${date.year}-${((date.month - 1) ~/ 3) + 1}';

  bool get _hasCalendar =>
      bangumiCalendar.any((day) => day.isNotEmpty);

  /// 先画该季度的快照，再后台刷新。
  void _loadCachedCalendar(DateTime date) {
    final snap = SnapshotCache.read(_snapshotKey(date));
    if (snap == null) return;
    final (savedAt, payload) = snap;
    if (payload is! List) return;
    final days = [
      for (final day in payload) bangumiListFromSnapshot(day),
    ];
    if (days.every((day) => day.isEmpty)) return;
    bangumiCalendar.clear();
    bangumiCalendar.addAll(days);
    calendarSnapshotAt = savedAt;
    calendarStale = true;
  }

  void _writeSnapshot(DateTime date) {
    SnapshotCache.write(_snapshotKey(date), [
      for (final day in bangumiCalendar)
        [for (final item in day.take(60)) bangumiItemToSnapshot(item)],
    ]);
    calendarSnapshotAt = DateTime.now();
    calendarStale = false;
  }

  @observable
  late bool notShowAbandonedBangumis =
      _collectRepository.getTimelineNotShowAbandonedBangumis();

  @observable
  late bool notShowWatchedBangumis =
      _collectRepository.getTimelineNotShowWatchedBangumis();

  @observable
  late bool onlyShowWatchingBangumis =
      _collectRepository.getTimelineOnlyShowWatchingBangumis();

  @readonly
  TimelineSort _sort = TimelineSort.popularity;

  bool get _bangumiMirrorEnabled =>
      BangumiAcceleration.current == BangumiAcceleration.mirror;

  @action
  Future<void> loadSeason(DateTime date) async {
    if (isLoading) return;
    isLoading = true;
    isTimeOut = false;
    // stale-while-revalidate：先画该季度快照，后台刷新；刷新失败
    // 留着快照 + 提示条，只有从没拉到过才进错误态。
    final bool sameSeasonAsShown = isSameSeason(date, _selectedDate);
    _selectedDate = date;
    if (!sameSeasonAsShown || !_hasCalendar) {
      _loadCachedCalendar(date);
    }
    final bool hadCache = _hasCalendar;
    try {
      final List<List<BangumiItem>> fresh;
      if (isSameSeason(date, DateTime.now())) {
        fresh = await BangumiApi.getCalendar();
      } else {
        fresh = await _fetchSchedulesBySeason(date);
      }
      if (fresh.any((day) => day.isNotEmpty)) {
        bangumiCalendar.clear();
        bangumiCalendar.addAll(fresh);
        changeSort(_sort);
        _writeSnapshot(date);
        isTimeOut = false;
      } else if (hadCache) {
        calendarStale = true;
        isTimeOut = false;
      } else {
        isTimeOut = true;
      }
    } catch (error, stackTrace) {
      if (hadCache) {
        calendarStale = true;
        isTimeOut = false;
      } else {
        isTimeOut = true;
      }
      KazumiLogger().e('Timeline: loading season failed',
          error: error, stackTrace: stackTrace);
    } finally {
      isLoading = false;
    }
  }

  Future<List<List<BangumiItem>>> _fetchSchedulesBySeason(
      DateTime date) async {
    final dateRange = AnimeSeason(date).toSeasonStartAndEnd();
    if (_bangumiMirrorEnabled) {
      return BangumiApi.getBangumiMirrorSeasonCalendar(dateRange);
    }

    const pageCount = 4;
    const limit = 20;
    final resBangumiCalendar = List.generate(7, (_) => <BangumiItem>[]);
    for (var page = 0; page < pageCount; page++) {
      final newList =
          await BangumiApi.getCalendarBySearch(dateRange, limit, page * limit);
      for (int i = 0; i < resBangumiCalendar.length && i < newList.length; ++i) {
        resBangumiCalendar[i].addAll(newList[i]);
      }
    }
    return resBangumiCalendar;
  }

  @action
  void changeSort(TimelineSort sort) {
    _sort = sort;
    final Comparator<BangumiItem> compare = switch (sort) {
      TimelineSort.popularity => (a, b) => b.votes.compareTo(a.votes),
      TimelineSort.rating => (a, b) => b.ratingScore.compareTo(a.ratingScore),
      TimelineSort.defaultOrder => (a, b) => a.id.compareTo(b.id),
    };
    final resBangumiCalendar = bangumiCalendar.toList();
    for (final dayList in resBangumiCalendar) {
      dayList.sort(compare);
    }
    bangumiCalendar.clear();
    bangumiCalendar.addAll(resBangumiCalendar);
  }

  @action
  Future<void> setNotShowAbandonedBangumis(bool value) async {
    notShowAbandonedBangumis = value;
    await _collectRepository.updateTimelineNotShowAbandonedBangumis(value);
  }

  @action
  Future<void> setNotShowWatchedBangumis(bool value) async {
    notShowWatchedBangumis = value;
    await _collectRepository.updateTimelineNotShowWatchedBangumis(value);
  }

  @action
  Future<void> setOnlyShowWatchingBangumis(bool value) async {
    onlyShowWatchingBangumis = value;
    await _collectRepository.updateTimelineOnlyShowWatchingBangumis(value);
  }

  Set<int> loadWatchingBangumiIds() {
    return _collectRepository.getBangumiIdsByType(CollectType.watching);
  }

  int get activeFilterCount => [
        onlyShowWatchingBangumis,
        notShowWatchedBangumis,
        notShowAbandonedBangumis,
      ].where((enabled) => enabled).length;

  List<List<BangumiItem>> filterCalendar(Set<int> watchingIds) {
    final abandonedIds = notShowAbandonedBangumis
        ? _collectRepository.getBangumiIdsByType(CollectType.abandoned)
        : <int>{};
    final watchedIds = notShowWatchedBangumis
        ? _collectRepository.getBangumiIdsByType(CollectType.watched)
        : <int>{};
    final onlyWatching = onlyShowWatchingBangumis;
    return List.generate(7, (day) {
      if (day >= bangumiCalendar.length) return <BangumiItem>[];
      return bangumiCalendar[day]
          .where((item) =>
              !abandonedIds.contains(item.id) &&
              !watchedIds.contains(item.id) &&
              (!onlyWatching || watchingIds.contains(item.id)))
          .toList();
    });
  }

  @action
  Future<void> clearFilters() async {
    await Future.wait([
      setNotShowAbandonedBangumis(false),
      setNotShowWatchedBangumis(false),
      setOnlyShowWatchingBangumis(false),
    ]);
  }
}
