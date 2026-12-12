import 'dart:ui' show ImageFilter;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:XL/bean/settings/liquid_glass_controller.dart';
import 'package:XL/modules/tmdb/tmdb_models.dart';
import 'package:XL/pages/emby/emby_preview_style.dart';
import 'package:XL/request/clients/tmdb_client.dart';

/// 发现模块的双材质卡片：液态玻璃开 = 半透明 + 背景模糊 + 高光描边；
/// 关 = 同布局的优化实色卡。只换材质，不换版式（与全局规则一致）。
class LuGlassCard extends StatelessWidget {
  const LuGlassCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(16),
    this.radius = 20,
    this.onTap,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final double radius;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return LuGlassBuilder(
      builder: (context, state) {
        final dark = PvColors.isDark(context);
        final borderRadius = BorderRadius.circular(radius);
        Widget card;
        if (state.enabled) {
          card = ClipRRect(
            borderRadius: borderRadius,
            child: BackdropFilter(
              filter: ImageFilter.blur(
                sigmaX: state.frostEnabled ? 18 : 12,
                sigmaY: state.frostEnabled ? 18 : 12,
              ),
              child: Container(
                padding: padding,
                decoration: BoxDecoration(
                  color: dark
                      ? Colors.white.withValues(alpha: 0.08)
                      : Colors.white.withValues(alpha: 0.55),
                  borderRadius: borderRadius,
                  border: Border.all(
                    color: dark
                        ? Colors.white.withValues(alpha: 0.16)
                        : Colors.white.withValues(alpha: 0.7),
                    width: 0.8,
                  ),
                ),
                child: child,
              ),
            ),
          );
        } else {
          card = Container(
            padding: padding,
            decoration: BoxDecoration(
              color: PvColors.card(context),
              borderRadius: borderRadius,
              border: Border.all(color: PvColors.hair(context), width: 0.8),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: dark ? 0.3 : 0.06),
                  blurRadius: 14,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            child: child,
          );
        }
        if (onTap == null) return card;
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: card,
        );
      },
    );
  }
}

/// 海报图：有图走缓存网络图，没图给渐变占位 + 首字，不留白块。
class DiscoverPoster extends StatelessWidget {
  const DiscoverPoster({
    super.key,
    required this.url,
    required this.title,
    this.width = 104,
    this.radius = 14,
  });

  final String? url;
  final String title;
  final double width;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final height = width * 1.5;
    final placeholder = Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF3A5680), Color(0xFF7A5EA8)],
        ),
        borderRadius: BorderRadius.circular(radius),
      ),
      alignment: Alignment.center,
      padding: const EdgeInsets.all(8),
      child: Text(
        title.isEmpty ? 'LU' : title.characters.first,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 26,
          fontWeight: FontWeight.w800,
        ),
      ),
    );
    if (url == null || url!.isEmpty) return placeholder;
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: CachedNetworkImage(
        imageUrl: url!,
        width: width,
        height: height,
        fit: BoxFit.cover,
        placeholder: (_, __) => placeholder,
        errorWidget: (_, __, ___) => placeholder,
      ),
    );
  }
}

/// 「已在库」徽标：贴在海报右上角。
class InLibraryBadge extends StatelessWidget {
  const InLibraryBadge({super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: const Color(0xFF2FBF5C),
        borderRadius: BorderRadius.circular(999),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.25),
            blurRadius: 6,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: const Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.check_rounded, size: 11, color: Colors.white),
          SizedBox(width: 2),
          Text(
            '已在库',
            style: TextStyle(
              color: Colors.white,
              fontSize: 10.5,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}

/// 横滑海报卡（发现模块行内）。
class TmdbPosterCard extends StatelessWidget {
  const TmdbPosterCard({
    super.key,
    required this.item,
    required this.onTap,
    this.inLibrary = false,
  });

  final TmdbItem item;
  final VoidCallback onTap;
  final bool inLibrary;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: SizedBox(
        width: 104,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Stack(
              children: [
                DiscoverPoster(url: item.posterUrl, title: item.title),
                if (inLibrary)
                  const Positioned(top: 6, right: 6, child: InLibraryBadge()),
              ],
            ),
            const SizedBox(height: 7),
            Text(
              item.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: PvColors.ink(context),
              ),
            ),
            const SizedBox(height: 2),
            Text(
              item.metaLine,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: PvText.count(context),
            ),
          ],
        ),
      ),
    );
  }
}

/// 填 TMDB 凭据的弹层。发现页配置引导与 Emby 设置枢纽共用。
/// 返回 true 表示已保存。
Future<bool> showTmdbApiKeyDialog(BuildContext context) async {
  final controller =
      TextEditingController(text: TmdbClient.instance.apiKey);
  final saved = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: const Text('TMDB API Key'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            '发现页的数据来自 TMDB，需要你自己的免费凭据。'
            '在 themoviedb.org 注册后，到「设置 → API」复制 '
            'API Key（v3）或 Read Access Token（v4）填进来，两种都行。'
            '凭据只存在这台设备的钥匙串里。',
            style: TextStyle(fontSize: 13, height: 1.5),
          ),
          const SizedBox(height: 14),
          TextField(
            controller: controller,
            obscureText: true,
            autocorrect: false,
            enableSuggestions: false,
            decoration: const InputDecoration(
              labelText: 'API Key / Read Access Token',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 6),
          TextButton.icon(
            onPressed: () => launchUrl(
              Uri.parse('https://www.themoviedb.org/settings/api'),
              mode: LaunchMode.externalApplication,
            ),
            icon: const Icon(Icons.open_in_new_rounded, size: 16),
            label: const Text('去 TMDB 申请（免费）'),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () async {
            await TmdbClient.instance.saveApiKey(controller.text);
            if (dialogContext.mounted) {
              Navigator.of(dialogContext).pop(true);
            }
          },
          child: const Text('保存'),
        ),
      ],
    ),
  );
  controller.dispose();
  return saved ?? false;
}

/// 没配凭据时的整页引导（不是报错页）。
class TmdbSetupPrompt extends StatelessWidget {
  const TmdbSetupPrompt({super.key, required this.onConfigured});

  final VoidCallback onConfigured;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 24, 20, 24),
      child: LuGlassCard(
        padding: const EdgeInsets.fromLTRB(20, 22, 20, 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Icon(Icons.explore_rounded,
                size: 34, color: Color(0xFF3A5680)),
            const SizedBox(height: 12),
            Text(
              '先连接 TMDB',
              style: TextStyle(
                fontSize: 19,
                fontWeight: FontWeight.w800,
                color: PvColors.ink(context),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              '趋势、热门、筛选和剧集更新日历都来自 TMDB。'
              '填一次你自己的免费 API Key 就能用；'
              '已经在你 Emby 库里的片子会直接标上「已在库」，点开就能播。',
              style: TextStyle(
                fontSize: 13.5,
                height: 1.55,
                color: PvColors.ink2(context),
              ),
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: () async {
                if (await showTmdbApiKeyDialog(context)) onConfigured();
              },
              icon: const Icon(Icons.key_rounded, size: 18),
              label: const Text('填写 API Key'),
            ),
          ],
        ),
      ),
    );
  }
}

/// 发现模块的错误/空状态小卡（单模块失败不拖垮整页）。
class DiscoverInlineError extends StatelessWidget {
  const DiscoverInlineError({
    super.key,
    required this.message,
    required this.onRetry,
  });

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: LuGlassCard(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        child: Row(
          children: [
            Icon(Icons.cloud_off_rounded,
                size: 20, color: PvColors.ink3(context)),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                message,
                style: TextStyle(
                    fontSize: 13, color: PvColors.ink2(context)),
              ),
            ),
            TextButton(onPressed: onRetry, child: const Text('重试')),
          ],
        ),
      ),
    );
  }
}
