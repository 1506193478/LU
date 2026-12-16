/// Emby / Jellyfin 服务端配置与媒体条目模型。
///
/// 没有用 Hive TypeAdapter：新增 adapter 要占 typeId 并重新生成 .g.dart，
/// 而服务器配置是低频小数据，整份 JSON 塞进一个 String 设置项更省事，
/// 以后加字段只要在 fromJson 里给默认值，不用动存储 schema。
class EmbyServer {
  const EmbyServer({
    required this.id,
    required this.name,
    required this.url,
    required this.userId,
    required this.userName,
    required this.accessToken,
    this.allowBadCertificate = false,
    this.backupUrls = const <String>[],
  });

  /// 本地生成的稳定标识，用于去重和"当前选中服务器"。
  final String id;

  /// 显示名，默认取服务器 host。
  final String name;

  /// 规范化后的基址：无尾斜杠，不含 /web/index.html 之类的界面路径。
  final String url;

  final String userId;
  final String userName;
  final String accessToken;

  /// 局域网自签证书的服务器要开这个，否则 dio 直接拒连。
  final bool allowBadCertificate;

  /// 备用线路的基址（主线路 [url] 连不上时按顺序顶上去）。
  ///
  /// 只存拼好的 base url，线路的名字/备注在 `LuVaultServer.backupLines`
  /// 里，两边用同一个 server id 关联。
  final List<String> backupUrls;

  /// 写进 [PlaybackHistoryIdentity.pluginName] 的适配器名。
  ///
  /// 历史按 adapterName 分档（`History.key => scopedKey(adapterName, ...)`），
  /// 所以用 `emby:<host:port>` 就能让 Emby 记录和插件记录互不覆盖。
  String get adapterName {
    final authority = Uri.tryParse(url)?.authority;
    return 'emby:${authority == null || authority.isEmpty ? id : authority}';
  }

  EmbyServer copyWith({
    String? id,
    String? name,
    String? url,
    String? userId,
    String? userName,
    String? accessToken,
    bool? allowBadCertificate,
    List<String>? backupUrls,
  }) {
    return EmbyServer(
      id: id ?? this.id,
      name: name ?? this.name,
      url: url ?? this.url,
      userId: userId ?? this.userId,
      userName: userName ?? this.userName,
      accessToken: accessToken ?? this.accessToken,
      allowBadCertificate: allowBadCertificate ?? this.allowBadCertificate,
      backupUrls: backupUrls ?? this.backupUrls,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'url': url,
    'userId': userId,
    'userName': userName,
    'accessToken': accessToken,
    'allowBadCertificate': allowBadCertificate,
    'backupUrls': backupUrls,
  };

  /// 落 Hive 的 JSON：默认不带 accessToken（token 在安全存储里，
  /// 见 SecretStore.embyTokenKey）。仅当安全存储不可用时才
  /// [includeToken] 回退明文，避免凭据丢失。
  Map<String, dynamic> toStorageJson({bool includeToken = false}) => {
    ...toJson(),
    if (!includeToken) 'accessToken': '',
  };

  factory EmbyServer.fromJson(Map<String, dynamic> json) => EmbyServer(
    id: json['id']?.toString() ?? '',
    name: json['name']?.toString() ?? '',
    url: json['url']?.toString() ?? '',
    userId: json['userId']?.toString() ?? '',
    userName: json['userName']?.toString() ?? '',
    accessToken: json['accessToken']?.toString() ?? '',
    allowBadCertificate: json['allowBadCertificate'] == true,
    backupUrls: [
      for (final item in (json['backupUrls'] is List ? json['backupUrls'] as List : const []))
        if (item?.toString().trim().isNotEmpty ?? false) item.toString(),
    ],
  );
}

/// 媒体库（Emby 里叫 View）。`collectionType` 决定怎么取内容。
class EmbyLibrary {
  const EmbyLibrary({
    required this.id,
    required this.name,
    required this.collectionType,
    this.imageTag,
  });

  final String id;
  final String name;

  /// `movies` / `tvshows` / `music` / `boxsets` / `livetv` /
  /// `audiobooks` / `books` / `playlists` …，可能为空。
  final String collectionType;
  final String? imageTag;

  String get normalizedCollectionType =>
      collectionType.toLowerCase().replaceAll(RegExp(r'[^a-z]'), '');

  String get _nameHint => name.toLowerCase();
  bool get _typeUnknown =>
      normalizedCollectionType.isEmpty ||
      normalizedCollectionType == 'mixed' ||
      normalizedCollectionType == 'folders' ||
      normalizedCollectionType == 'homevideos';

  bool get isLiveTv =>
      normalizedCollectionType == 'livetv' ||
      (_typeUnknown &&
          (_nameHint.contains('直播') || _nameHint.contains('live tv')));
  bool get isMusic =>
      normalizedCollectionType == 'music' ||
      (_typeUnknown && (_nameHint.contains('音乐') || _nameHint == 'music'));
  bool get isAudiobooks =>
      normalizedCollectionType == 'audiobooks' ||
      normalizedCollectionType == 'audiobook' ||
      (_typeUnknown &&
          (_nameHint.contains('有声') || _nameHint.contains('audiobook')));
  bool get isBooks => normalizedCollectionType == 'books';
  bool get isPlaylists => normalizedCollectionType == 'playlists';

  /// 不是影视库、要用专用页面打开的库（直播 / 音乐 / 有声书 / 书籍）。
  bool get isMediaKindLibrary => isLiveTv || isMusic || isAudiobooks || isBooks;

  factory EmbyLibrary.fromJson(Map<String, dynamic> json) => EmbyLibrary(
    id: json['Id']?.toString() ?? '',
    name: json['Name']?.toString() ?? '',
    // Some Emby-compatible servers put the real kind only in
    // OriginalCollectionType; Jellyfin/Emby views use CollectionType.
    collectionType:
        (json['CollectionType'] ?? json['OriginalCollectionType'] ?? '')
            .toString(),
    imageTag: _imageTagOf(json),
  );
}

/// 服务器内容统计（`/Items/Counts`），媒体库页统计条用。
class EmbyItemCounts {
  const EmbyItemCounts({
    this.movies = 0,
    this.series = 0,
    this.episodes = 0,
    this.songs = 0,
    this.albums = 0,
    this.artists = 0,
  });

  final int movies;
  final int series;
  final int episodes;
  final int songs;
  final int albums;
  final int artists;

  factory EmbyItemCounts.fromJson(Map<String, dynamic> json) => EmbyItemCounts(
    movies: (json['MovieCount'] as num?)?.toInt() ?? 0,
    series: (json['SeriesCount'] as num?)?.toInt() ?? 0,
    episodes: (json['EpisodeCount'] as num?)?.toInt() ?? 0,
    songs: (json['SongCount'] as num?)?.toInt() ?? 0,
    albums: (json['AlbumCount'] as num?)?.toInt() ?? 0,
    artists: (json['ArtistCount'] as num?)?.toInt() ?? 0,
  );
}

/// 媒体条目：剧集（Series）、电影（Movie）、单集（Episode）都用它。
class EmbyItem {
  const EmbyItem({
    required this.id,
    required this.name,
    required this.type,
    this.seriesId,
    this.seriesName,
    this.indexNumber,
    this.parentIndexNumber,
    this.productionYear,
    this.overview,
    this.communityRating,
    this.primaryImageTag,
    this.backdropImageTag,
    this.logoImageTag,
    this.parentLogoItemId,
    this.parentLogoImageTag,
    this.premiereDate,
    this.people = const [],
    this.mediaSources = const [],
    this.remoteTrailerUrl,
    this.runTimeTicks,
    this.genres = const [],
    this.officialRating,
    this.played = false,
    this.playbackPositionTicks,
    this.isFavorite = false,
    this.childCount,
    this.directUrl,
    this.album,
    this.albumId,
    this.albumArtist,
    this.artists = const [],
    this.parentId,
    this.channelNumber,
    this.currentProgram,
    this.chapters = const [],
    this.providerIds = const {},
    this.mediaType,
    this.collectionType,
    this.tags = const [],
    this.tagline,
    this.backdropTags = const [],
  });

  /// 直接可播的地址（本地文件、相册视频、网络链接、网盘直链）。
  ///
  /// 这不是 Emby 返回的字段，只在本地构造条目时填。填了它，播放器就跳过
  /// 服务端的 PlaybackInfo 解析，直接拿这个地址起播。
  final String? directUrl;

  final String id;
  final String name;

  /// `Series` / `Movie` / `Episode` / `Season` / `Video` …
  final String type;
  final String? seriesId;

  /// 所属剧名（Episode 才有），列表里做副标题用。
  final String? seriesName;

  /// 集号（Episode 才有）。
  final int? indexNumber;

  /// 季号（Episode 才有）。
  final int? parentIndexNumber;
  final int? productionYear;
  final String? overview;
  final double? communityRating;
  final String? primaryImageTag;

  /// 背景大图。详情页主视觉用，没有时退回封面。
  final String? backdropImageTag;
  final String? tagline;
  final List<String> backdropTags;

  /// 标题 Logo 图（`ImageTags.Logo`，透明底的片名字体图）。
  ///
  /// 详情页 / 首页 hero 拿它当标题，缺失时退回排版文字。
  /// 注意：只有请求时 `EnableImageTypes` 带了 `Logo` 服务端才会回这个
  /// tag，没带时这里是 null 并不代表服务端没有 Logo 图（自动刮削的
  /// 缺失判定因此只看带了 Logo 的首页数据）。
  final String? logoImageTag;

  /// 父级（剧集）的 Logo 图。单集自己通常没有 Logo，详情页拿剧的顶。
  final String? parentLogoItemId;
  final String? parentLogoImageTag;

  /// 首播 / 上映日期（`PremiereDate`）。meta 行的「日期」用它，
  /// 没有时退回 [productionYear]。
  final DateTime? premiereDate;

  /// 演职员（`People`）。只有详情请求带 `Fields=People` 时才有，
  /// 列表数据里是空的。
  final List<EmbyPerson> people;

  /// 媒体源摘要（`MediaSources`，含每条流的编码/分辨率/HDR 等）。
  ///
  /// 徽标系统的数据来源。列表请求不带这个字段（太重），详情和
  /// 单集列表带了才有；播放链路仍然以 `PlaybackInfo` 为准，
  /// 这里只做展示。
  final List<EmbyMediaSource> mediaSources;

  /// 预告片外链（`RemoteTrailers` 的第一条，通常是 YouTube）。
  final String? remoteTrailerUrl;

  /// Emby 的时长单位是 100 纳秒一格。
  final int? runTimeTicks;

  final List<String> genres;

  /// 分级，例如 `US-13`、`JP-15`。
  final String? officialRating;

  /// 服务端记录的「已看完」。
  final bool played;

  /// 服务端记录的播放进度（100 纳秒一格）。续播就靠它。
  final int? playbackPositionTicks;

  final bool isFavorite;

  /// 季/剧下的子项数量（Series 返回集数，Season 返回集数）。
  final int? childCount;

  /// 所属专辑名（Audio 才有）。
  final String? album;
  final String? albumId;

  /// 专辑艺人（MusicAlbum / Audio 才有）。
  final String? albumArtist;

  /// 演唱者列表（Audio / MusicAlbum 才有）。
  final List<String> artists;

  /// 父条目 id（专辑里的歌、有声书分段等）。
  final String? parentId;

  /// 频道号（TvChannel 才有，服务端是字符串如 `CCTV-1` 或 `101`）。
  final String? channelNumber;

  /// 当前正在播的节目（TvChannel 且请求带 AddCurrentProgram 时才有）。
  final EmbyProgram? currentProgram;

  /// 章节标记（有声书 / 长音频详情才有，列表接口一般不带）。
  final List<EmbyChapter> chapters;

  /// 有没有可用的标题 Logo（自己的或父剧的），以及该拿哪个条目 id 取图。
  bool get hasLogo =>
      (logoImageTag?.isNotEmpty ?? false) ||
      (parentLogoImageTag?.isNotEmpty ?? false);

  String get logoItemId =>
      (logoImageTag?.isNotEmpty ?? false) ? id : (parentLogoItemId ?? id);

  String? get effectiveLogoTag =>
      (logoImageTag?.isNotEmpty ?? false) ? logoImageTag : parentLogoImageTag;

  /// 外部元数据 id（`Tmdb` / `Imdb` / `Tvdb`…），服务端刮削后才有。
  /// 发现页靠它把 TMDB 条目和库内条目精确对上；没有时退回标题+年份匹配。
  final Map<String, String> providerIds;

  /// `Audio` / `Video` / `Book` …; radio channels are live channels whose
  /// media type is audio on many servers.
  final String? mediaType;

  /// Library kind copied onto some items. Newer Emby represents an
  /// audiobook as a MusicAlbum in an `audiobooks` collection.
  final String? collectionType;
  final List<String> tags;

  int? get tmdbId => int.tryParse(providerIds['Tmdb'] ?? '');

  bool get isSeries => type == 'Series';
  bool get isMovie => type == 'Movie';
  bool get isEpisode => type == 'Episode';
  bool get isSeason => type == 'Season';
  bool get isLiveChannel => type == 'TvChannel' || type == 'LiveTvChannel';
  bool get isMusicAlbum => type == 'MusicAlbum';
  bool get isMusicArtist => type == 'MusicArtist';
  bool get isSong => type == 'Audio';
  bool get isAudioBook =>
      type == 'AudioBook' ||
      (type == 'MusicAlbum' &&
          (collectionType ?? '').toLowerCase() == 'audiobooks');
  bool get isBook => type == 'Book';
  bool get isPlaylist => type == 'Playlist';

  /// 能直接起播的影视条目（电影 / 单集 / 散装视频）。
  bool get isPlayable =>
      type == 'Movie' || type == 'Episode' || type == 'Video';

  /// 能用音频播放器直接起播的条目（歌曲 / 有声书）。
  bool get isAudioPlayable => isSong || isAudioBook;

  /// 点开是列表而不是直接播放的音频容器（专辑 / 歌手 / 歌单）。
  bool get isAudioContainer => isMusicAlbum || isMusicArtist || isPlaylist;

  /// 艺人展示串：演唱者优先，退回专辑艺人。
  String get artistLine {
    if (artists.isNotEmpty) return artists.join(' / ');
    return albumArtist?.trim() ?? '';
  }

  EmbyItem copyWith({
    String? directUrl,
    bool clearDirectUrl = false,
    int? playbackPositionTicks,
    bool clearPlaybackPosition = false,
    List<EmbyChapter>? chapters,
  }) {
    return EmbyItem(
      id: id,
      name: name,
      type: type,
      seriesId: seriesId,
      seriesName: seriesName,
      indexNumber: indexNumber,
      parentIndexNumber: parentIndexNumber,
      productionYear: productionYear,
      overview: overview,
      communityRating: communityRating,
      primaryImageTag: primaryImageTag,
      backdropImageTag: backdropImageTag,
      tagline: tagline,
      backdropTags: backdropTags,
      runTimeTicks: runTimeTicks,
      genres: genres,
      officialRating: officialRating,
      played: played,
      playbackPositionTicks: clearPlaybackPosition
          ? null
          : (playbackPositionTicks ?? this.playbackPositionTicks),
      isFavorite: isFavorite,
      childCount: childCount,
      directUrl: clearDirectUrl ? null : (directUrl ?? this.directUrl),
      album: album,
      albumId: albumId,
      albumArtist: albumArtist,
      artists: artists,
      parentId: parentId,
      channelNumber: channelNumber,
      currentProgram: currentProgram,
      chapters: chapters ?? this.chapters,
      logoImageTag: logoImageTag,
      parentLogoItemId: parentLogoItemId,
      parentLogoImageTag: parentLogoImageTag,
      premiereDate: premiereDate,
      people: people,
      mediaSources: mediaSources,
      remoteTrailerUrl: remoteTrailerUrl,
      providerIds: providerIds,
      mediaType: mediaType,
      collectionType: collectionType,
      tags: tags,
    );
  }

  /// 详情页标题用的副标题，例如「2021 · 8.4 分」。
  String get metaLine {
    final parts = <String>[
      if (productionYear != null) '$productionYear',
      if (communityRating != null) '${communityRating!.toStringAsFixed(1)} 分',
    ];
    return parts.join(' · ');
  }

  Duration? get runTime {
    final ticks = runTimeTicks;
    if (ticks == null || ticks <= 0) return null;
    return Duration(microseconds: ticks ~/ 10);
  }

  /// 续播位置；没看过或已看完时返回 null。
  Duration? get resumePosition {
    final ticks = playbackPositionTicks;
    if (ticks == null || ticks <= 0) return null;
    return Duration(microseconds: ticks ~/ 10);
  }

  /// 观看进度 0~1，用于卡片底部的细进度条。
  double get watchedRatio {
    final total = runTimeTicks;
    final position = playbackPositionTicks;
    if (total == null || position == null || total <= 0) return 0;
    final ratio = position / total;
    if (ratio.isNaN) return 0;
    return ratio.clamp(0.0, 1.0);
  }

  /// 有进度但没看完——「继续观看」的判定条件。
  bool get isInProgress =>
      !played && watchedRatio > 0.01 && watchedRatio < 0.98;

  /// 卡片副标题：电影给年份，单集给「S01E03 · 剧名」。
  String get cardSubtitle {
    if (isEpisode) {
      final season = parentIndexNumber;
      final episode = indexNumber;
      final code = (season != null && episode != null)
          ? 'S${season.toString().padLeft(2, '0')}E${episode.toString().padLeft(2, '0')}'
          : '';
      final name = seriesName?.trim() ?? '';
      if (code.isEmpty) return name;
      return name.isEmpty ? code : '$code · $name';
    }
    if (isLiveChannel) {
      final program = currentProgram?.name.trim() ?? '';
      if (program.isNotEmpty) return program;
      final number = channelNumber?.trim() ?? '';
      return number.isEmpty ? '直播频道' : '频道 $number';
    }
    if (isSong || isAudioBook) {
      final parts = <String>[
        if (artistLine.isNotEmpty) artistLine,
        if ((album ?? '').trim().isNotEmpty && album!.trim() != name)
          album!.trim(),
      ];
      if (parts.isNotEmpty) return parts.join(' · ');
    }
    if (isMusicAlbum && artistLine.isNotEmpty) return artistLine;
    final year = productionYear;
    return year == null ? '' : '$year';
  }

  factory EmbyItem.fromJson(Map<String, dynamic> json) {
    final userData = json['UserData'];
    final genres = json['Genres'];
    final people = json['People'];
    final sources = json['MediaSources'];
    final trailers = json['RemoteTrailers'];
    return EmbyItem(
      id: json['Id']?.toString() ?? '',
      name: json['Name']?.toString() ?? '',
      type: json['Type']?.toString() ?? '',
      seriesId: json['SeriesId']?.toString(),
      seriesName: json['SeriesName']?.toString(),
      indexNumber: _intOrNull(json['IndexNumber']),
      parentIndexNumber: _intOrNull(json['ParentIndexNumber']),
      productionYear: _intOrNull(json['ProductionYear']),
      overview: json['Overview']?.toString(),
      communityRating: _doubleOrNull(json['CommunityRating']),
      primaryImageTag: _imageTagOf(json),
      backdropImageTag: _imageTagOf(json, type: 'Backdrop'),
      tagline:
          (json['Taglines'] is List && (json['Taglines'] as List).isNotEmpty)
          ? (json['Taglines'] as List).first.toString()
          : null,
      backdropTags: json['BackdropImageTags'] is List
          ? [for (final t in json['BackdropImageTags'] as List) t.toString()]
          : const [],
      logoImageTag: _imageTagOf(json, type: 'Logo'),
      parentLogoItemId: json['ParentLogoItemId']?.toString(),
      parentLogoImageTag: json['ParentLogoImageTag']?.toString(),
      premiereDate: DateTime.tryParse(json['PremiereDate']?.toString() ?? ''),
      people: people is List
          ? [
              for (final person in people)
                if (person is Map)
                  EmbyPerson.fromJson(Map<String, dynamic>.from(person)),
            ].where((person) => person.name.isNotEmpty).toList()
          : const [],
      mediaSources: sources is List
          ? [
              for (final source in sources)
                if (source is Map)
                  EmbyMediaSource.fromJson(Map<String, dynamic>.from(source)),
            ]
          : const [],
      remoteTrailerUrl: trailers is List && trailers.isNotEmpty
          ? (trailers.first is Map
                ? (trailers.first as Map)['Url']?.toString()
                : null)
          : null,
      runTimeTicks: _intOrNull(json['RunTimeTicks']),
      genres: genres is List
          ? [
              for (final g in genres) g.toString(),
            ].where((g) => g.isNotEmpty).toList()
          : const [],
      officialRating: json['OfficialRating']?.toString(),
      played: userData is Map && userData['Played'] == true,
      playbackPositionTicks: userData is Map
          ? _intOrNull(userData['PlaybackPositionTicks'])
          : null,
      isFavorite: userData is Map && userData['IsFavorite'] == true,
      childCount:
          _intOrNull(json['ChildCount']) ??
          _intOrNull(json['RecursiveItemCount']),
      album: json['Album']?.toString(),
      albumId: json['AlbumId']?.toString(),
      albumArtist: json['AlbumArtist']?.toString(),
      artists: _stringListOf(json['Artists']),
      parentId: json['ParentId']?.toString(),
      channelNumber: (json['ChannelNumber'] ?? json['Number'])?.toString(),
      currentProgram: json['CurrentProgram'] is Map
          ? EmbyProgram.fromJson(
              Map<String, dynamic>.from(json['CurrentProgram'] as Map),
            )
          : null,
      chapters: json['Chapters'] is List
          ? [
              for (final c in json['Chapters'] as List)
                if (c is Map)
                  EmbyChapter.fromJson(Map<String, dynamic>.from(c)),
            ]
          : const [],
      providerIds: json['ProviderIds'] is Map
          ? {
              for (final e in (json['ProviderIds'] as Map).entries)
                e.key.toString(): e.value.toString(),
            }
          : const {},
      mediaType: json['MediaType']?.toString(),
      collectionType: (json['CollectionType'] ?? json['OriginalCollectionType'])
          ?.toString(),
      tags: _stringListOf(json['Tags']),
    );
  }
}

List<String> _stringListOf(Object? value) {
  if (value is! List) return const [];
  return [
    for (final v in value)
      if (v != null && v.toString().trim().isNotEmpty) v.toString().trim(),
  ];
}

/// 直播节目单里的一档节目（`/LiveTv/Programs` 或频道的 CurrentProgram）。
class EmbyProgram {
  const EmbyProgram({
    required this.id,
    required this.name,
    this.channelId,
    this.overview,
    this.startDate,
    this.endDate,
  });

  final String id;
  final String name;
  final String? channelId;
  final String? overview;
  final DateTime? startDate;
  final DateTime? endDate;

  factory EmbyProgram.fromJson(Map<String, dynamic> json) => EmbyProgram(
    id: json['Id']?.toString() ?? '',
    name: json['Name']?.toString() ?? '',
    channelId: json['ChannelId']?.toString(),
    overview: json['Overview']?.toString(),
    startDate: DateTime.tryParse(
      json['StartDate']?.toString() ?? '',
    )?.toLocal(),
    endDate: DateTime.tryParse(json['EndDate']?.toString() ?? '')?.toLocal(),
  );

  bool get isOnAir {
    final start = startDate;
    final end = endDate;
    if (start == null || end == null) return false;
    final now = DateTime.now();
    return !now.isBefore(start) && now.isBefore(end);
  }

  /// 当前节目播了多少（0~1），频道列表的细进度条用。
  double get progress {
    final start = startDate;
    final end = endDate;
    if (start == null || end == null) return 0;
    final total = end.difference(start).inSeconds;
    if (total <= 0) return 0;
    final elapsed = DateTime.now().difference(start).inSeconds;
    return (elapsed / total).clamp(0.0, 1.0);
  }

  /// `19:30–20:15` 这种时间段；缺一边就只给一边。
  String get timeLabel {
    String fmt(DateTime d) =>
        '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
    final start = startDate;
    final end = endDate;
    if (start != null && end != null) return '${fmt(start)}–${fmt(end)}';
    if (start != null) return fmt(start);
    return '';
  }
}

String? _imageTagOf(Map<String, dynamic> json, {String type = 'Primary'}) {
  final tags = json['ImageTags'];
  if (tags is Map) {
    final primary = tags[type]?.toString();
    if (primary != null && primary.isNotEmpty) return primary;
  }
  if (type == 'Backdrop') {
    final backdrops = json['BackdropImageTags'];
    if (backdrops is List && backdrops.isNotEmpty) {
      final first = backdrops.first?.toString();
      if (first != null && first.isNotEmpty) return first;
    }
  }
  return null;
}

/// 媒体源。`PlaybackInfo` 返回的核心部分。
///
/// [id] 才是 `MediaSourceId` 该用的值——不是条目 id。Emby 4.9 之后
/// 它是 `mediasource_<itemId>` 形式，直接拿条目 id 去请求会 400。
/// 演职员一条（`People` 数组里的元素）。
class EmbyPerson {
  const EmbyPerson({
    required this.id,
    required this.name,
    this.role = '',
    this.type = '',
    this.primaryImageTag,
  });

  final String id;
  final String name;

  /// 饰演角色（演员才有，导演等为空）。
  final String role;

  /// `Actor` / `Director` / `Writer` / `GuestStar` …
  final String type;
  final String? primaryImageTag;

  factory EmbyPerson.fromJson(Map<String, dynamic> json) => EmbyPerson(
    id: json['Id']?.toString() ?? '',
    name: json['Name']?.toString() ?? '',
    role: json['Role']?.toString() ?? '',
    type: json['Type']?.toString() ?? '',
    primaryImageTag: json['PrimaryImageTag']?.toString(),
  );
}

/// Emby 的章节标记（用于「章节」面板）。
class EmbyChapter {
  const EmbyChapter({required this.name, required this.startTicks});

  final String name;
  final int startTicks;

  factory EmbyChapter.fromJson(Map<String, dynamic> json) => EmbyChapter(
    name: json['Name']?.toString() ?? '章节',
    startTicks: _intOrNull(json['StartPositionTicks']) ?? 0,
  );

  Duration get start => Duration(microseconds: startTicks ~/ 10);
}

class EmbyMediaSource {
  const EmbyMediaSource({
    required this.id,
    this.name = '',
    this.container = '',
    this.bitrate,
    this.sizeBytes,
    this.supportsDirectPlay = false,
    this.supportsDirectStream = false,
    this.runTimeTicks,
    this.introStartTicks,
    this.introEndTicks,
    this.outroStartTicks,
    this.chapters = const [],
    this.mediaStreams = const [],
    this.liveStreamId,
    this.transcodingUrl,
    this.directStreamUrl,
    this.playSessionId,
    this.supportsTranscoding = false,
  });

  final String id;

  /// 媒体源名（多版本时区分「4K 原盘 / 1080P」之类）。
  final String name;
  final String container;

  /// 总码率（bps）。徽标的「Mbps」优先用它，没有再退回视频流码率。
  final int? bitrate;

  /// 文件大小（字节）。徽标的「GB」用它。
  final int? sizeBytes;
  final bool supportsDirectPlay;
  final bool supportsDirectStream;
  final int? runTimeTicks;

  /// 片头区间（Emby 4.x 在 PlaybackInfo 的 MediaSource 上给出）。
  final int? introStartTicks;
  final int? introEndTicks;

  /// 片尾开始（EndCreditsStartPositionTicks），用于自动跳过片尾。
  final int? outroStartTicks;

  final List<EmbyChapter> chapters;
  final List<EmbyMediaStream> mediaStreams;

  /// 直播流 id（PlaybackInfo 带 AutoOpenLiveStream 时才有）。
  /// 播完要拿它调 `/LiveStreams/Close`，否则服务端一直占着调谐器。
  final String? liveStreamId;

  /// 服务端拼好的转码地址（相对路径），直播时优先用它，别自己拼。
  final String? transcodingUrl;

  /// 服务端拼好的直连地址（相对路径）。
  final String? directStreamUrl;

  /// PlaybackInfo 顶层给的会话 id。出流地址与进度上报都要带它，
  /// 缺了买的账号常见 401/403（会话绑定）。条目详情里没有这一项。
  final String? playSessionId;

  /// 服务端是否愿意转码（PlaybackInfo 的 SupportsTranscoding）。
  final bool supportsTranscoding;

  EmbyMediaSource withPlaySessionId(String? sessionId) => EmbyMediaSource(
    id: id,
    name: name,
    container: container,
    bitrate: bitrate,
    sizeBytes: sizeBytes,
    supportsDirectPlay: supportsDirectPlay,
    supportsDirectStream: supportsDirectStream,
    runTimeTicks: runTimeTicks,
    introStartTicks: introStartTicks,
    introEndTicks: introEndTicks,
    outroStartTicks: outroStartTicks,
    chapters: chapters,
    mediaStreams: mediaStreams,
    liveStreamId: liveStreamId,
    transcodingUrl: transcodingUrl,
    directStreamUrl: directStreamUrl,
    playSessionId: sessionId ?? playSessionId,
    supportsTranscoding: supportsTranscoding,
  );

  List<EmbyMediaStream> get audioStreams =>
      mediaStreams.where((s) => s.isAudio).toList();

  /// 主视频流（徽标的分辨率 / HDR / 编码都看它）。
  EmbyMediaStream? get videoStream {
    for (final stream in mediaStreams) {
      if (stream.isVideo) return stream;
    }
    return null;
  }

  /// 默认音轨（没有标默认时退回第一条）。
  EmbyMediaStream? get defaultAudioStream {
    EmbyMediaStream? first;
    for (final stream in mediaStreams) {
      if (!stream.isAudio) continue;
      if (stream.isDefault) return stream;
      first ??= stream;
    }
    return first;
  }

  /// 复制一份、只换掉媒体流列表。
  ///
  /// 用在「PlaybackInfo 没给 MediaStreams、条目详情给了」这种情况：容器、
  /// 时长、章节还是 PlaybackInfo 那份（它有真实的媒体源 id），只有流补进来。
  EmbyMediaSource withStreamsFrom(EmbyMediaSource other) => EmbyMediaSource(
    id: id,
    name: name.isEmpty ? other.name : name,
    container: container.isEmpty ? other.container : container,
    bitrate: bitrate ?? other.bitrate,
    sizeBytes: sizeBytes ?? other.sizeBytes,
    supportsDirectPlay: supportsDirectPlay || other.supportsDirectPlay,
    supportsDirectStream: supportsDirectStream || other.supportsDirectStream,
    runTimeTicks: runTimeTicks ?? other.runTimeTicks,
    introStartTicks: introStartTicks,
    introEndTicks: introEndTicks,
    outroStartTicks: outroStartTicks,
    chapters: chapters.isEmpty ? other.chapters : chapters,
    mediaStreams: other.mediaStreams,
    liveStreamId: liveStreamId ?? other.liveStreamId,
    transcodingUrl: transcodingUrl ?? other.transcodingUrl,
    directStreamUrl: directStreamUrl ?? other.directStreamUrl,
  );

  List<EmbyMediaStream> get subtitleStreams =>
      mediaStreams.where((s) => s.isSubtitle).toList();

  Duration? get introStart => introStartTicks == null
      ? null
      : Duration(microseconds: introStartTicks! ~/ 10);
  Duration? get introEnd => introEndTicks == null
      ? null
      : Duration(microseconds: introEndTicks! ~/ 10);
  Duration? get outroStart => outroStartTicks == null
      ? null
      : Duration(microseconds: outroStartTicks! ~/ 10);

  factory EmbyMediaSource.fromJson(Map<String, dynamic> json) {
    final streams = json['MediaStreams'];
    final chapters = json['Chapters'];
    final parsedChapters = chapters is List
        ? [
            for (final c in chapters)
              if (c is Map) EmbyChapter.fromJson(Map<String, dynamic>.from(c)),
          ]
        : const <EmbyChapter>[];
    return EmbyMediaSource(
      id: json['Id']?.toString() ?? '',
      name: json['Name']?.toString() ?? '',
      container: json['Container']?.toString() ?? '',
      bitrate: _intOrNull(json['Bitrate']),
      sizeBytes: _intOrNull(json['Size']),
      supportsDirectPlay: json['SupportsDirectPlay'] == true,
      supportsDirectStream: json['SupportsDirectStream'] == true,
      runTimeTicks: _intOrNull(json['RunTimeTicks']),
      introStartTicks: _intOrNull(json['IntroStartPositionTicks']),
      introEndTicks: _intOrNull(json['IntroEndPositionTicks']),
      outroStartTicks: _intOrNull(json['EndCreditsStartPositionTicks']),
      chapters: parsedChapters,
      liveStreamId: json['LiveStreamId']?.toString(),
      transcodingUrl: json['TranscodingUrl']?.toString(),
      directStreamUrl: json['DirectStreamUrl']?.toString(),
      supportsTranscoding: json['SupportsTranscoding'] == true,
      mediaStreams: streams is List
          ? [
              for (final s in streams)
                if (s is Map)
                  EmbyMediaStream.fromJson(Map<String, dynamic>.from(s)),
            ]
          : const [],
    );
  }
}

/// 一条音轨 / 字幕轨 / 视频轨。
class EmbyMediaStream {
  const EmbyMediaStream({
    required this.index,
    required this.type,
    this.codec = '',
    this.language = '',
    this.displayTitle = '',
    this.isDefault = false,
    this.isExternal = false,
    this.isForced = false,
    this.isHearingImpaired = false,
    this.isTextSubtitle,
    this.width,
    this.height,
    this.bitRate,
    this.channels,
    this.channelLayout = '',
    this.profile = '',
    this.videoRange = '',
    this.videoRangeType = '',
    this.bitDepth,
    this.frameRate,
  });

  final int index;

  /// `Video` / `Audio` / `Subtitle`。
  final String type;
  final String codec;
  final String language;
  final String displayTitle;
  final bool isDefault;
  final bool isExternal;

  /// 强制字幕（`[Forced]`，通常只翻译画面上的外语/招牌）。
  final bool isForced;

  /// 听障字幕（带音效描述）。
  final bool isHearingImpaired;

  /// 服务端明确说这是不是「文本字幕」。
  ///
  /// 文本字幕可以由服务端转成 srt/ass 给 mpv；图形字幕（PGS / DVD sub）
  /// 不能转，只能原样 `Stream.sup` 交给 mpv 自己解，个别设备解不了。
  final bool? isTextSubtitle;

  /// 视频流的宽高（像素）。徽标的 4K / 1080P 判定用。
  final int? width;
  final int? height;

  /// 这条流的码率（bps）。
  final int? bitRate;

  /// 音轨声道数（6 = 5.1，8 = 7.1）。
  final int? channels;
  final String channelLayout;

  /// 编码 Profile。Atmos / DTS:X 经常只写在这里或 DisplayTitle 里。
  final String profile;

  /// `SDR` / `HDR`（`VideoRange`）与更细的 `HDR10` / `DOVI` / `HLG`
  /// （`VideoRangeType`，Jellyfin 给得全，Emby 不一定）。
  final String videoRange;
  final String videoRangeType;

  /// 位深（`BitDepth`，8 / 10 / 12）。10bit HEVC、DV 是 iOS 黑屏高发区，
  /// 起播日志和徽标判定都要它；服务端没给时为 null，不猜。
  final int? bitDepth;

  /// 帧率（`RealFrameRate` 优先，退回 `AverageFrameRate`）。
  final double? frameRate;

  bool get isVideo => type == 'Video';
  bool get isAudio => type == 'Audio';
  bool get isSubtitle => type == 'Subtitle';

  /// 文本字幕：`IsTextSubtitleStream` 有就用，没有就按编码猜。
  bool get textLike {
    if (isTextSubtitle != null) return isTextSubtitle!;
    const text = {
      'subrip',
      'srt',
      'ass',
      'ssa',
      'webvtt',
      'vtt',
      'mov_text',
      'mp4',
      'text',
    };
    return text.contains(codec.toLowerCase());
  }

  /// 界面上那一行的标题：优先用服务端给的名字，退化成「语言 · 编码」。
  String get label {
    if (displayTitle.isNotEmpty) return displayTitle;
    final parts = <String>[
      if (language.isNotEmpty) language,
      if (codec.isNotEmpty) codec.toUpperCase(),
    ];
    return parts.isEmpty ? '轨道 ${index + 1}' : parts.join(' · ');
  }

  factory EmbyMediaStream.fromJson(Map<String, dynamic> json) =>
      EmbyMediaStream(
        index: _intOrNull(json['Index']) ?? 0,
        type: json['Type']?.toString() ?? '',
        codec: json['Codec']?.toString() ?? '',
        language: json['Language']?.toString() ?? '',
        displayTitle: (json['DisplayTitle'] ?? json['Title'] ?? '').toString(),
        isDefault: json['IsDefault'] == true,
        isExternal: json['IsExternal'] == true,
        isForced: json['IsForced'] == true,
        isHearingImpaired: json['IsHearingImpaired'] == true,
        isTextSubtitle: json['IsTextSubtitleStream'] is bool
            ? json['IsTextSubtitleStream'] as bool
            : null,
        width: _intOrNull(json['Width']),
        height: _intOrNull(json['Height']),
        bitRate: _intOrNull(json['BitRate']),
        channels: _intOrNull(json['Channels']),
        channelLayout: json['ChannelLayout']?.toString() ?? '',
        profile: json['Profile']?.toString() ?? '',
        videoRange: json['VideoRange']?.toString() ?? '',
        videoRangeType: json['VideoRangeType']?.toString() ?? '',
        bitDepth: _intOrNull(json['BitDepth']),
        frameRate:
            _doubleOrNull(json['RealFrameRate']) ??
            _doubleOrNull(json['AverageFrameRate']),
      );
}

/// 服务端替我们找到的一条外挂字幕（OpenSubtitles 之类的插件给的）。
class EmbyRemoteSubtitle {
  const EmbyRemoteSubtitle({
    required this.id,
    this.name = '',
    this.language = '',
    this.format = '',
    this.providerName = '',
    this.downloadCount = 0,
    this.isHashMatch = false,
    this.comment = '',
  });

  final String id;
  final String name;
  final String language;
  final String format;
  final String providerName;
  final int downloadCount;
  final bool isHashMatch;
  final String comment;

  factory EmbyRemoteSubtitle.fromJson(Map<String, dynamic> json) =>
      EmbyRemoteSubtitle(
        id: (json['Id'] ?? json['SubtitleId'] ?? '').toString(),
        name: (json['Name'] ?? '').toString(),
        language: (json['Language'] ?? json['ThreeLetterISOLanguageName'] ?? '')
            .toString(),
        format: (json['Format'] ?? '').toString(),
        providerName: (json['ProviderName'] ?? '').toString(),
        downloadCount: _intOrNull(json['DownloadCount']) ?? 0,
        isHashMatch: json['IsHashMatch'] == true,
        comment: (json['Comment'] ?? '').toString(),
      );
}

int? _intOrNull(Object? value) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  return int.tryParse(value?.toString() ?? '');
}

double? _doubleOrNull(Object? value) {
  if (value is double) return value;
  if (value is num) return value.toDouble();
  return double.tryParse(value?.toString() ?? '');
}

/// 把 Emby 的字符串 id 折成一个稳定的正整数，喂给 [PlaybackInitParams.bangumiId]。
///
/// 播放器和历史都要求 int 型 bangumiId，而 Emby 用 GUID。这里用 FNV-1a
/// 取 31 位，保证同一部剧每次算出来一样（历史才能命中），也不会溢出 int。
int embyBangumiId(String itemId) {
  var hash = 0x811c9dc5;
  for (final unit in itemId.codeUnits) {
    hash ^= unit;
    hash = (hash * 0x01000193) & 0x7fffffff;
  }
  // 0 会让部分历史逻辑当成"无效条目"，避一下。
  return hash == 0 ? 1 : hash;
}

/// 规范化用户填进来的服务器地址。
///
/// 用户经常直接粘贴 Emby 网页地址（带 /web/index.html），或者漏了协议。
/// 这里统一成 `scheme://host:port[/子路径]`，去掉查询串和界面路径。
String normalizeEmbyUrl(String raw) {
  var text = raw.trim();
  if (text.isEmpty) return '';
  if (!text.contains('://')) {
    text = 'http://$text';
  }
  final uri = Uri.tryParse(text);
  if (uri == null || uri.host.isEmpty) return '';
  var path = uri.path;
  // 砍掉 Emby 网页端的入口路径。
  final webIndex = path.indexOf('/web/');
  if (webIndex >= 0) path = path.substring(0, webIndex);
  if (path.endsWith('/web')) path = path.substring(0, path.length - 4);
  // 用户手打的地址常有 `host:8096//` 这种，一个 endsWith 只能砍一层。
  while (path.endsWith('/')) {
    path = path.substring(0, path.length - 1);
  }
  return '${uri.scheme}://${uri.authority}$path';
}
