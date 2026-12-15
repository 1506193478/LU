import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';
import 'package:XL/bean/settings/liquid_glass_controller.dart';
import 'package:XL/modules/bangumi/bangumi_item.dart';
import 'package:XL/modules/emby/emby_models.dart';
import 'package:XL/modules/tmdb/tmdb_models.dart';
import 'package:XL/services/discover/library_matcher.dart';
import 'package:XL/services/emby/emby_service.dart';

/// 番剧详情自动检索所有已导入 Emby 服务器（Clara 截图规格）：
/// 有资源显示「片源 · N 台服务器」+ 服务器卡可点击切换；
/// 没有显示「媒体库里还没有这部作品」；没配服务器不显示。
class AnimeEmbySources extends StatefulWidget {
  const AnimeEmbySources({super.key, required this.item});
  final BangumiItem item;
  @override
  State<AnimeEmbySources> createState() => _AnimeEmbySourcesState();
}

class _AnimeEmbySourcesState extends State<AnimeEmbySources> {
  List<({EmbyItem item, EmbyServer server})>? _hits;
  int _searched = 0;

  @override
  void initState() {
    super.initState();
    _search();
  }

  Future<void> _search() async {
    final b = widget.item;
    final probe = TmdbItem(
      id: 0,
      mediaType: TmdbMediaType.tv,
      title: b.nameCn.isNotEmpty ? b.nameCn : b.name,
      originalTitle: b.name,
      releaseDate: DateTime.tryParse(b.airDate),
    );
    final r = await LibraryMatcher.instance.searchAllServersList(probe);
    if (!mounted) return;
    setState(() {
      _hits = r.hits;
      _searched = r.searched;
    });
  }

  @override
  Widget build(BuildContext context) {
    final hits = _hits;
    if (hits == null) {
      return const Padding(
        padding: EdgeInsets.fromLTRB(16, 12, 16, 4),
        child: Row(
          children: [
            SizedBox(
              width: 14,
              height: 14,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            SizedBox(width: 8),
            Text('正在检索服务器资源…', style: TextStyle(fontSize: 13)),
          ],
        ),
      );
    }
    if (_searched == 0) return const SizedBox.shrink();
    if (hits.isEmpty) {
      return const Padding(
        padding: EdgeInsets.fromLTRB(16, 12, 16, 4),
        child: Row(
          children: [
            Icon(Icons.layers_outlined, size: 16),
            SizedBox(width: 8),
            Text('媒体库里还没有这部作品', style: TextStyle(fontSize: 13)),
          ],
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '片源 · ${hits.length} 台服务器',
            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 8),
          SizedBox(
            height: 76,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: hits.length,
              separatorBuilder: (_, _) => const SizedBox(width: 10),
              itemBuilder: (context, i) {
                final hit = hits[i];
                return SizedBox(
                  width: 220,
                  child: LuAdaptiveSurface(
                    radius: 18,
                    padding: const EdgeInsets.all(12),
                    child: InkWell(
                      onTap: () async {
                        await EmbyService.instance.setActive(hit.server.id);
                        if (context.mounted) {
                          context.pushNamed(
                            '/emby/detail',
                            arguments: hit.item,
                          );
                        }
                      },
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Row(
                            children: [
                              const Icon(Icons.dns_rounded, size: 16),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  hit.server.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                              const Icon(
                                Icons.play_circle_fill_rounded,
                                size: 20,
                              ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          Text(
                            hit.item.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 12),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
