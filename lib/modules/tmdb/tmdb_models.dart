/// TMDB 数据模型（发现页 / 详情 / 日历共用）。
///
/// 只解析 LU 真正展示的字段；TMDB 返回的其余字段一律忽略，
/// 这样服务端加字段不会把解析打崩。图片路径存的是 TMDB 的
/// 相对路径（`/abc.jpg`），拼 URL 走 [tmdbImageUrl]。
library;

import 'package:XL/modules/tmdb/tmdb_config.dart';

enum TmdbMediaType {
  movie('movie', '电影'),
  tv('tv', '剧集');

  const TmdbMediaType(this.path, this.label);

  /// TMDB 路径段：`movie` / `tv`。
  final String path;
  final String label;

  static TmdbMediaType? fromPath(String? value) => switch (value) {
    'movie' => TmdbMediaType.movie,
    'tv' => TmdbMediaType.tv,
    _ => null,
  };
}

/// TMDB 图片 URL。海报 w342、背景 w780、头像 w185、logo w500
/// 是清晰度与流量之间比较稳的一档。域名走当前图片代理配置
/// （内置 https://images.tmdb.org/t/p，设置里可自定义）。
String? tmdbImageUrl(String? path, {String size = 'w342'}) =>
    TmdbConfig.current.imageUrl(path, size: size);

int? _intOrNull(Object? v) => v is num ? v.toInt() : int.tryParse('$v');
double? _doubleOrNull(Object? v) =>
    v is num ? v.toDouble() : double.tryParse('$v');

DateTime? _dateOrNull(Object? v) {
  if (v is! String || v.isEmpty) return null;
  return DateTime.tryParse(v);
}

List<String> _stringList(Object? v) => v is List
    ? [for (final e in v) e.toString()].where((e) => e.isNotEmpty).toList()
    : const [];

/// 列表条目（trending / discover / search / similar 共用）。
class TmdbItem {
  const TmdbItem({
    required this.id,
    required this.mediaType,
    required this.title,
    this.originalTitle = '',
    this.overview = '',
    this.posterPath,
    this.backdropPath,
    this.releaseDate,
    this.voteAverage,
    this.voteCount = 0,
    this.genreIds = const [],
    this.originCountries = const [],
    this.originalLanguage = '',
    this.popularity = 0,
  });

  final int id;
  final TmdbMediaType mediaType;
  final String title;
  final String originalTitle;
  final String overview;
  final String? posterPath;
  final String? backdropPath;
  final DateTime? releaseDate;
  final double? voteAverage;
  final int voteCount;
  final List<int> genreIds;
  final List<String> originCountries;
  final String originalLanguage;
  final double popularity;

  int? get year => releaseDate?.year;
  String? get posterUrl => tmdbImageUrl(posterPath);
  String? get backdropUrl => tmdbImageUrl(backdropPath, size: 'w780');

  /// 想看列表 / 缓存去重键。
  String get key => '${mediaType.path}:$id';

  String get metaLine {
    final parts = <String>[
      mediaType.label,
      if (year != null) '$year',
      if (voteAverage != null && voteAverage! > 0)
        '${voteAverage!.toStringAsFixed(1)} 分',
    ];
    return parts.join(' · ');
  }

  factory TmdbItem.fromJson(
    Map<String, dynamic> json, {
    TmdbMediaType? fallbackType,
  }) {
    final type =
        TmdbMediaType.fromPath(json['media_type']?.toString()) ?? fallbackType;
    // 调用方没给类型又认不出来时按电影处理，避免整页丢条目；
    // person 条目在客户端层就过滤掉了，不会走到这里。
    final mediaType = type ?? TmdbMediaType.movie;
    final isMovie = mediaType == TmdbMediaType.movie;
    return TmdbItem(
      id: _intOrNull(json['id']) ?? 0,
      mediaType: mediaType,
      title:
          (isMovie ? json['title'] : json['name'])?.toString() ??
          json['title']?.toString() ??
          json['name']?.toString() ??
          '',
      originalTitle:
          (isMovie ? json['original_title'] : json['original_name'])
              ?.toString() ??
          '',
      overview: json['overview']?.toString() ?? '',
      posterPath: json['poster_path']?.toString(),
      backdropPath: json['backdrop_path']?.toString(),
      releaseDate: _dateOrNull(
        isMovie ? json['release_date'] : json['first_air_date'],
      ),
      voteAverage: _doubleOrNull(json['vote_average']),
      voteCount: _intOrNull(json['vote_count']) ?? 0,
      genreIds: json['genre_ids'] is List
          ? [
              for (final g in json['genre_ids'] as List)
                if (_intOrNull(g) != null) _intOrNull(g)!,
            ]
          : const [],
      originCountries: _stringList(json['origin_country']),
      originalLanguage: json['original_language']?.toString() ?? '',
      popularity: _doubleOrNull(json['popularity']) ?? 0,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'media_type': mediaType.path,
    'title': title,
    'original_title': originalTitle,
    'overview': overview,
    'poster_path': posterPath,
    'backdrop_path': backdropPath,
    'release_date': releaseDate?.toIso8601String(),
    'vote_average': voteAverage,
    'vote_count': voteCount,
    'genre_ids': genreIds,
    'origin_country': originCountries,
    'original_language': originalLanguage,
    'popularity': popularity,
  };
}

class TmdbGenre {
  const TmdbGenre({required this.id, required this.name});

  final int id;
  final String name;

  factory TmdbGenre.fromJson(Map<String, dynamic> json) => TmdbGenre(
    id: _intOrNull(json['id']) ?? 0,
    name: json['name']?.toString() ?? '',
  );
}

class TmdbCastMember {
  const TmdbCastMember({
    required this.id,
    required this.name,
    this.character = '',
    this.profilePath,
  });

  final int id;
  final String name;
  final String character;
  final String? profilePath;

  String? get profileUrl => tmdbImageUrl(profilePath, size: 'w185');

  factory TmdbCastMember.fromJson(Map<String, dynamic> json) => TmdbCastMember(
    id: _intOrNull(json['id']) ?? 0,
    name: json['name']?.toString() ?? '',
    character: (json['character'] ?? json['job'])?.toString() ?? '',
    profilePath: json['profile_path']?.toString(),
  );
}

class TmdbVideo {
  const TmdbVideo({
    required this.key,
    required this.site,
    required this.type,
    this.name = '',
  });

  final String key;
  final String site;
  final String type;
  final String name;

  bool get isTrailer => type == 'Trailer' || type == 'Teaser';

  String? get watchUrl => switch (site) {
    'YouTube' => 'https://www.youtube.com/watch?v=$key',
    'Vimeo' => 'https://vimeo.com/$key',
    _ => null,
  };

  factory TmdbVideo.fromJson(Map<String, dynamic> json) => TmdbVideo(
    key: json['key']?.toString() ?? '',
    site: json['site']?.toString() ?? '',
    type: json['type']?.toString() ?? '',
    name: json['name']?.toString() ?? '',
  );
}

class TmdbSeasonSummary {
  const TmdbSeasonSummary({
    required this.seasonNumber,
    required this.name,
    this.episodeCount = 0,
    this.airDate,
    this.posterPath,
  });

  final int seasonNumber;
  final String name;
  final int episodeCount;
  final DateTime? airDate;
  final String? posterPath;

  factory TmdbSeasonSummary.fromJson(Map<String, dynamic> json) =>
      TmdbSeasonSummary(
        seasonNumber: _intOrNull(json['season_number']) ?? 0,
        name: json['name']?.toString() ?? '',
        episodeCount: _intOrNull(json['episode_count']) ?? 0,
        airDate: _dateOrNull(json['air_date']),
        posterPath: json['poster_path']?.toString(),
      );
}

class TmdbEpisode {
  const TmdbEpisode({
    required this.episodeNumber,
    required this.name,
    this.seasonNumber = 0,
    this.airDate,
    this.overview = '',
    this.stillPath,
    this.runtimeMinutes,
    this.voteAverage,
  });

  final int episodeNumber;
  final int seasonNumber;
  final String name;
  final DateTime? airDate;
  final String overview;
  final String? stillPath;
  final int? runtimeMinutes;
  final double? voteAverage;

  String get code =>
      'S${seasonNumber.toString().padLeft(2, '0')}'
      'E${episodeNumber.toString().padLeft(2, '0')}';

  factory TmdbEpisode.fromJson(Map<String, dynamic> json) => TmdbEpisode(
    episodeNumber: _intOrNull(json['episode_number']) ?? 0,
    seasonNumber: _intOrNull(json['season_number']) ?? 0,
    name: json['name']?.toString() ?? '',
    airDate: _dateOrNull(json['air_date']),
    overview: json['overview']?.toString() ?? '',
    stillPath: json['still_path']?.toString(),
    runtimeMinutes: _intOrNull(json['runtime']),
    voteAverage: _doubleOrNull(json['vote_average']),
  );
}

/// 详情页数据：条目本体 + 类型/演员/相似/预告/logo/季/下一集。
class TmdbDetail {
  const TmdbDetail({
    required this.item,
    this.genres = const [],
    this.runtimeMinutes,
    this.status = '',
    this.tagline = '',
    this.cast = const [],
    this.crew = const [],
    this.backdropPaths = const [],
    this.similar = const [],
    this.videos = const [],
    this.logoPath,
    this.seasons = const [],
    this.nextEpisode,
    this.lastEpisode,
    this.numberOfEpisodes,
    this.numberOfSeasons,
    this.productionCountries = const [],
  });

  final TmdbItem item;
  final List<TmdbGenre> genres;
  final int? runtimeMinutes;
  final String status;
  final String tagline;
  final List<TmdbCastMember> cast;
  final List<TmdbCastMember> crew;
  final List<String> backdropPaths;
  final List<TmdbItem> similar;
  final List<TmdbVideo> videos;
  final String? logoPath;
  final List<TmdbSeasonSummary> seasons;
  final TmdbEpisode? nextEpisode;
  final TmdbEpisode? lastEpisode;
  final int? numberOfEpisodes;
  final int? numberOfSeasons;
  final List<String> productionCountries;

  String? get logoUrl => tmdbImageUrl(logoPath, size: 'w500');

  TmdbVideo? get trailer {
    for (final v in videos) {
      if (v.isTrailer && v.watchUrl != null) return v;
    }
    return null;
  }

  factory TmdbDetail.fromJson(
    Map<String, dynamic> json, {
    required TmdbMediaType mediaType,
  }) {
    final credits = json['credits'];
    final castJson = credits is Map ? credits['cast'] : null;
    final similarJson = json['similar'];
    final similarResults = similarJson is Map ? similarJson['results'] : null;
    final videosJson = json['videos'];
    final videoResults = videosJson is Map ? videosJson['results'] : null;
    final imagesJson = json['images'];
    final logos = imagesJson is Map ? imagesJson['logos'] : null;

    // logo 优先中文，其次英文，最后任意语言（include_image_language
    // 已在请求侧限定 zh,en,null，这里再按语言排一遍保底）。
    String? logoPath;
    if (logos is List && logos.isNotEmpty) {
      Map<String, dynamic>? pick(String? lang) {
        for (final e in logos) {
          if (e is Map && e['iso_639_1']?.toString() == lang) {
            return Map<String, dynamic>.from(e);
          }
        }
        return null;
      }

      final chosen =
          pick('zh') ??
          pick('en') ??
          (logos.first is Map
              ? Map<String, dynamic>.from(logos.first as Map)
              : null);
      logoPath = chosen?['file_path']?.toString();
    }

    final runtime = json['runtime'];
    final episodeRunTime = json['episode_run_time'];
    return TmdbDetail(
      item: TmdbItem.fromJson(json, fallbackType: mediaType),
      genres: json['genres'] is List
          ? [
              for (final g in json['genres'] as List)
                if (g is Map) TmdbGenre.fromJson(Map<String, dynamic>.from(g)),
            ]
          : const [],
      runtimeMinutes:
          _intOrNull(runtime) ??
          (episodeRunTime is List && episodeRunTime.isNotEmpty
              ? _intOrNull(episodeRunTime.first)
              : null),
      status: json['status']?.toString() ?? '',
      tagline: json['tagline']?.toString() ?? '',
      cast: castJson is List
          ? [
              for (final c in castJson.take(20))
                if (c is Map)
                  TmdbCastMember.fromJson(Map<String, dynamic>.from(c)),
            ]
          : const [],
      crew: (credits is Map && credits['crew'] is List)
          ? [
              for (final c in (credits['crew'] as List).take(20))
                if (c is Map)
                  TmdbCastMember.fromJson(Map<String, dynamic>.from(c)),
            ]
          : const [],
      backdropPaths: (imagesJson is Map && imagesJson['backdrops'] is List)
          ? [
              for (final b in imagesJson['backdrops'] as List)
                if (b is Map && b['file_path'] != null)
                  b['file_path'].toString(),
            ]
          : const [],
      similar: similarResults is List
          ? [
              for (final s in similarResults)
                if (s is Map)
                  TmdbItem.fromJson(
                    Map<String, dynamic>.from(s),
                    fallbackType: mediaType,
                  ),
            ].where((e) => e.id > 0 && e.title.isNotEmpty).toList()
          : const [],
      videos: videoResults is List
          ? [
              for (final v in videoResults)
                if (v is Map) TmdbVideo.fromJson(Map<String, dynamic>.from(v)),
            ]
          : const [],
      logoPath: logoPath,
      seasons: json['seasons'] is List
          ? [
              for (final s in json['seasons'] as List)
                if (s is Map)
                  TmdbSeasonSummary.fromJson(Map<String, dynamic>.from(s)),
            ]
          : const [],
      nextEpisode: json['next_episode_to_air'] is Map
          ? TmdbEpisode.fromJson(
              Map<String, dynamic>.from(json['next_episode_to_air'] as Map),
            )
          : null,
      lastEpisode: json['last_episode_to_air'] is Map
          ? TmdbEpisode.fromJson(
              Map<String, dynamic>.from(json['last_episode_to_air'] as Map),
            )
          : null,
      numberOfEpisodes: _intOrNull(json['number_of_episodes']),
      numberOfSeasons: _intOrNull(json['number_of_seasons']),
      productionCountries: json['production_countries'] is List
          ? [
              for (final c in json['production_countries'] as List)
                if (c is Map) c['iso_3166_1']?.toString() ?? '',
            ].where((e) => e.isNotEmpty).toList()
          : const [],
    );
  }
}

/// discover 筛选条件。空字段 = 不限。
class TmdbDiscoverFilter {
  const TmdbDiscoverFilter({
    this.mediaType = TmdbMediaType.movie,
    this.originCountry,
    this.genreId,
    this.year,
    this.minRating,
    this.sortBy = 'popularity.desc',
  });

  final TmdbMediaType mediaType;

  /// ISO 3166-1，如 `CN` / `US` / `JP` / `KR`。
  final String? originCountry;
  final int? genreId;
  final int? year;

  /// 评分下限（vote_average.gte），同时带 vote_count 下限防冷门高分刷榜。
  final double? minRating;

  /// `popularity.desc` / `vote_average.desc` / `primary_release_date.desc`…
  final String sortBy;

  bool get isEmpty =>
      originCountry == null &&
      genreId == null &&
      year == null &&
      minRating == null;

  TmdbDiscoverFilter copyWith({
    TmdbMediaType? mediaType,
    String? originCountry,
    bool clearOriginCountry = false,
    int? genreId,
    bool clearGenreId = false,
    int? year,
    bool clearYear = false,
    double? minRating,
    bool clearMinRating = false,
    String? sortBy,
  }) {
    return TmdbDiscoverFilter(
      mediaType: mediaType ?? this.mediaType,
      originCountry: clearOriginCountry
          ? null
          : (originCountry ?? this.originCountry),
      genreId: clearGenreId ? null : (genreId ?? this.genreId),
      year: clearYear ? null : (year ?? this.year),
      minRating: clearMinRating ? null : (minRating ?? this.minRating),
      sortBy: sortBy ?? this.sortBy,
    );
  }

  Map<String, String> toQuery() {
    final isMovie = mediaType == TmdbMediaType.movie;
    return {
      'sort_by': sortBy,
      'include_adult': 'false',
      if (originCountry != null) 'with_origin_country': originCountry!,
      if (genreId != null) 'with_genres': '$genreId',
      if (year != null)
        (isMovie ? 'primary_release_year' : 'first_air_date_year'): '$year',
      if (minRating != null) ...{
        'vote_average.gte': minRating!.toStringAsFixed(1),
        'vote_count.gte': '100',
      },
      // 按评分排序时不加票数下限会被个位数票的满分条目刷屏。
      if (sortBy.startsWith('vote_average') && minRating == null)
        'vote_count.gte': '200',
    };
  }
}
