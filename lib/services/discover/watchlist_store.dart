import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'package:XL/modules/emby/emby_models.dart';
import 'package:XL/modules/emby/emby_urls.dart';
import 'package:XL/modules/tmdb/tmdb_models.dart';
import 'package:XL/services/storage/storage.dart';

/// 一张「想看」票根。
///
/// 来源有两种：TMDB 发现页（还没入库，票根是愿望清单）与
/// Emby 库内条目（已入库，票根点开直接进详情播放）。
/// 两种来源共用同一张票，靠 [source] 与 [embyItemId] 区分。
class WatchlistTicket {
  const WatchlistTicket({
    required this.key,
    required this.title,
    required this.source,
    this.subtitle = '',
    this.posterUrl,
    this.backdropUrl,
    this.year,
    this.rating,
    this.tmdbId,
    this.mediaType,
    this.embyItemId,
    this.embyServerId,
    this.addedAt = 0,
    this.note = '',
  });

  /// 去重键：`tmdb:movie:123` / `emby:<serverId>:<itemId>`。
  final String key;
  final String title;

  /// `tmdb` / `emby`。
  final String source;
  final String subtitle;
  final String? posterUrl;
  final String? backdropUrl;
  final int? year;
  final double? rating;
  final int? tmdbId;

  /// `movie` / `tv`（TMDB 来源才有）。
  final String? mediaType;
  final String? embyItemId;
  final String? embyServerId;
  final int addedAt;

  /// 用户备注（预留，票根背面）。
  final String note;

  bool get isTmdb => source == 'tmdb';
  TmdbMediaType? get tmdbMediaType => TmdbMediaType.fromPath(mediaType);

  /// 票面编号：由 key 派生的稳定短码，纯装饰（像票号）。
  String get ticketNo {
    var hash = 0;
    for (final unit in key.codeUnits) {
      hash = (hash * 31 + unit) & 0xFFFFFF;
    }
    return 'LU-${hash.toRadixString(16).toUpperCase().padLeft(6, '0')}';
  }

  factory WatchlistTicket.fromTmdb(TmdbItem item) => WatchlistTicket(
        key: 'tmdb:${item.key}',
        title: item.title,
        source: 'tmdb',
        subtitle: item.metaLine,
        posterUrl: item.posterUrl,
        backdropUrl: item.backdropUrl,
        year: item.year,
        rating: item.voteAverage,
        tmdbId: item.id,
        mediaType: item.mediaType.path,
        addedAt: DateTime.now().millisecondsSinceEpoch,
      );

  factory WatchlistTicket.fromEmby(EmbyItem item, EmbyServer server) =>
      WatchlistTicket(
        key: 'emby:${server.id}:${item.id}',
        title: item.name,
        source: 'emby',
        subtitle: item.metaLine.isEmpty ? server.name : item.metaLine,
        posterUrl: embyImageUrl(
          serverUrl: server.url,
          itemId: item.id,
          accessToken: server.accessToken,
          tag: item.primaryImageTag,
        ),
        backdropUrl: embyBackdropUrl(
          serverUrl: server.url,
          itemId: item.id,
          accessToken: server.accessToken,
          tag: item.backdropImageTag,
        ),
        year: item.productionYear,
        rating: item.communityRating,
        tmdbId: item.tmdbId,
        mediaType: item.isSeries ? 'tv' : 'movie',
        embyItemId: item.id,
        embyServerId: server.id,
        addedAt: DateTime.now().millisecondsSinceEpoch,
      );

  Map<String, dynamic> toJson() => {
        'key': key,
        'title': title,
        'source': source,
        'subtitle': subtitle,
        'posterUrl': posterUrl,
        'backdropUrl': backdropUrl,
        'year': year,
        'rating': rating,
        'tmdbId': tmdbId,
        'mediaType': mediaType,
        'embyItemId': embyItemId,
        'embyServerId': embyServerId,
        'addedAt': addedAt,
        'note': note,
      };

  factory WatchlistTicket.fromJson(Map<String, dynamic> json) =>
      WatchlistTicket(
        key: json['key']?.toString() ?? '',
        title: json['title']?.toString() ?? '',
        source: json['source']?.toString() ?? 'tmdb',
        subtitle: json['subtitle']?.toString() ?? '',
        posterUrl: json['posterUrl']?.toString(),
        backdropUrl: json['backdropUrl']?.toString(),
        year: (json['year'] as num?)?.toInt(),
        rating: (json['rating'] as num?)?.toDouble(),
        tmdbId: (json['tmdbId'] as num?)?.toInt(),
        mediaType: json['mediaType']?.toString(),
        embyItemId: json['embyItemId']?.toString(),
        embyServerId: json['embyServerId']?.toString(),
        addedAt: (json['addedAt'] as num?)?.toInt() ?? 0,
        note: json['note']?.toString() ?? '',
      );
}

/// 想看票根本：本地 JSON 存设置盒（与 EmbyWatchLog 同套路），
/// 不占 Hive typeId。变更经 [revision] 通知页面重建。
class WatchlistStore {
  WatchlistStore._();

  static final WatchlistStore instance = WatchlistStore._();

  static const _key = SettingKey<String>(
    'luWatchlistTickets',
    '[]',
    group: SettingGroup.misc,
  );

  final ValueNotifier<int> revision = ValueNotifier<int>(0);

  List<WatchlistTicket> _items = const [];
  bool _loaded = false;

  void _ensureLoaded() {
    if (_loaded) return;
    _loaded = true;
    try {
      final decoded = jsonDecode(GStorage.getSetting(_key));
      _items = decoded is List
          ? [
              for (final e in decoded)
                if (e is Map)
                  WatchlistTicket.fromJson(Map<String, dynamic>.from(e)),
            ].where((t) => t.key.isNotEmpty && t.title.isNotEmpty).toList()
          : const [];
    } catch (_) {
      _items = const [];
    }
  }

  /// 新的在前（刚收的票放最上面）。
  List<WatchlistTicket> get tickets {
    _ensureLoaded();
    return List.of(_items)
      ..sort((a, b) => b.addedAt.compareTo(a.addedAt));
  }

  bool contains(String key) {
    _ensureLoaded();
    return _items.any((t) => t.key == key);
  }

  bool containsTmdb(TmdbItem item) => contains('tmdb:${item.key}');

  Future<void> _persist() async {
    await GStorage.putSetting(
      _key,
      jsonEncode(_items.map((e) => e.toJson()).toList()),
    );
    revision.value++;
  }

  /// 加入票根；已存在则返回 false（不重复收票）。
  Future<bool> add(WatchlistTicket ticket) async {
    _ensureLoaded();
    if (contains(ticket.key)) return false;
    _items = [..._items, ticket];
    await _persist();
    return true;
  }

  Future<void> remove(String key) async {
    _ensureLoaded();
    _items = _items.where((t) => t.key != key).toList();
    await _persist();
  }

  /// 切换想看状态，返回切换后是否在票根里。
  Future<bool> toggleTmdb(TmdbItem item) async {
    final ticket = WatchlistTicket.fromTmdb(item);
    if (contains(ticket.key)) {
      await remove(ticket.key);
      return false;
    }
    await add(ticket);
    return true;
  }
}

/// 发现页模块的顺序与显隐（「首页由你定义」同一份偏好）。
class DiscoverModulePrefs {
  DiscoverModulePrefs._();

  static const List<String> allModules = [
    'trending',
    'popularMovie',
    'popularTv',
    'forYou',
  ];

  static const Map<String, String> labels = {
    'trending': '今日趋势',
    'popularMovie': '热门电影',
    'popularTv': '热门剧集',
    'forYou': '为你推荐',
  };

  static const _orderKey = SettingKey<String>(
    'discoverModuleOrder',
    '',
    group: SettingGroup.misc,
  );
  static const _hiddenKey = SettingKey<String>(
    'discoverModuleHidden',
    '',
    group: SettingGroup.misc,
  );

  static final ValueNotifier<int> revision = ValueNotifier<int>(0);

  static List<String> get order {
    final raw = GStorage.getSetting(_orderKey);
    final saved = raw.split(',').where(allModules.contains).toList();
    // 新版本加的模块自动补到末尾，老用户不会丢模块。
    return [...saved, ...allModules.where((m) => !saved.contains(m))];
  }

  static Set<String> get hidden =>
      GStorage.getSetting(_hiddenKey).split(',').where((e) => e.isNotEmpty).toSet();

  static List<String> get visibleOrder =>
      order.where((m) => !hidden.contains(m)).toList();

  static Future<void> saveOrder(List<String> order) async {
    await GStorage.putSetting(_orderKey, order.join(','));
    revision.value++;
  }

  static Future<void> setHidden(String module, bool hide) async {
    final next = hidden;
    if (hide) {
      next.add(module);
    } else {
      next.remove(module);
    }
    await GStorage.putSetting(_hiddenKey, next.join(','));
    revision.value++;
  }
}
