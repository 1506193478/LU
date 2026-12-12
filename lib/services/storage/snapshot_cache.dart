import 'dart:convert';

import 'package:XL/modules/bangumi/bangumi_item.dart';
import 'package:XL/modules/bangumi/bangumi_tag.dart';
import 'package:XL/modules/emby/emby_models.dart';
import 'package:XL/services/storage/storage.dart';

/// 离线快照（stale-while-revalidate）。
///
/// 热门 / 日历 / Emby 首页这类「打开就该有内容」的页面，第一次拉到数据后
/// 把一份 JSON 快照塞进 Hive 设置盒（带时间戳）。下次进来先把快照画出来，
/// 同时在后台刷新；刷新失败就继续留着快照并提示「显示的是 X 前的缓存」，
/// 而不是整页变错误态。只有从来没拉到过、又刷新失败，才是真正的错误态。
///
/// 快照里**不放任何凭据**：Emby 条目只存 id/标题/图片 tag 这类展示字段，
/// 图片 URL 仍在渲染时用当前服务器的 token 现拼。
class SnapshotCache {
  SnapshotCache._();

  static SettingKey<String> _key(String name) => SettingKey<String>(
        'snapshot.$name',
        '',
        group: SettingGroup.misc,
      );

  /// 读快照。返回 (保存时间, payload)，没有或坏了返回 null。
  static (DateTime, Object?)? read(String name) {
    try {
      final raw = GStorage.getSetting(_key(name));
      if (raw.trim().isEmpty) return null;
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      final savedAt = (decoded['savedAt'] as num?)?.toInt() ?? 0;
      if (savedAt <= 0) return null;
      return (
        DateTime.fromMillisecondsSinceEpoch(savedAt),
        decoded['payload'],
      );
    } catch (_) {
      return null;
    }
  }

  static Future<void> write(String name, Object? payload) async {
    try {
      await GStorage.putSetting(
        _key(name),
        jsonEncode({
          'v': 1,
          'savedAt': DateTime.now().millisecondsSinceEpoch,
          'payload': payload,
        }),
      );
    } catch (_) {
      // 快照写失败不影响主流程，下次进来重新拉就是了。
    }
  }

  /// 「刚刚 / 5 分钟前 / 2 小时前 / 3 天前」。
  static String ageLabel(DateTime savedAt, {DateTime? now}) {
    final diff = (now ?? DateTime.now()).difference(savedAt);
    if (diff.inMinutes < 1) return '刚刚';
    if (diff.inMinutes < 60) return '${diff.inMinutes} 分钟前';
    if (diff.inHours < 24) return '${diff.inHours} 小时前';
    if (diff.inDays < 30) return '${diff.inDays} 天前';
    return '${savedAt.month}月${savedAt.day}日';
  }
}

// ------------------------------------------------------------ Bangumi 编解码
//
// 不走 BangumiItem.fromJson：它假定 rating/images 等字段齐全（服务端原始
// 响应），快照是我们自己的格式，手工映射更稳，也不会把 interest 这类
// 个人状态冻进快照里。

Map<String, dynamic> bangumiItemToSnapshot(BangumiItem item) => {
      'id': item.id,
      'type': item.type,
      'name': item.name,
      'nameCn': item.nameCn,
      'summary': item.summary,
      'airDate': item.airDate,
      'airWeekday': item.airWeekday,
      'rank': item.rank,
      'images': item.images,
      'tags': [for (final t in item.tags) t.toJson()],
      'alias': item.alias,
      'ratingScore': item.ratingScore,
      'votes': item.votes,
      'votesCount': item.votesCount,
      'info': item.info,
      'metaTags': item.metaTags,
    };

BangumiItem? bangumiItemFromSnapshot(Object? raw) {
  if (raw is! Map) return null;
  try {
    final json = Map<String, dynamic>.from(raw);
    final imagesRaw = json['images'];
    return BangumiItem(
      id: (json['id'] as num?)?.toInt() ?? 0,
      type: (json['type'] as num?)?.toInt() ?? 2,
      name: json['name']?.toString() ?? '',
      nameCn: json['nameCn']?.toString() ?? '',
      summary: json['summary']?.toString() ?? '',
      airDate: json['airDate']?.toString() ?? '',
      airWeekday: (json['airWeekday'] as num?)?.toInt() ?? 0,
      rank: (json['rank'] as num?)?.toInt() ?? 0,
      images: imagesRaw is Map
          ? {
              for (final e in imagesRaw.entries)
                e.key.toString(): e.value?.toString() ?? '',
            }
          : const {},
      tags: [
        for (final t in (json['tags'] as List? ?? const []))
          if (t is Map) BangumiTag.fromJson(Map<String, dynamic>.from(t)),
      ],
      alias: [
        for (final a in (json['alias'] as List? ?? const [])) a.toString(),
      ],
      ratingScore: (json['ratingScore'] as num?)?.toDouble() ?? 0,
      votes: (json['votes'] as num?)?.toInt() ?? 0,
      votesCount: [
        for (final v in (json['votesCount'] as List? ?? const []))
          (v as num?)?.toInt() ?? 0,
      ],
      info: json['info']?.toString() ?? '',
      metaTags: [
        for (final t in (json['metaTags'] as List? ?? const [])) t.toString(),
      ],
    );
  } catch (_) {
    return null;
  }
}

List<BangumiItem> bangumiListFromSnapshot(Object? raw) => [
      for (final e in (raw as List? ?? const []))
        if (bangumiItemFromSnapshot(e) case final item?) item,
    ];

// ------------------------------------------------------------ Emby 编解码

Map<String, dynamic> embyItemToSnapshot(EmbyItem item) => {
      'id': item.id,
      'name': item.name,
      'type': item.type,
      'seriesId': item.seriesId,
      'seriesName': item.seriesName,
      'indexNumber': item.indexNumber,
      'parentIndexNumber': item.parentIndexNumber,
      'productionYear': item.productionYear,
      'overview': item.overview,
      'communityRating': item.communityRating,
      'primaryImageTag': item.primaryImageTag,
      'backdropImageTag': item.backdropImageTag,
      'logoImageTag': item.logoImageTag,
      'parentLogoItemId': item.parentLogoItemId,
      'parentLogoImageTag': item.parentLogoImageTag,
      'premiereDate': item.premiereDate?.toIso8601String(),
      'runTimeTicks': item.runTimeTicks,
      'genres': item.genres,
      'officialRating': item.officialRating,
      'played': item.played,
      'playbackPositionTicks': item.playbackPositionTicks,
      'isFavorite': item.isFavorite,
      'childCount': item.childCount,
    };

EmbyItem? embyItemFromSnapshot(Object? raw) {
  if (raw is! Map) return null;
  final json = Map<String, dynamic>.from(raw);
  int? asInt(Object? v) => (v as num?)?.toInt();
  return EmbyItem(
    id: json['id']?.toString() ?? '',
    name: json['name']?.toString() ?? '',
    type: json['type']?.toString() ?? '',
    seriesId: json['seriesId']?.toString(),
    seriesName: json['seriesName']?.toString(),
    indexNumber: asInt(json['indexNumber']),
    parentIndexNumber: asInt(json['parentIndexNumber']),
    productionYear: asInt(json['productionYear']),
    overview: json['overview']?.toString(),
    communityRating: (json['communityRating'] as num?)?.toDouble(),
    primaryImageTag: json['primaryImageTag']?.toString(),
    backdropImageTag: json['backdropImageTag']?.toString(),
    logoImageTag: json['logoImageTag']?.toString(),
    parentLogoItemId: json['parentLogoItemId']?.toString(),
    parentLogoImageTag: json['parentLogoImageTag']?.toString(),
    premiereDate: DateTime.tryParse(json['premiereDate']?.toString() ?? ''),
    runTimeTicks: asInt(json['runTimeTicks']),
    genres: [
      for (final g in (json['genres'] as List? ?? const [])) g.toString(),
    ],
    officialRating: json['officialRating']?.toString(),
    played: json['played'] == true,
    playbackPositionTicks: asInt(json['playbackPositionTicks']),
    isFavorite: json['isFavorite'] == true,
    childCount: asInt(json['childCount']),
  );
}

List<EmbyItem> embyListFromSnapshot(Object? raw) => [
      for (final e in (raw as List? ?? const []))
        if (embyItemFromSnapshot(e) case final item?) item,
    ];

Map<String, dynamic> embyLibraryToSnapshot(EmbyLibrary lib) => {
      'id': lib.id,
      'name': lib.name,
      'collectionType': lib.collectionType,
      'imageTag': lib.imageTag,
    };

EmbyLibrary? embyLibraryFromSnapshot(Object? raw) {
  if (raw is! Map) return null;
  final json = Map<String, dynamic>.from(raw);
  return EmbyLibrary(
    id: json['id']?.toString() ?? '',
    name: json['name']?.toString() ?? '',
    collectionType: json['collectionType']?.toString() ?? '',
    imageTag: json['imageTag']?.toString(),
  );
}
