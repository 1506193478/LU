import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';

import 'package:XL/modules/collect/collect_type.dart';
import 'package:XL/modules/emby/emby_models.dart';
import 'package:XL/modules/tmdb/tmdb_models.dart';
import 'package:XL/pages/discover/discover_widgets.dart';
import 'package:XL/pages/emby/emby_preview_style.dart';
import 'package:XL/request/clients/emby_client.dart';
import 'package:XL/request/clients/tmdb_client.dart';
import 'package:XL/services/discover/library_matcher.dart';
import 'package:XL/services/emby/emby_service.dart';
import 'package:XL/services/logging/logger.dart';
import 'package:XL/services/storage/storage.dart';

class _CalendarEntry {
  const _CalendarEntry({
    required this.weekday,
    required this.title,
    required this.subtitle,
    this.posterUrl,
    this.date,
    this.isToday = false,
    this.onTap,
    this.progressLabel,
    this.progressRatio,
  });

  /// 1=周一 … 7=周日。
  final int weekday;
  final String title;
  final String subtitle;
  final String? posterUrl;
  final DateTime? date;
  final bool isToday;
  final VoidCallback? onTap;

  /// 如「已看 8/12 集」。
  final String? progressLabel;
  final double? progressRatio;
}

/// 剧集更新日历（本周视图）。
///
/// 数据三路合并：
/// - Emby 库内剧集 → TMDB 播出日期（next_episode_to_air +
///   当前季集列表），进度用 Emby 单集已看数 / 库内总集数；
/// - Bangumi 追番（在看/想看）→ airWeekday 本地数据，不联网；
/// - 没配 TMDB Key 时只显示 Bangumi 那路，并给出配置引导。
class EpisodeCalendarPage extends StatefulWidget {
  const EpisodeCalendarPage({super.key});

  @override
  State<EpisodeCalendarPage> createState() => _EpisodeCalendarPageState();
}

class _EpisodeCalendarPageState extends State<EpisodeCalendarPage> {
  late Future<List<_CalendarEntry>> _future;
  bool _tmdbConfigured = TmdbClient.instance.isConfigured;

  @override
  void initState() {
    super.initState();
    _future = _load();
  }

  DateTime get _weekStart {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    return today.subtract(Duration(days: now.weekday - 1));
  }

  Future<List<_CalendarEntry>> _load() async {
    final entries = <_CalendarEntry>[];
    final weekStart = _weekStart;
    final weekEnd = weekStart.add(const Duration(days: 7));
    final today = DateTime.now();

    // Bangumi 追番：本地收藏的放送星期。
    for (final collect in GStorage.collectibles.values) {
      final type = CollectType.fromValue(collect.type);
      if (type != CollectType.watching && type != CollectType.planToWatch) {
        continue;
      }
      final item = collect.bangumiItem;
      if (item.airWeekday < 1 || item.airWeekday > 7) continue;
      final date = weekStart.add(Duration(days: item.airWeekday - 1));
      entries.add(
        _CalendarEntry(
          weekday: item.airWeekday,
          title: item.nameCn.isNotEmpty ? item.nameCn : item.name,
          subtitle: '番剧 · ${type.label}',
          posterUrl: item.images['common'] ?? item.images['large'],
          date: date,
          isToday: date.day == today.day && date.month == today.month,
        ),
      );
    }

    // Emby 剧集 → TMDB 播出日期。最多查 12 部（收藏/在看优先，
    // LibraryMatcher 已排好序），详情走 24 小时缓存。
    await LibraryMatcher.instance.ensureLoaded();
    final matcher = LibraryMatcher.instance;
    final server = matcher.server;
    if (_tmdbConfigured && server != null) {
      final series = matcher.librarySeries.take(12).toList();
      // 剧集来自 LibraryMatcher 索引那台服务器，client 必须同台，
      // 用 activeClient 会在切过服务器后串台拉错库的进度。
      final client = EmbyService.instance.clientFor(server);
      await Future.wait([
        for (final show in series)
          _loadShow(show, server, client, weekStart, weekEnd, entries),
      ]);
    }

    entries.sort((a, b) {
      final byDay = a.weekday.compareTo(b.weekday);
      if (byDay != 0) return byDay;
      return a.title.compareTo(b.title);
    });
    return entries;
  }

  Future<void> _loadShow(
    EmbyItem show,
    EmbyServer server,
    EmbyClient? client,
    DateTime weekStart,
    DateTime weekEnd,
    List<_CalendarEntry> entries,
  ) async {
    try {
      int? tmdbId = show.tmdbId;
      if (tmdbId == null) {
        final found = await TmdbClient.instance.findByTitle(
          show.name,
          year: show.productionYear,
        );
        tmdbId = found?.id;
      }
      if (tmdbId == null) return;
      final detail = await TmdbClient.instance.detail(TmdbMediaType.tv, tmdbId);

      // 进度：Emby 单集已看 / 库内总集数（拉不到就退回集数信息）。
      String? progressLabel;
      double? progressRatio;
      if (client != null) {
        try {
          final episodes = await client.fetchEpisodes(
            userId: server.userId,
            seriesId: show.id,
          );
          if (episodes.isNotEmpty) {
            final watched = episodes.where((e) => e.played).length;
            progressLabel = '已看 $watched/${episodes.length} 集';
            progressRatio = watched / episodes.length;
          }
        } catch (e) {
          KazumiLogger().w(
            'Calendar: episodes for ${show.name} failed',
            error: e,
          );
        }
      }
      progressLabel ??= detail.numberOfEpisodes == null
          ? null
          : '共 ${detail.numberOfEpisodes} 集';

      // 本周播出的集：先看 next_episode，再扫当前季集列表补齐
      // （一周播多集的剧只靠 next 会漏）。
      final aired = <TmdbEpisode>[];
      final next = detail.nextEpisode;
      final seasonNumber =
          next?.seasonNumber ??
          detail.lastEpisode?.seasonNumber ??
          detail.numberOfSeasons;
      if (seasonNumber != null && seasonNumber > 0) {
        try {
          final episodes = await TmdbClient.instance.seasonEpisodes(
            tmdbId,
            seasonNumber,
          );
          aired.addAll(
            episodes.where(
              (e) =>
                  e.airDate != null &&
                  !e.airDate!.isBefore(weekStart) &&
                  e.airDate!.isBefore(weekEnd),
            ),
          );
        } catch (_) {
          if (next?.airDate != null &&
              !next!.airDate!.isBefore(weekStart) &&
              next.airDate!.isBefore(weekEnd)) {
            aired.add(next);
          }
        }
      }

      final today = DateTime.now();
      for (final episode in aired) {
        final date = episode.airDate!;
        entries.add(
          _CalendarEntry(
            weekday: date.weekday,
            title: show.name,
            subtitle:
                '${episode.code}${episode.name.isEmpty ? '' : ' · ${episode.name}'}',
            posterUrl: detail.item.posterUrl,
            date: date,
            isToday:
                date.day == today.day &&
                date.month == today.month &&
                date.year == today.year,
            progressLabel: progressLabel,
            progressRatio: progressRatio,
            onTap: () async {
              // 条目属于索引那台服务器，进详情前先切 activeServer 防串台。
              if (EmbyService.instance.activeServer?.id != server.id &&
                  EmbyService.instance.servers.any((s) => s.id == server.id)) {
                await EmbyService.instance.setActive(server.id);
              }
              if (mounted) {
                context.pushNamed('/emby/detail', arguments: show);
              }
            },
          ),
        );
      }
    } catch (e) {
      KazumiLogger().w('Calendar: show ${show.name} failed', error: e);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: LuColors.page(context),
      body: SafeArea(
        bottom: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const LuPageHead(title: '更新日历', topPadding: 10),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
              child: Text(
                '本周 · ${_weekStart.month}月${_weekStart.day}日 起',
                style: LuText.rowSub(context),
              ),
            ),
            Expanded(
              child: RefreshIndicator(
                onRefresh: () async {
                  setState(() {
                    _tmdbConfigured = TmdbClient.instance.isConfigured;
                    _future = _load();
                  });
                  await _future;
                },
                child: FutureBuilder<List<_CalendarEntry>>(
                  future: _future,
                  builder: (context, snapshot) {
                    if (snapshot.connectionState != ConnectionState.done) {
                      return const Center(child: CircularProgressIndicator());
                    }
                    final entries = snapshot.data ?? const <_CalendarEntry>[];
                    return ListView(
                      padding: const EdgeInsets.fromLTRB(16, 16, 16, 36),
                      children: [
                        if (!_tmdbConfigured)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 16),
                            child: TmdbSetupPrompt(
                              onConfigured: () => setState(() {
                                _tmdbConfigured = true;
                                _future = _load();
                              }),
                            ),
                          ),
                        if (entries.isEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 32),
                            child: Column(
                              children: [
                                Icon(
                                  Icons.calendar_month_outlined,
                                  size: 40,
                                  color: LuColors.ink3(context),
                                ),
                                const SizedBox(height: 12),
                                Text(
                                  '本周暂时没有更新',
                                  style: LuText.section(context),
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  'Emby 库里的剧集和追番的番剧，\n更新时间会汇总到这里。',
                                  textAlign: TextAlign.center,
                                  style: LuText.rowSub(context),
                                ),
                              ],
                            ),
                          )
                        else
                          for (var weekday = 1; weekday <= 7; weekday++)
                            ..._daySection(weekday, entries),
                      ],
                    );
                  },
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _daySection(int weekday, List<_CalendarEntry> entries) {
    final dayEntries = entries.where((e) => e.weekday == weekday).toList();
    if (dayEntries.isEmpty) return const [];
    final date = _weekStart.add(Duration(days: weekday - 1));
    final isToday = dayEntries.any((e) => e.isToday);
    const names = ['周一', '周二', '周三', '周四', '周五', '周六', '周日'];
    return [
      Padding(
        padding: const EdgeInsets.only(top: 18, bottom: 10),
        child: Row(
          children: [
            Text(
              '${names[weekday - 1]} ${date.month}/${date.day}',
              style: LuText.section(context),
            ),
            if (isToday) ...[
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: const Color(0xFF0A84FF),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: const Text(
                  '今天',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
            const SizedBox(width: 8),
            Text('${dayEntries.length} 部', style: LuText.count(context)),
          ],
        ),
      ),
      for (final entry in dayEntries)
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: LuGlassCard(
            padding: const EdgeInsets.all(12),
            radius: 18,
            onTap: entry.onTap,
            child: Row(
              children: [
                DiscoverPoster(
                  url: entry.posterUrl,
                  title: entry.title,
                  width: 44,
                  radius: 8,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        entry.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          color: LuColors.ink(context),
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        entry.subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: LuText.rowSub(context),
                      ),
                      if (entry.progressLabel != null) ...[
                        const SizedBox(height: 7),
                        Row(
                          children: [
                            if (entry.progressRatio != null)
                              Expanded(
                                child: ClipRRect(
                                  borderRadius: BorderRadius.circular(999),
                                  child: LinearProgressIndicator(
                                    value: entry.progressRatio,
                                    minHeight: 5,
                                    backgroundColor: LuColors.capsule(context),
                                    color: const Color(0xFF2FBF5C),
                                  ),
                                ),
                              ),
                            const SizedBox(width: 8),
                            Text(
                              entry.progressLabel!,
                              style: LuText.count(context),
                            ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
                if (entry.onTap != null)
                  Icon(
                    Icons.chevron_right_rounded,
                    color: LuColors.chev(context),
                  ),
              ],
            ),
          ),
        ),
    ];
  }
}
