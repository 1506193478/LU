import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';

import 'package:XL/bean/settings/liquid_glass_controller.dart';
import 'package:XL/modules/emby/emby_models.dart';
import 'package:XL/modules/emby/emby_urls.dart';
import 'package:XL/pages/emby/emby_media_pages.dart';
import 'package:XL/pages/emby/emby_preview_style.dart';
import 'package:XL/pages/emby/emby_style.dart';
import 'package:XL/services/emby/emby_service.dart';

/// 多协议统一媒体库（Moonfin 式）：所有 Emby/Jellyfin 服务器的
/// 最近电影/剧集合并成一份，同名同年合并成一张卡，卡上标来源，
/// 点来源切到那台服务器进详情。统一继续观看也在顶部。
class LuUnifiedLibraryPage extends StatefulWidget {
  const LuUnifiedLibraryPage({super.key});

  @override
  State<LuUnifiedLibraryPage> createState() => _LuUnifiedLibraryPageState();
}

class _Merged {
  _Merged(this.item, this.server);
  final EmbyItem item;
  final EmbyServer server;
  final List<(EmbyServer, EmbyItem)> sources = [];
}

class _LuUnifiedLibraryPageState extends State<LuUnifiedLibraryPage> {
  late Future<(List<_Merged>, List<(EmbyServer, EmbyItem)>, int)> _future =
      _load();

  void _refresh() => setState(() => _future = _load());

  Future<(List<_Merged>, List<(EmbyServer, EmbyItem)>, int)> _load() async {
    final service = EmbyService.instance;
    await service.load();
    final merged = <String, _Merged>{};
    final resume = <(EmbyServer, EmbyItem)>[];
    var failures = 0;
    await Future.wait([
      for (final server in service.servers)
        () async {
          final client = service.clientFor(server);
          try {
            final items = await client.fetchLatest(
              userId: server.userId,
              limit: 40,
            );
            for (final item in items) {
              if (!item.isMovie && !item.isSeries) continue;
              final key =
                  '${item.name.trim().toLowerCase()}|${item.productionYear ?? ''}|${item.type}';
              final entry = merged.putIfAbsent(
                key,
                () => _Merged(item, server),
              );
              entry.sources.add((server, item));
            }
          } catch (_) {
            failures++;
          }
          try {
            final r = await client.fetchResume(userId: server.userId);
            resume.addAll([for (final item in r) (server, item)]);
          } catch (_) {}
        }(),
    ]);
    final list = merged.values.toList()
      ..sort((a, b) => b.sources.length.compareTo(a.sources.length));
    return (list, resume, failures);
  }

  Future<void> _open(EmbyServer server, EmbyItem item) async {
    await EmbyService.instance.setActive(server.id);
    if (!mounted) return;
    // 类型路由：直播/音乐/有声书/专辑走专用页，只有影视进详情。
    if (await openEmbyMediaItem(context, item, server: server)) return;
    if (!mounted) return;
    context.pushNamed('/emby/detail', arguments: item);
  }

  @override
  Widget build(BuildContext context) {
    return EmbyPageShell(
      title: '统一媒体库',
      subtitle: '所有服务器合并 · 同名多来源',
      body: FutureBuilder<(List<_Merged>, List<(EmbyServer, EmbyItem)>, int)>(
        future: _future,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          final (merged, resume, failures) =
              snapshot.data ?? (<_Merged>[], <(EmbyServer, EmbyItem)>[], 0);
          if (merged.isEmpty && resume.isEmpty) {
            final serverCount = EmbyService.instance.servers.length;
            final failed = serverCount > 0 && failures >= serverCount;
            return Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(failed ? '服务器连不上，检查网络后重试' : '还没有可合并的服务器内容'),
                  const SizedBox(height: 12),
                  TextButton(onPressed: _refresh, child: const Text('重试')),
                ],
              ),
            );
          }
          return RefreshIndicator(
            onRefresh: () async => _refresh(),
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
              children: [
                if (resume.isNotEmpty) ...[
                  Text('统一继续观看', style: LuText.section(context)),
                  const SizedBox(height: 10),
                  SizedBox(
                    height: 150,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      itemCount: resume.length,
                      separatorBuilder: (_, __) => const SizedBox(width: 12),
                      itemBuilder: (context, i) {
                        final (server, item) = resume[i];
                        return SizedBox(
                          width: 100,
                          child: GestureDetector(
                            onTap: () => _open(server, item),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                AspectRatio(
                                  aspectRatio: 2 / 3,
                                  child: ClipRRect(
                                    borderRadius: BorderRadius.circular(12),
                                    child: EmbyImage(
                                      url: embyImageUrl(
                                        serverUrl: server.url,
                                        itemId: item.id,
                                        accessToken: server.accessToken,
                                        tag: item.primaryImageTag,
                                      ),
                                      headers: embyAuthHeaders(server),
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 5),
                                Text(
                                  item.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                Text(
                                  server.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: LuText.count(context),
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                  const SizedBox(height: 22),
                ],
                Text(
                  '最近入库合并（${merged.length}）',
                  style: LuText.section(context),
                ),
                const SizedBox(height: 10),
                for (final entry in merged)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SizedBox(
                          width: 72,
                          child: AspectRatio(
                            aspectRatio: 2 / 3,
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(12),
                              child: EmbyImage(
                                url: embyImageUrl(
                                  serverUrl: entry.server.url,
                                  itemId: entry.item.id,
                                  accessToken: entry.server.accessToken,
                                  tag: entry.item.primaryImageTag,
                                ),
                                headers: embyAuthHeaders(entry.server),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                entry.item.name,
                                style: const TextStyle(
                                  fontSize: 15.5,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                entry.item.cardSubtitle,
                                style: LuText.count(context),
                              ),
                              const SizedBox(height: 8),
                              Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                children: [
                                  for (final (server, item) in entry.sources)
                                    LuAdaptiveChip(
                                      label: server.name,
                                      icon: Icons.dns_rounded,
                                      onTap: () => _open(server, item),
                                    ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }
}
