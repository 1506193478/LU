import 'package:XL/modules/emby/emby_models.dart';

/// 打开 Emby 播放器需要的全部上下文。
///
/// 用独立的路由参数而不是复用 `VideoPlaybackArgs`：Emby 播放器不认识
/// 番剧条目、插件和弹幕，硬塞一个假的 `BangumiItem` 进去只会让两边都别扭。
class EmbyPlaybackLaunch {
  const EmbyPlaybackLaunch({
    required this.server,
    required this.title,
    required this.episodes,
    this.initialIndex = 0,
    this.isLive = false,
    this.initialMediaSourceId,
  });

  final EmbyServer server;

  /// 标题，一般用剧名；电影就是片名。
  final String title;

  /// 可连续播放的条目，电影只有一条。
  final List<EmbyItem> episodes;

  /// 从第几条起播，0 起算。
  final int initialIndex;

  /// 直播频道：无续播、不应 seek、进度条应隐藏或只显示当前节目进度。
  ///
  /// 播放器已消费：seek 条禁用、快进快退与手势 seek 不生效；
  /// 退出时由调用方关直播流（见 EmbyClient.closeLiveStream）。
  final bool isLive;

  /// 详情页片源卡选中的媒体源 id，只作用于起播那一条。
  final String? initialMediaSourceId;
}
