/// Emby 各种地址的拼接。
///
/// 单独一个文件、不依赖 Flutter，是为了能用 `dart tool/emby_url_probe.dart`
/// 直接跑：播放地址拼错一个 `?` 或漏了 `api_key`，表现出来就是"点开一片黑"，
/// 在沙箱里没法靠跑起来发现。
library;

/// 查询串拼接：自己决定用 `?` 还是 `&`，别让调用方手写。
String _withQuery(String base, List<String> params) {
  final meaningful = params.where((p) => p.isNotEmpty).toList();
  if (meaningful.isEmpty) return base;
  final separator = base.contains('?') ? '&' : '?';
  return '$base$separator${meaningful.join('&')}';
}

String _enc(String v) => Uri.encodeQueryComponent(v);

String _tokenParam(String? accessToken) =>
    accessToken == null || accessToken.isEmpty
    ? ''
    : 'api_key=${_enc(accessToken)}';

/// `MediaSourceId` 只在拿到真实媒体源 id 时才写。
///
/// 这里踩过一个能把整块功能判死刑的坑：早期版本把条目 id 当成媒体源 id
/// 硬拼进去（`MediaSourceId=$itemId`）。Emby 4.9 之后媒体源 id 变成了
/// `mediasource_<itemId>` 这种带前缀的形式，服务端对不上就直接
/// **HTTP 400 `Value cannot be null. (Parameter 'mediaSource')`**——
/// 直连和 HLS 两条路一起死，播放器拿到的是一段纯文本错误，用户看到的就是黑屏。
///
/// 现在的策略：先问 `PlaybackInfo` 要真实 id；要不到就**整个参数不写**。
/// 实测不写时服务端会自己挑唯一媒体源，同样能出 206。
String _mediaSourceParam(String? mediaSourceId) =>
    mediaSourceId == null || mediaSourceId.isEmpty
    ? ''
    : 'MediaSourceId=${_enc(mediaSourceId)}';

/// 封面 / 剧照。
///
/// `tag` 一定要带上：Emby 拿它做缓存键，不带的话每次请求都会重新生成缩略图，
/// 一个几十集的列表滚起来服务端会很难受。
String embyImageUrl({
  required String serverUrl,
  required String itemId,
  String? accessToken,
  int maxHeight = 400,
  String? tag,
  String type = 'Primary',
}) {
  final base = '$serverUrl/Items/$itemId/Images/$type';
  return _withQuery(base, [
    'maxHeight=$maxHeight',
    'quality=90',
    if (tag != null && tag.isNotEmpty) 'tag=${_enc(tag)}',
    _tokenParam(accessToken),
  ]);
}

/// 背景大图。详情页顶部的通栏主视觉用它，没有 backdrop 时调用方退回封面。
String embyBackdropUrl({
  required String serverUrl,
  required String itemId,
  String? accessToken,
  int maxWidth = 1600,
  String? tag,
  int index = 0,
}) {
  final base = '$serverUrl/Items/$itemId/Images/Backdrop/$index';
  return _withQuery(base, [
    'maxWidth=$maxWidth',
    'quality=85',
    if (tag != null && tag.isNotEmpty) 'tag=${_enc(tag)}',
    _tokenParam(accessToken),
  ]);
}

/// 标题 Logo 图（透明底片名字体图）。详情页 / 首页 hero 当标题用。
///
/// 按宽度限尺寸：Logo 是横图，`maxHeight` 会把宽图压得太小。
/// `tag` 同样要带，命中服务端缓存。
String embyLogoUrl({
  required String serverUrl,
  required String itemId,
  String? accessToken,
  int maxWidth = 900,
  String? tag,
}) {
  final base = '$serverUrl/Items/$itemId/Images/Logo';
  return _withQuery(base, [
    'maxWidth=$maxWidth',
    'quality=90',
    if (tag != null && tag.isNotEmpty) 'tag=${_enc(tag)}',
    _tokenParam(accessToken),
  ]);
}

/// 外挂字幕（含内封轨道的「流式」地址）。
///
/// Emby 的写法是 `/Videos/{id}/{mediaSourceId}/Subtitles/{index}/Stream.{ext}`，
/// 返回的就是一条可以直接喂给 mpv 的字幕文件。`codec` 是 MediaStream 上的
/// `Codec`（`subrip` / `ass` / `pgssub` …），Emby 对 `subrip` 会返回 `.srt`，
/// 所以这里做个映射，避免 `Stream.subrip` 这种不认的后缀。
String embySubtitleUrl({
  required String serverUrl,
  required String itemId,
  required int index,
  String? mediaSourceId,
  String? codec,
  String? accessToken,
}) {
  final source = (mediaSourceId != null && mediaSourceId.isNotEmpty)
      ? mediaSourceId
      : itemId;
  final base =
      '$serverUrl/Videos/$itemId/$source/Subtitles/$index/Stream.${_subtitleExt(codec)}';
  return _withQuery(base, [_tokenParam(accessToken)]);
}

String _subtitleExt(String? codec) => switch ((codec ?? '').toLowerCase()) {
  'subrip' || 'srt' => 'srt',
  'ass' || 'ssa' => 'ass',
  'webvtt' || 'vtt' => 'vtt',
  'mov_text' || 'mp4' => 'vtt',
  'pgssub' || 'pgs' || 'hdmv_pgs_subtitle' => 'sup',
  'dvdsub' || 'dvd_subtitle' => 'sub',
  final other when other.isNotEmpty => other,
  _ => 'srt',
};

/// 原盘直连：服务端不转码，mpv 自己解。绝大多数片源都该走这条。
///
/// 这是手拼兜底（服务端没给 DirectStreamUrl 时才用）：带容器扩展名
/// （`stream.mkv`）、DeviceId 与 PlaySessionId，参数全部编码——缺这些时
/// 买的账号常见 401/403（会话绑定 / WAF 校验）。
String embyDirectStreamUrl({
  required String serverUrl,
  required String itemId,
  String? accessToken,
  String? mediaSourceId,
  String? container,
  String? deviceId,
  String? playSessionId,
}) {
  final ext = (container ?? '').trim().toLowerCase();
  final safeExt = RegExp(r'^[a-z0-9]{2,5}$').hasMatch(ext) ? '.$ext' : '';
  final base = '$serverUrl/Videos/$itemId/stream$safeExt';
  return _withQuery(base, [
    'static=true',
    _mediaSourceParam(mediaSourceId),
    if (deviceId != null && deviceId.isNotEmpty) 'DeviceId=${_enc(deviceId)}',
    if (playSessionId != null && playSessionId.isNotEmpty)
      'PlaySessionId=${_enc(playSessionId)}',
    _tokenParam(accessToken),
  ]);
}

/// 转码兜底：让服务端出 HLS。mpv 解不了源编码、或者用户主动限制码率时才用。
///
/// [maxBitrateBps] 是「转码与串流」页里的画质上限，0 表示不限（服务端按
/// 自己的转码策略挑）。Emby 认的是比特每秒，UI 上填的是 Mbps，换算在调用方做。
///
/// 手拼兜底（服务端没给 TranscodingUrl 时）：Emby 的清单名是
/// `master.m3u8`，Jellyfin 是 `main.m3u8`，拼错必 404；PlaySessionId /
/// StartTimeTicks / 音轨字幕索引缺了，服务端可能拒绝或从头转。
String embyHlsStreamUrl({
  required String serverUrl,
  required String itemId,
  String? accessToken,
  String? mediaSourceId,
  int maxBitrateBps = 0,
  String? playSessionId,
  int? startTimeTicks,
  int? audioStreamIndex,
  int? subtitleStreamIndex,
  String? deviceId,
  bool isJellyfin = false,
}) {
  final base =
      '$serverUrl/Videos/$itemId/${isJellyfin ? 'main' : 'master'}.m3u8';
  return _withQuery(base, [
    _mediaSourceParam(mediaSourceId),
    if (deviceId != null && deviceId.isNotEmpty) 'DeviceId=${_enc(deviceId)}',
    if (playSessionId != null && playSessionId.isNotEmpty)
      'PlaySessionId=${_enc(playSessionId)}',
    if (startTimeTicks != null && startTimeTicks > 0)
      'StartTimeTicks=$startTimeTicks',
    if (audioStreamIndex != null) 'AudioStreamIndex=$audioStreamIndex',
    if (subtitleStreamIndex != null) 'SubtitleStreamIndex=$subtitleStreamIndex',
    'VideoCodec=h264',
    'AudioCodec=aac,mp3',
    'TranscodingMaxAudioChannels=2',
    'SegmentContainer=ts',
    if (maxBitrateBps > 0) ...[
      'MaxStreamingBitrate=$maxBitrateBps',
      'VideoBitrate=${maxBitrateBps > 1000000 ? maxBitrateBps - 384000 : maxBitrateBps}',
      'AudioBitrate=192000',
    ],
    _tokenParam(accessToken),
  ]);
}

/// 音频直连地址（歌曲 / 有声书）。
///
/// 音频条目不能走 `/Videos/{id}/stream`：Emby/Jellyfin 把音频放在
/// `/Audio/{id}/stream` 下，喂给影视地址会 404。`static=true` 是原文件
/// 直出，mpv 自己解（flac / m4b / mp3 都没问题），不让服务端转码。
String embyAudioStreamUrl({
  required String serverUrl,
  required String itemId,
  String? accessToken,
  String? mediaSourceId,
}) {
  final base = '$serverUrl/Audio/$itemId/stream';
  return _withQuery(base, [
    'static=true',
    _mediaSourceParam(mediaSourceId),
    _tokenParam(accessToken),
  ]);
}

/// 直播 HLS 地址。`liveStreamId` 来自 PlaybackInfo（AutoOpenLiveStream），
/// 不带它服务端不知道该把哪路调谐器输出推过来，通常直接 400。
String embyLiveHlsUrl({
  required String serverUrl,
  required String itemId,
  String? accessToken,
  String? mediaSourceId,
  String? liveStreamId,
}) {
  final base = '$serverUrl/Videos/$itemId/master.m3u8';
  return _withQuery(base, [
    _mediaSourceParam(mediaSourceId),
    if (liveStreamId != null && liveStreamId.isNotEmpty)
      'LiveStreamId=${_enc(liveStreamId)}',
    _tokenParam(accessToken),
  ]);
}

/// 把 PlaybackInfo 给的地址（TranscodingUrl / DirectStreamUrl）补成
/// 当前线路能用的完整地址，并补上 api_key（已带就不重复加）。
///
/// 三种形态都要处理：
///   * 相对路径 `/Videos/...`：拼当前 base；base 带路径前缀（反代
///     `host/ccemby.eu.org`）时前缀只出现一次，服务端已带前缀就不重复；
///   * 绝对地址但指向服务端内网/旧线路（路径是 /Videos|/Audio 出流）：
///     重写 scheme/host/port + 前缀到当前线路，否则换线/反代后必死；
///   * 其它绝对地址（STRM 外链等）：原样保留，**不补 token**——
///     外链 host 与服务器不一致时把 api_key 发过去等于泄漏凭据。
String embyAbsoluteUrl({
  required String serverUrl,
  required String relativeOrAbsolute,
  String? accessToken,
}) {
  var url = relativeOrAbsolute.trim();
  if (url.isEmpty) return '';
  final base = serverUrl.replaceAll(RegExp(r'/+$'), '');
  final baseUri = Uri.tryParse(base);
  final prefix = (baseUri?.path ?? '').replaceAll(RegExp(r'/+$'), '');

  String withPrefix(String path) {
    var p = path.startsWith('/') ? path : '/$path';
    if (prefix.isNotEmpty && p != prefix && !p.startsWith('$prefix/')) {
      p = '$prefix$p';
    }
    return p;
  }

  final parsed = Uri.tryParse(url);
  if (parsed != null && parsed.hasScheme && parsed.host.isNotEmpty) {
    // 只认 Emby 出流路径形态；外部 STRM 的 .m3u8 外链不能被重写到
    // 服务器 host 上（会把外链改坏，还可能带上 token）。
    final isStreamPath =
        parsed.path.contains('/Videos/') || parsed.path.contains('/Audio/');
    if (isStreamPath && baseUri != null && baseUri.host.isNotEmpty) {
      // 去掉服务端自带的前缀段再按当前 base 重拼，避免双前缀。
      var path = parsed.path;
      final videosAt = path.indexOf('/Videos/');
      final audioAt = path.indexOf('/Audio/');
      final cut = [
        videosAt,
        audioAt,
      ].where((i) => i > 0).fold<int>(-1, (a, b) => a < 0 || b < a ? b : a);
      if (cut > 0) path = path.substring(cut);
      final rebuilt = Uri(
        scheme: baseUri.scheme,
        userInfo: baseUri.userInfo,
        host: baseUri.host,
        port: baseUri.hasPort ? baseUri.port : null,
        path: withPrefix(path),
        query: parsed.query.isEmpty ? null : parsed.query,
      );
      url = rebuilt.toString();
    }
  } else {
    final qAt = url.indexOf('?');
    final path = qAt >= 0 ? url.substring(0, qAt) : url;
    final query = qAt >= 0 ? url.substring(qAt) : '';
    final origin = baseUri != null && baseUri.host.isNotEmpty
        ? '${baseUri.scheme}://${baseUri.authority}'
        : base;
    url = '$origin${withPrefix(path)}$query';
  }
  // token 只发给服务器自己的 host：重写过的出流地址 host 已是当前线路，
  // 相对地址拼完也是；外链（STRM/directUrl）host 不一致就不补。
  final finalUri = Uri.tryParse(url);
  final sameHost =
      finalUri != null &&
      baseUri != null &&
      finalUri.host.isNotEmpty &&
      finalUri.host.toLowerCase() == baseUri.host.toLowerCase();
  if (sameHost &&
      accessToken != null &&
      accessToken.isNotEmpty &&
      !url.contains('api_key=') &&
      !url.contains('ApiKey=')) {
    url = _withQuery(url, [_tokenParam(accessToken)]);
  }
  return url;
}

/// 日志脱敏：播放地址里的 api_key / token 不许进日志。
String embyRedactUrl(String url) => url
    .replaceAll(RegExp(r'([?&](?:api_key|ApiKey|token)=)[^&]*'), r'$1***')
    .replaceAll(RegExp(r'(Token=")[^"]*'), r'$1***');
