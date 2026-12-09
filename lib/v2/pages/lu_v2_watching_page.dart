import 'package:flutter/material.dart';
import 'package:flutter_mobx/flutter_mobx.dart';
import 'package:flutter_modular/flutter_modular.dart';

import 'package:XL/bean/card/network_img_layer.dart';
import 'package:XL/modules/bangumi/bangumi_item.dart';
import 'package:XL/modules/collect/collect_module.dart';
import 'package:XL/pages/collect/collect_controller.dart';
import 'package:XL/theme/glass/lu_glass_kit.dart';
import 'package:XL/theme/glass/lu_glass_tokens.dart';
import 'package:XL/v2/lu_v2_shell.dart';

/// v2「在看」页。
///
/// 形态照 CapyPlayer 的 Watching 页：一张横向的大卡（封面 + 标题 + 进度），
/// 下面接「接下来看」的竖排列表。
class LuV2WatchingPage extends StatelessWidget {
  const LuV2WatchingPage({super.key});

  @override
  Widget build(BuildContext context) {
    final CollectController controller = inject<CollectController>();
    return LuV2PageScaffold(
      title: '在看',
      actions: [
        LuV2GlassAction(
          icon: Icons.history_rounded,
          onTap: () => context.pushNamed('/history'),
          tooltip: '观看历史',
        ),
      ],
      slivers: [
        SliverToBoxAdapter(
          child: Observer(
            builder: (context) {
              final List<CollectedBangumi> watching = controller.collectibles
                  .where((CollectedBangumi e) => e.type == 1)
                  .toList()
                ..sort((a, b) => b.time.compareTo(a.time));

              if (watching.isEmpty) {
                return const _Empty(
                  icon: Icons.play_circle_outline_rounded,
                  title: '还没有在看的番',
                  hint: '追一部番，这里会显示它的进度。',
                );
              }

              final CollectedBangumi head = watching.first;
              final List<CollectedBangumi> rest = watching.skip(1).toList();

              return Padding(
                padding: const EdgeInsets.fromLTRB(
                  LuGlassTokens.pageH,
                  LuGlassTokens.s14,
                  LuGlassTokens.pageH,
                  0,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _HeroCard(item: head),
                    if (rest.isNotEmpty) ...[
                      const SizedBox(height: LuGlassTokens.s20),
                      Padding(
                        padding: const EdgeInsets.only(left: LuGlassTokens.s4),
                        child: Text(
                          '接下来',
                          style: TextStyle(
                            fontSize: LuGlassTokens.fSubtitle,
                            fontWeight: FontWeight.w700,
                            letterSpacing: -0.2,
                            color: LuGlassTokens.ink(context),
                          ),
                        ),
                      ),
                      const SizedBox(height: LuGlassTokens.s10),
                      for (final CollectedBangumi item in rest)
                        Padding(
                          padding:
                              const EdgeInsets.only(bottom: LuGlassTokens.s10),
                          child: _RowCard(item: item),
                        ),
                    ],
                  ],
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

/// 顶部大卡：整张玻璃卡 + 封面铺满 + 底部渐变 + 标题。
class _HeroCard extends StatelessWidget {
  const _HeroCard({required this.item});

  final CollectedBangumi item;

  @override
  Widget build(BuildContext context) {
    final BangumiItem b = item.bangumiItem;
    final String title = b.nameCn.isNotEmpty ? b.nameCn : b.name;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => context.pushNamed('/info/', arguments: b),
      child: SizedBox(
        height: 210,
        child: LuGlassKit.card(
          context: context,
          radius: LuGlassTokens.rCard + 2,
          padding: EdgeInsets.zero,
          clip: true,
          child: Stack(
            fit: StackFit.expand,
            children: [
              _cover(b),
              // 底部渐变：字压在图上，没有这层的话浅色封面会把白字吃掉。
              Positioned.fill(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Colors.transparent,
                        Colors.black.withValues(alpha: 0.10),
                        Colors.black.withValues(alpha: 0.78),
                      ],
                      stops: const [0.30, 0.62, 1],
                    ),
                  ),
                ),
              ),
              Positioned(
                left: LuGlassTokens.s16,
                right: LuGlassTokens.s16,
                bottom: LuGlassTokens.s14,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: LuGlassTokens.fTitle,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.3,
                        color: Colors.white,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      _subtitle(b),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: LuGlassTokens.fFoot,
                        color: Colors.white.withValues(alpha: 0.80),
                      ),
                    ),
                    const SizedBox(height: LuGlassTokens.s12),
                    Row(
                      children: [
                        // 播放按钮：玻璃胶囊，压在封面上要更实一点
                        LuGlassKit.button(
                          context: context,
                          label: '继续观看',
                          primary: true,
                          icon: Icons.play_arrow_rounded,
                          height: 40,
                          onTap: () => context.pushNamed('/info/', arguments: b),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 竖排一行：小封面 + 标题 + 副标题。
class _RowCard extends StatelessWidget {
  const _RowCard({required this.item});

  final CollectedBangumi item;

  @override
  Widget build(BuildContext context) {
    final BangumiItem b = item.bangumiItem;
    final String title = b.nameCn.isNotEmpty ? b.nameCn : b.name;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => context.pushNamed('/info/', arguments: b),
      child: LuGlassKit.card(
        context: context,
        radius: LuGlassTokens.rButton,
        padding: const EdgeInsets.all(LuGlassTokens.s8),
        child: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(9),
              child: SizedBox(width: 54, height: 72, child: _cover(b)),
            ),
            const SizedBox(width: LuGlassTokens.s12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: LuGlassTokens.fRow,
                      fontWeight: FontWeight.w600,
                      color: LuGlassTokens.ink(context),
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    _subtitle(b),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: LuGlassTokens.fCaption,
                      color: LuGlassTokens.ink3(context),
                    ),
                  ),
                ],
              ),
            ),
            Icon(
              Icons.play_circle_fill_rounded,
              size: 30,
              color: LuGlassTokens.blue.withValues(alpha: 0.9),
            ),
          ],
        ),
      ),
    );
  }
}

Widget _cover(BangumiItem b) {
  final String? url = b.images['large'] ?? b.images['common'];
  if (url == null || url.isEmpty) {
    return const ColoredBox(
      color: Color(0xFF2A2A32),
      child: Icon(Icons.broken_image_outlined, size: 22, color: Colors.white24),
    );
  }
  return NetworkImgLayer(
    src: url,
    width: double.infinity,
    height: double.infinity,
  );
}

String _subtitle(BangumiItem b) {
  final String score =
      b.ratingScore > 0 ? b.ratingScore.toStringAsFixed(1) : '';
  final String date = b.airDate;
  final List<String> parts = <String>[
    if (score.isNotEmpty && score != '0') '★ $score',
    if (date.isNotEmpty) date,
    if (b.summary.isNotEmpty) b.summary.replaceAll('\n', ' '),
  ];
  return parts.join(' · ');
}

class _Empty extends StatelessWidget {
  const _Empty({required this.icon, required this.title, required this.hint});

  final IconData icon;
  final String title;
  final String hint;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: LuGlassTokens.pageH,
        vertical: 90,
      ),
      child: Column(
        children: [
          Icon(icon, size: 40, color: LuGlassTokens.ink3(context)),
          const SizedBox(height: LuGlassTokens.s14),
          Text(
            title,
            style: TextStyle(
              fontSize: LuGlassTokens.fSubtitle,
              fontWeight: FontWeight.w600,
              color: LuGlassTokens.ink2(context),
            ),
          ),
          const SizedBox(height: LuGlassTokens.s6),
          Text(
            hint,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: LuGlassTokens.fFoot,
              height: 1.5,
              color: LuGlassTokens.ink3(context),
            ),
          ),
        ],
      ),
    );
  }
}
