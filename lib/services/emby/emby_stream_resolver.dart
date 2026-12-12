import 'package:XL/modules/emby/emby_models.dart';
import 'package:XL/request/clients/emby_client.dart';
import 'package:XL/services/emby/emby_stream_prefs.dart';
import 'package:XL/services/logging/logger.dart';

/// 一条真正能出流的地址。
///
/// 除了 url 本身，还带出 `mediaSourceId`——进度上报必须用它，否则 Emby 会把
/// 「正在播放」记到一个不存在的媒体源上，服务端的继续观看永远不会更新。
class EmbyStreamResolution {
  const EmbyStreamResolution({
    required this.url,
    required this.mediaSourceId,
    required this.isHls,
    required this.mediaSource,
    this.forcedTranscode = false,
    this.playbackInfoMs = 0,
  }) : error = '';

  const EmbyStreamResolution.failed(this.error)
      : url = '',
        mediaSourceId = null,
        isHls = false,
        mediaSource = null,
        forcedTranscode = false,
        playbackInfoMs = 0;

  final String url;
  final String? mediaSourceId;
  final bool isHls;
  final EmbyMediaSource? mediaSource;
  final String error;

  /// 这一次是用户明确要求「始终转码」，不是探测失败后的回落。
  ///
  /// 播放器的媒体信息面板要区分这两件事：一个是「你的设置」，一个是
  /// 「服务器只能这么给」，用户看到的解释完全不同。
  final bool forcedTranscode;

  /// PlaybackInfo 这一步花了多久（毫秒）。命中详情页预取缓存时接近 0，
  /// 秒播日志靠它区分「冷启动」和「预取命中」。
  final int playbackInfoMs;

  bool get isOk => url.isNotEmpty;

  /// 面板上那一行「直连 / 转码」。
  String get modeLabel => isHls
      ? (forcedTranscode ? '服务器转码（已强制）' : '服务器转码')
      : '原盘直连';
}

/// 把「这一集怎么播」这件事收敛到一处。
///
/// 以前这段逻辑散在 `VideoPageController` 里，Emby 换成独立播放器后两边都要用，
/// 所以抽出来。顺序由「转码与串流」页的设置决定：
///
///   * 自动（默认）：直连（带真实媒体源 id）→ 直连（不带）→ 转码；
///   * 直连：只试两条直连，都不通就报错，绝不偷偷降级成转码；
///   * 转码：直接走 HLS，并按画质上限压码率。
///
/// 秒播改造后，探测（probe）不再挡在起播前面：只要 PlaybackInfo 拿到了
/// 真实媒体源，就直接把首选地址交给 mpv——旧逻辑每条候选地址都要先发一个
/// Range 请求等它回话，海外服务器一个 RTT 就是几百毫秒到几秒，HLS 探测
/// 还会白白把服务端的转码会话拉起来。直连真打不开时，播放器会在首帧前
/// 收到引擎错误并自动回落到转码重试（见 EmbyPlayerController）。
/// 探测只保留在 PlaybackInfo 失败的诊断路径：那时地址是猜的，
/// 先探一下才能把服务端那句错误翻成人话，而不是黑屏。
class EmbyStreamResolver {
  const EmbyStreamResolver._();

  static Future<EmbyStreamResolution> resolve({
    required EmbyClient client,
    required String itemId,
    required String userId,
    bool preferDirect = true,
    EmbyStreamMode? mode,
    int? maxBitrateMbps,
  }) async {
    final stopwatch = Stopwatch()..start();
    // consume: 这是真正的起播，命中详情页/下一集预取的缓存后摘掉它，
    // 下次再播同一集重新问服务端。
    final mediaSource = await client.fetchPlaybackInfo(
      itemId: itemId,
      userId: userId,
      consume: true,
    );
    final playbackInfoMs = stopwatch.elapsedMilliseconds;
    final mediaSourceId = mediaSource?.id;
    final streamMode = mode ?? EmbyStreamPrefs.mode;
    final mbps = maxBitrateMbps ?? EmbyStreamPrefs.bitrateMbps;
    final bitrateBps = mbps <= 0 ? 0 : mbps * 1000 * 1000;

    _Attempt direct({required bool withSourceId}) => _Attempt(
          client.directStreamUrl(
            itemId,
            mediaSourceId: withSourceId ? mediaSourceId : null,
          ),
        );
    _Attempt hls() => _Attempt(
          client.hlsStreamUrl(
            itemId,
            mediaSourceId: mediaSourceId,
            maxBitrateBps: bitrateBps,
          ),
          hls: true,
        );

    // 首选顺序与旧逻辑一致，只是「试」的方式变了。
    final attempts = <_Attempt>[];
    switch (streamMode) {
      case EmbyStreamMode.direct:
        attempts.add(direct(withSourceId: true));
        if (mediaSourceId != null && mediaSourceId.isNotEmpty) {
          attempts.add(direct(withSourceId: false));
        }
      case EmbyStreamMode.transcode:
        attempts.add(hls());
      case EmbyStreamMode.auto:
        if (preferDirect) {
          attempts.add(direct(withSourceId: true));
          if (mediaSourceId != null && mediaSourceId.isNotEmpty) {
            attempts.add(direct(withSourceId: false));
          }
          attempts.add(hls());
        } else {
          attempts.add(hls());
          attempts.add(direct(withSourceId: true));
        }
    }

    EmbyStreamResolution ok(_Attempt attempt) => EmbyStreamResolution(
          url: attempt.url,
          mediaSourceId: mediaSourceId,
          isHls: attempt.hls,
          mediaSource: mediaSource,
          forcedTranscode:
              attempt.hls && streamMode == EmbyStreamMode.transcode,
          playbackInfoMs: playbackInfoMs,
        );

    if (mediaSource != null) {
      // 服务端已经确认了这个媒体源（还带了 mpv 的直连能力声明），
      // 不再探测，直接起播。首帧前失败由播放器回落转码。
      KazumiLogger().d(
        'EmbyStreamResolver: trust playback info '
        '(${attempts.first.hls ? "hls" : "direct"}, '
        'supportsDirectPlay=${mediaSource.supportsDirectPlay}, '
        'container=${mediaSource.container}), skip probe',
      );
      return ok(attempts.first);
    }

    // PlaybackInfo 没拿到：地址是拼的，先探测再起播，把 4xx 的原因
    // 翻成人话。直连候选并行探（旧逻辑串行等，一条卡 12 秒全卡住），
    // 都不行再探转码——探 HLS 会拉起服务端转码会话，能不探就不探。
    final directAttempts = attempts.where((a) => !a.hls).toList();
    final hlsAttempts = attempts.where((a) => a.hls).toList();
    String lastError = '';

    Future<_Attempt?> probeGroup(List<_Attempt> group) async {
      if (group.isEmpty) return null;
      final probes =
          await Future.wait([for (final a in group) client.probeStream(a.url)]);
      for (var i = 0; i < group.length; i++) {
        if (probes[i].isOk) return group[i];
        lastError = probes[i].userMessage;
        KazumiLogger().w(
          'EmbyStreamResolver: probe failed '
          '(${group[i].hls ? "hls" : "direct"}) -> $lastError',
        );
      }
      return null;
    }

    // 保持首选顺序：自动+优先转码时先探 HLS，否则先探直连。
    final groups = (streamMode == EmbyStreamMode.auto && !preferDirect)
        ? [hlsAttempts, directAttempts]
        : [directAttempts, hlsAttempts];
    for (final group in groups) {
      final hit = await probeGroup(group);
      if (hit != null) return ok(hit);
    }

    // 强制直连失败时给一句能指导下一步的话，而不是把服务端原文丢出去。
    if (streamMode == EmbyStreamMode.direct) {
      return EmbyStreamResolution.failed(
        lastError.isEmpty
            ? '服务器不给原盘直连。到「转码与串流」里把方式改成自动或转码再试'
            : '原盘直连失败：$lastError。可以到「转码与串流」里改成转码试试',
      );
    }
    return EmbyStreamResolution.failed(
      lastError.isEmpty ? '无法播放这一集' : lastError,
    );
  }
}

class _Attempt {
  const _Attempt(this.url, {this.hls = false});

  final String url;
  final bool hls;
}
