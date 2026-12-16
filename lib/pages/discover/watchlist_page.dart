import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';

import 'package:XL/modules/emby/emby_models.dart';
import 'package:XL/modules/tmdb/tmdb_models.dart';
import 'package:XL/pages/emby/emby_page.dart';
import 'package:XL/pages/discover/discover_widgets.dart';
import 'package:XL/pages/discover/tmdb_detail_page.dart';
import 'package:XL/pages/emby/emby_preview_style.dart';
import 'package:XL/services/discover/library_matcher.dart';
import 'package:XL/services/discover/watchlist_store.dart';
import 'package:XL/services/emby/emby_service.dart';

/// 想看票根页：一张票收好一部想看的。
///
/// TMDB 来源的票是愿望清单（入库后详情页会给出播放入口）；
/// Emby 来源的票点开直接进库内详情。长按撕掉（移除）。
class WatchlistPage extends StatefulWidget {
  const WatchlistPage({super.key});

  @override
  State<WatchlistPage> createState() => _WatchlistPageState();
}

class _WatchlistPageState extends State<WatchlistPage> {
  @override
  void initState() {
    super.initState();
    WatchlistStore.instance.revision.addListener(_onChanged);
    LibraryMatcher.instance.ensureLoaded().then((_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    WatchlistStore.instance.revision.removeListener(_onChanged);
    super.dispose();
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  /// 进详情前先把 activeServer 切到条目所在服务器，
  /// 否则详情/播放会拿当前服务器去拉别的服务器的 id（串台）。
  Future<void> _switchToServer(String? serverId) async {
    if (serverId == null || serverId.isEmpty) return;
    await EmbyService.instance.load();
    if (EmbyService.instance.activeServer?.id == serverId) return;
    if (!EmbyService.instance.servers.any((s) => s.id == serverId)) return;
    await EmbyService.instance.setActive(serverId);
  }

  Future<void> _open(WatchlistTicket ticket) async {
    if (ticket.isTmdb && ticket.tmdbId != null) {
      // 已入库的 TMDB 票直接进 Emby 详情，少绕一层。
      final probe = TmdbItem(
        id: ticket.tmdbId!,
        mediaType: ticket.tmdbMediaType ?? TmdbMediaType.movie,
        title: ticket.title,
        releaseDate: ticket.year == null ? null : DateTime(ticket.year!),
      );
      final libraryItem = LibraryMatcher.instance.match(probe);
      if (libraryItem != null) {
        // 索引条目属于 LibraryMatcher 加载时那台服务器，先切过去。
        await _switchToServer(LibraryMatcher.instance.server?.id);
        if (!mounted) return;
        await context.pushNamed('/emby/detail', arguments: libraryItem);
        return;
      }
      await Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => TmdbDetailPage(item: probe)),
      );
      return;
    }
    if (ticket.embyItemId != null) {
      // 票根只存了 id，详情页需要完整条目：先在库索引里找，
      // 找不到（换了服务器）就拼一个最小条目让详情页自己拉。
      EmbyItem? found;
      for (final item in LibraryMatcher.instance.items) {
        if (item.id == ticket.embyItemId) {
          found = item;
          break;
        }
      }
      final item =
          found ??
          EmbyItem(
            id: ticket.embyItemId!,
            name: ticket.title,
            type: ticket.mediaType == 'tv' ? 'Series' : 'Movie',
            productionYear: ticket.year,
          );
      // 票上存了来源服务器 id；老票没有就退回索引所在服务器。
      await _switchToServer(
        ticket.embyServerId ??
            (found != null ? LibraryMatcher.instance.server?.id : null),
      );
      if (!mounted) return;
      await context.pushNamed('/emby/detail', arguments: item);
    }
  }

  Future<void> _confirmRemove(WatchlistTicket ticket) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('撕掉这张票？'),
        content: Text('「${ticket.title}」会从想看票根里移除。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('留下'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('撕掉'),
          ),
        ],
      ),
    );
    if (ok == true) await WatchlistStore.instance.remove(ticket.key);
  }

  @override
  Widget build(BuildContext context) {
    final tickets = WatchlistStore.instance.tickets;
    return Scaffold(
      backgroundColor: LuColors.page(context),
      body: SafeArea(
        bottom: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const LuPageHead(title: '想看票根', topPadding: 10),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
              child: Text(
                tickets.isEmpty
                    ? '一张票，收好一部想看的。'
                    : '共 ${tickets.length} 张票 · 长按撕掉',
                style: LuText.rowSub(context),
              ),
            ),
            Expanded(
              child: tickets.isEmpty
                  ? _empty()
                  : ListView.separated(
                      padding: const EdgeInsets.fromLTRB(16, 18, 16, 36),
                      itemCount: tickets.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 16),
                      itemBuilder: (context, index) {
                        final ticket = tickets[index];
                        final inLibrary =
                            ticket.isTmdb &&
                            ticket.tmdbId != null &&
                            LibraryMatcher.instance.isInLibrary(
                              TmdbItem(
                                id: ticket.tmdbId!,
                                mediaType:
                                    ticket.tmdbMediaType ?? TmdbMediaType.movie,
                                title: ticket.title,
                                releaseDate: ticket.year == null
                                    ? null
                                    : DateTime(ticket.year!),
                              ),
                            );
                        return WatchlistTicketCard(
                          ticket: ticket,
                          inLibrary: inLibrary,
                          onTap: () => _open(ticket),
                          onLongPress: () => _confirmRemove(ticket),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _empty() {
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        children: [
          const SizedBox(height: 24),
          // 空票根预览：让用户先看见「票」长什么样。
          const WatchlistTicketCard(
            ticket: WatchlistTicket(
              key: 'preview',
              title: '下一部想看的',
              source: 'tmdb',
              subtitle: '电影 · 2026',
            ),
            preview: true,
          ),
          const SizedBox(height: 20),
          Text(
            '在胶囊「发现」或详情页点「收一张想看票」，\n票根就会收在这里。',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 14,
              height: 1.6,
              color: LuColors.ink2(context),
            ),
          ),
          const SizedBox(height: 18),
          FilledButton.icon(
            // 发现只在 Emby 胶囊内：落到胶囊「发现」页签，不开独立页。
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => const EmbyPage(initialPane: 1),
              ),
            ),
            icon: const Icon(Icons.explore_rounded, size: 18),
            label: const Text('去胶囊发现逛逛'),
          ),
        ],
      ),
    );
  }
}

/// 票根卡：左侧票面（标题/信息/票号），右侧海报票根联，
/// 中间齿孔撕线 + 上下半圆缺口。原创 LU 票面设计。
class WatchlistTicketCard extends StatelessWidget {
  const WatchlistTicketCard({
    super.key,
    required this.ticket,
    this.inLibrary = false,
    this.preview = false,
    this.onTap,
    this.onLongPress,
  });

  final WatchlistTicket ticket;
  final bool inLibrary;
  final bool preview;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final dark = LuColors.isDark(context);
    final added = ticket.addedAt > 0
        ? DateTime.fromMillisecondsSinceEpoch(ticket.addedAt)
        : null;
    final card = LuGlassCard(
      padding: EdgeInsets.zero,
      radius: 22,
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(18, 16, 14, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(
                          Icons.confirmation_number_outlined,
                          size: 15,
                          color: LuColors.ink3(context),
                        ),
                        const SizedBox(width: 5),
                        Text(
                          ticket.isTmdb ? '想看 · TMDB' : '想看 · 我的库',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.6,
                            color: LuColors.ink3(context),
                          ),
                        ),
                        if (inLibrary) ...[
                          const SizedBox(width: 8),
                          const InLibraryBadge(),
                        ],
                      ],
                    ),
                    const SizedBox(height: 9),
                    Text(
                      ticket.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.3,
                        height: 1.2,
                        color: LuColors.ink(context),
                      ),
                    ),
                    if (ticket.subtitle.isNotEmpty) ...[
                      const SizedBox(height: 5),
                      Text(ticket.subtitle, style: LuText.rowSub(context)),
                    ],
                    const Spacer(),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        Text(
                          ticket.ticketNo,
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            letterSpacing: 1.2,
                            color: LuColors.ink3(context),
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                        const SizedBox(width: 12),
                        if (added != null)
                          Text(
                            '${added.year}-${added.month.toString().padLeft(2, '0')}-${added.day.toString().padLeft(2, '0')} 收票',
                            style: LuText.count(context),
                          ),
                        if (ticket.rating != null && ticket.rating! > 0) ...[
                          const Spacer(),
                          Icon(
                            Icons.star_rounded,
                            size: 14,
                            color: const Color(0xFFFF9F0A),
                          ),
                          const SizedBox(width: 3),
                          Text(
                            ticket.rating!.toStringAsFixed(1),
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                              color: LuColors.ink(context),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
            ),
            _Perforation(color: LuColors.hair(context)),
            // 海报票根联
            Padding(
              padding: const EdgeInsets.all(12),
              child: DiscoverPoster(
                url: ticket.posterUrl,
                title: ticket.title,
                width: 64,
                radius: 10,
              ),
            ),
          ],
        ),
      ),
    );
    return Opacity(
      opacity: preview ? 0.75 : 1,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        onLongPress: onLongPress,
        child: Stack(
          children: [
            card,
            // 齿孔上下缺口：用页面底色圆盖出撕票缺口。
            Positioned(right: 85, top: -9, child: _Notch(dark: dark)),
            Positioned(right: 85, bottom: -9, child: _Notch(dark: dark)),
          ],
        ),
      ),
    );
  }
}

class _Notch extends StatelessWidget {
  const _Notch({required this.dark});

  final bool dark;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 18,
      height: 18,
      decoration: BoxDecoration(
        color: LuColors.page(context),
        shape: BoxShape.circle,
      ),
    );
  }
}

/// 齿孔撕线：一列小圆点。
class _Perforation extends StatelessWidget {
  const _Perforation({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 12,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final count = (constraints.maxHeight / 12).floor();
          return Column(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              for (var i = 0; i < count; i++)
                Container(
                  width: 3.5,
                  height: 3.5,
                  decoration: BoxDecoration(
                    color: color,
                    shape: BoxShape.circle,
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}
