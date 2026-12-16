import 'package:XL/modules/emby/emby_models.dart';
import 'package:XL/modules/emby/emby_urls.dart';
import 'package:XL/request/clients/emby_client.dart';
import 'package:XL/services/emby/emby_stream_prefs.dart';
import 'package:XL/services/logging/logger.dart';

/// 一条候选出流地址。回退链按顺序逐条试。
class EmbyStreamAttempt {
  const EmbyStreamAttempt(this.url, {this.hls = false, this.label = ''});

  final String url;
  final bool hls;

  /// server-direct / hand-direct / server-transcode / hand-hls，日志用。
  final String label;
}

/// 一条真正能出流的地址 + 后续回退候选。
class EmbyStreamResolution {
  const EmbyStreamResolution({
    required this.url,
    required this.mediaSourceId,
    required this.isHls,
    required this.mediaSource,
    this.forcedTranscode = false,
    this.playbackInfoMs = 0,
    this.fallbacks = const [],
  }) : error = '';

  const EmbyStreamResolution.failed(this.error)
    : url = '',
      mediaSourceId = null,
      isHls = false,
      mediaSource = null,
      forcedTranscode = false,
      playbackInfoMs = 0,
      fallbacks = const [];

  final String url;
  final String? mediaSourceId;
  final bool isHls;
  final EmbyMediaSource? mediaSource;
  final String error;
  final bool forcedTranscode;
  final int playbackInfoMs;

  /// 首选失败后依次试的候选（不含首选本身）。
  final List<EmbyStreamAttempt> fallbacks;

  String? get playSessionId => mediaSource?.playSessionId;

  bool get isOk => url.isNotEmpty;

  String get modeLabel =>
      isHls ? (forcedTranscode ? '服务器转码（已强制）' : '服务器转码') : '原盘直连';
}

/// 把「这一集怎么播」收敛到一处（自研照 Plezy 的协商逻辑）：
/// 先 PlaybackInfo 协商，优先服务端给的 DirectStreamUrl/TranscodingUrl，
/// 手拼地址只兜底；尊重 SupportsDirectPlay/DirectStream——服务端说
/// 不能直连时转码排前面。候选全列出来交给播放器逐条回退。
class EmbyStreamResolver {
  const EmbyStreamResolver._();

  /// 纯函数候选构建，单测覆盖决策顺序。
  static List<EmbyStreamAttempt> buildAttempts({
    required String serverUrl,
    required String itemId,
    String? accessToken,
    String? deviceId,
    bool isJellyfin = false,
    EmbyMediaSource? source,
    required EmbyStreamMode mode,
    bool preferDirect = true,
    int bitrateBps = 0,
    int? startTimeTicks,
    int? audioStreamIndex,
    int? subtitleStreamIndex,
  }) {
    final mediaSourceId = source?.id;
    final playSessionId = source?.playSessionId;

    EmbyStreamAttempt? serverDirect() {
      final raw = source?.directStreamUrl?.trim() ?? '';
      if (raw.isEmpty) return null;
      return EmbyStreamAttempt(
        embyAbsoluteUrl(
          serverUrl: serverUrl,
          relativeOrAbsolute: raw,
          accessToken: accessToken,
        ),
        label: 'server-direct',
      );
    }

    EmbyStreamAttempt handDirect({required bool withSourceId}) =>
        EmbyStreamAttempt(
          embyDirectStreamUrl(
            serverUrl: serverUrl,
            itemId: itemId,
            accessToken: accessToken,
            mediaSourceId: withSourceId ? mediaSourceId : null,
            container: source?.container,
            deviceId: deviceId,
            playSessionId: playSessionId,
          ),
          label: withSourceId ? 'hand-direct' : 'hand-direct-noid',
        );

    EmbyStreamAttempt? serverTranscode() {
      final raw = source?.transcodingUrl?.trim() ?? '';
      if (raw.isEmpty) return null;
      return EmbyStreamAttempt(
        embyAbsoluteUrl(
          serverUrl: serverUrl,
          relativeOrAbsolute: raw,
          accessToken: accessToken,
        ),
        hls: true,
        label: 'server-transcode',
      );
    }

    EmbyStreamAttempt handHls() => EmbyStreamAttempt(
      embyHlsStreamUrl(
        serverUrl: serverUrl,
        itemId: itemId,
        accessToken: accessToken,
        mediaSourceId: mediaSourceId,
        maxBitrateBps: bitrateBps,
        playSessionId: playSessionId,
        startTimeTicks: startTimeTicks,
        audioStreamIndex: audioStreamIndex,
        subtitleStreamIndex: subtitleStreamIndex,
        deviceId: deviceId,
        isJellyfin: isJellyfin,
      ),
      hls: true,
      label: 'hand-hls',
    );

    List<EmbyStreamAttempt> directGroup() => [
      if (serverDirect() != null) serverDirect()!,
      handDirect(withSourceId: true),
      if (mediaSourceId != null && mediaSourceId.isNotEmpty)
        handDirect(withSourceId: false),
    ];

    List<EmbyStreamAttempt> transcodeGroup() => [
      if (serverTranscode() != null) serverTranscode()!,
      handHls(),
    ];

    final List<EmbyStreamAttempt> ordered;
    switch (mode) {
      case EmbyStreamMode.direct:
        ordered = directGroup();
      case EmbyStreamMode.transcode:
        ordered = transcodeGroup();
      case EmbyStreamMode.auto:
        // 服务端明确说不能直连/直流，或源码率超过用户上限：转码优先。
        final serverRefusesDirect =
            source != null &&
            !source.supportsDirectPlay &&
            !source.supportsDirectStream;
        final overBitrateCap =
            bitrateBps > 0 && (source?.bitrate ?? 0) > bitrateBps;
        if (!preferDirect || serverRefusesDirect || overBitrateCap) {
          ordered = [...transcodeGroup(), ...directGroup()];
        } else {
          ordered = [...directGroup(), ...transcodeGroup()];
        }
    }

    final seen = <String>{};
    return [
      for (final a in ordered)
        if (a.url.isNotEmpty && seen.add(a.url)) a,
    ];
  }

  static Future<EmbyStreamResolution> resolve({
    required EmbyClient client,
    required String itemId,
    required String userId,
    bool preferDirect = true,
    EmbyStreamMode? mode,
    int? maxBitrateMbps,
    String? mediaSourceId,
    int? startTimeTicks,
    int? audioStreamIndex,
    int? subtitleStreamIndex,
  }) async {
    final stopwatch = Stopwatch()..start();
    final streamMode = mode ?? EmbyStreamPrefs.mode;
    final mbps = maxBitrateMbps ?? EmbyStreamPrefs.bitrateMbps;
    final bitrateBps = mbps <= 0 ? 0 : mbps * 1000 * 1000;

    final source = await client.fetchPlaybackInfo(
      itemId: itemId,
      userId: userId,
      consume: true,
      mediaSourceId: mediaSourceId,
      startTimeTicks: startTimeTicks,
      audioStreamIndex: audioStreamIndex,
      subtitleStreamIndex: subtitleStreamIndex,
      // 限码率时把上限报给服务端，它给的 TranscodingUrl 才带对参数；
      // 原画不限时不传，免得服务端判不支持直连。
      maxBitrateBps: streamMode == EmbyStreamMode.direct ? 0 : bitrateBps,
      enableDirectPlay: streamMode != EmbyStreamMode.transcode,
      enableDirectStream: streamMode != EmbyStreamMode.transcode,
      enableTranscoding: streamMode != EmbyStreamMode.direct,
    );
    final playbackInfoMs = stopwatch.elapsedMilliseconds;

    final attempts = buildAttempts(
      serverUrl: client.serverUrl,
      itemId: itemId,
      accessToken: client.accessToken,
      deviceId: client.deviceId,
      isJellyfin: client.isJellyfin,
      source: source,
      mode: streamMode,
      preferDirect: preferDirect,
      bitrateBps: bitrateBps,
      startTimeTicks: startTimeTicks,
      audioStreamIndex: audioStreamIndex,
      subtitleStreamIndex: subtitleStreamIndex,
    );

    EmbyStreamResolution ok(EmbyStreamAttempt attempt) {
      final rest = attempts.where((a) => a.url != attempt.url).toList();
      return EmbyStreamResolution(
        url: attempt.url,
        mediaSourceId: source?.id,
        isHls: attempt.hls,
        mediaSource: source,
        forcedTranscode: attempt.hls && streamMode == EmbyStreamMode.transcode,
        playbackInfoMs: playbackInfoMs,
        fallbacks: rest,
      );
    }

    if (source != null) {
      KazumiLogger().d(
        'EmbyStreamResolver: negotiated '
        'first=${attempts.first.label} '
        'supportsDirectPlay=${source.supportsDirectPlay} '
        'supportsDirectStream=${source.supportsDirectStream} '
        'container=${source.container} '
        'session=${source.playSessionId != null}',
      );
      return ok(attempts.first);
    }

    // PlaybackInfo 没拿到：地址是拼的，先探测再起播，把 4xx 原因翻成人话。
    // 按候选顺序逐条探（HLS 探会拉起转码会话，排在直连后面自然少探）。
    String lastError = '';
    for (final attempt in attempts) {
      final probe = await client.probeStream(attempt.url);
      if (probe.isOk) return ok(attempt);
      lastError = probe.userMessage;
      KazumiLogger().w(
        'EmbyStreamResolver: probe failed (${attempt.label}) -> $lastError',
      );
      // 强制直连模式只有直连候选，探完即报错，不偷偷转码。
    }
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
