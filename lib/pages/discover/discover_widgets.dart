import 'dart:ui' show ImageFilter;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:XL/bean/settings/liquid_glass_controller.dart';
import 'package:XL/bean/widget/lu_tokens.dart';
import 'package:XL/modules/tmdb/tmdb_config.dart';
import 'package:XL/modules/tmdb/tmdb_models.dart';
import 'package:XL/pages/emby/emby_preview_style.dart';
import 'package:XL/request/clients/tmdb_client.dart';
import 'package:XL/services/discover/watchlist_store.dart';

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
        final dark = LuColors.isDark(context);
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
                      : LuSurfacePalette.lightGlassTop.withValues(alpha: 0.78),
                  borderRadius: borderRadius,
                  border: Border.all(
                    color: dark
                        ? Colors.white.withValues(alpha: 0.16)
                        : Colors.white.withValues(alpha: 0.38),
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
              color: LuColors.card(context),
              borderRadius: borderRadius,
              border: Border.all(color: LuColors.hair(context), width: 0.8),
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
    // 已存下来的 TMDB 图片完整 URL（票根等）按当前图片代理改写；
    // Emby/Bangumi 图片原样。先同步一次当前配置再改写。
    TmdbClient.instance.config;
    final resolvedUrl = TmdbConfig.current.rewriteImageUrl(url);
    if (resolvedUrl == null || resolvedUrl.isEmpty) return placeholder;
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: CachedNetworkImage(
        imageUrl: resolvedUrl,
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
                  const Positioned(top: 6, right: 6, child: InLibraryBadge())
                else
                  ValueListenableBuilder<int>(
                    valueListenable: WatchlistStore.instance.revision,
                    builder: (context, _, __) =>
                        WatchlistStore.instance.containsTmdb(item)
                        ? const Positioned(
                            top: 6,
                            right: 6,
                            child: _WatchlistBadge(),
                          )
                        : const SizedBox.shrink(),
                  ),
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
                color: LuColors.ink(context),
              ),
            ),
            const SizedBox(height: 2),
            Text(
              item.metaLine,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: LuText.count(context),
            ),
          ],
        ),
      ),
    );
  }
}

class _WatchlistBadge extends StatelessWidget {
  const _WatchlistBadge();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: const Color(0xE6FF9F0A),
        borderRadius: BorderRadius.circular(999),
      ),
      child: const Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.confirmation_number_rounded,
            size: 11,
            color: Colors.white,
          ),
          SizedBox(width: 3),
          Text(
            '想看',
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

/// TMDB 连接设置弹层。发现页与 Emby 设置枢纽共用，返回 true
/// 表示已保存。四项都可自定义、留空用内置；内置 Key 不展示，
/// Key 框留空即表示正在用内置。
Future<bool> showTmdbApiKeyDialog(BuildContext context) async {
  final client = TmdbClient.instance;
  final current = client.config;
  final keyController = TextEditingController(text: current.customApiKey);
  final apiBaseController = TextEditingController(
    text: current.customApiBaseUrl,
  );
  final apiProxyController = TextEditingController(
    text: current.customApiProxyUrl,
  );
  final imageProxyController = TextEditingController(
    text: current.customImageProxyUrl,
  );
  String? errorText;
  String? testResult;
  var testing = false;

  TmdbConfig draft() => TmdbConfig(
    customApiKey: keyController.text,
    customApiBaseUrl: apiBaseController.text,
    customApiProxyUrl: apiProxyController.text,
    customImageProxyUrl: imageProxyController.text,
  );

  String? validate() {
    if (!TmdbConfig.isValidCustomUrl(apiBaseController.text)) {
      return '接口地址无效，需以 http:// 或 https:// 开头';
    }
    if (!TmdbConfig.isValidCustomUrl(
      apiProxyController.text,
      allowDisable: true,
    )) {
      return 'API 代理地址无效，需以 http:// 或 https:// 开头（填 - 关闭代理）';
    }
    if (!TmdbConfig.isValidCustomUrl(imageProxyController.text)) {
      return '图片代理地址无效，需以 http:// 或 https:// 开头';
    }
    return null;
  }

  final saved = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => StatefulBuilder(
      builder: (dialogContext, setState) => AlertDialog(
        title: const Text('TMDB 连接设置'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                '已内置接口、代理与 API Key，开箱即用。下面四项都可'
                '自定义，留空即用内置值；填写后覆盖内置，清空恢复。',
                style: TextStyle(fontSize: 13, height: 1.5),
              ),
              const SizedBox(height: 14),
              TextField(
                controller: keyController,
                obscureText: true,
                autocorrect: false,
                enableSuggestions: false,
                decoration: const InputDecoration(
                  labelText: 'API Key / Read Access Token',
                  hintText: '内置 Key 已启用，留空使用内置；填写则覆盖',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: apiBaseController,
                autocorrect: false,
                enableSuggestions: false,
                keyboardType: TextInputType.url,
                decoration: const InputDecoration(
                  labelText: '接口地址',
                  hintText: TmdbConfig.defaultApiBaseUrl,
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: apiProxyController,
                autocorrect: false,
                enableSuggestions: false,
                keyboardType: TextInputType.url,
                decoration: const InputDecoration(
                  labelText: 'API 代理地址',
                  hintText: TmdbConfig.defaultApiProxyUrl,
                  helperText: '请求走「代理地址 + 接口路径」；填 - 关闭代理直连',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: imageProxyController,
                autocorrect: false,
                enableSuggestions: false,
                keyboardType: TextInputType.url,
                decoration: const InputDecoration(
                  labelText: '图片代理地址',
                  hintText: TmdbConfig.defaultImageProxyUrl,
                  helperText: '海报/背景/logo 等图片走此地址拼接尺寸与路径',
                  border: OutlineInputBorder(),
                ),
              ),
              if (errorText != null) ...[
                const SizedBox(height: 10),
                Text(
                  errorText!,
                  style: TextStyle(
                    fontSize: 13,
                    color: Theme.of(dialogContext).colorScheme.error,
                  ),
                ),
              ],
              if (testResult != null) ...[
                const SizedBox(height: 10),
                Text(testResult!, style: const TextStyle(fontSize: 13)),
              ],
              const SizedBox(height: 6),
              Wrap(
                spacing: 4,
                children: [
                  TextButton.icon(
                    onPressed: testing
                        ? null
                        : () async {
                            final invalid = validate();
                            if (invalid != null) {
                              setState(() {
                                errorText = invalid;
                                testResult = null;
                              });
                              return;
                            }
                            setState(() {
                              testing = true;
                              errorText = null;
                              testResult = null;
                            });
                            final failure = await client.testConnection(
                              draft(),
                            );
                            if (dialogContext.mounted) {
                              setState(() {
                                testing = false;
                                testResult = failure == null
                                    ? '连接成功，当前配置可用'
                                    : '连接失败：$failure';
                              });
                            }
                          },
                    icon: testing
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.network_check_rounded, size: 16),
                    label: const Text('测试连接'),
                  ),
                  TextButton.icon(
                    onPressed: () => launchUrl(
                      Uri.parse('https://www.themoviedb.org/settings/api'),
                      mode: LaunchMode.externalApplication,
                    ),
                    icon: const Icon(Icons.open_in_new_rounded, size: 16),
                    label: const Text('去 TMDB 申请自己的 Key（免费）'),
                  ),
                ],
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () async {
              final invalid = validate();
              if (invalid != null) {
                setState(() => errorText = invalid);
                return;
              }
              await client.saveConfig(
                apiKey: keyController.text,
                apiBaseUrl: apiBaseController.text,
                apiProxyUrl: apiProxyController.text,
                imageProxyUrl: imageProxyController.text,
              );
              if (dialogContext.mounted) {
                Navigator.of(dialogContext).pop(true);
              }
            },
            child: const Text('保存'),
          ),
        ],
      ),
    ),
  );
  keyController.dispose();
  apiBaseController.dispose();
  apiProxyController.dispose();
  imageProxyController.dispose();
  return saved ?? false;
}

/// 没配凭据时的整页引导（不是报错页）。
class TmdbSetupPrompt extends StatelessWidget {
  const TmdbSetupPrompt({super.key, required this.onConfigured});

  final VoidCallback onConfigured;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 24, 16, 24),
      child: LuGlassCard(
        padding: const EdgeInsets.fromLTRB(16, 22, 16, 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Icon(
              Icons.explore_rounded,
              size: 34,
              color: Color(0xFF3A5680),
            ),
            const SizedBox(height: 12),
            Text(
              'TMDB 连接设置',
              style: TextStyle(
                fontSize: 19,
                fontWeight: FontWeight.w800,
                color: LuColors.ink(context),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              '趋势、热门、筛选和剧集更新日历都来自 TMDB，已内置'
              '接口、代理与 API Key。如果加载不出来，可在连接设置里'
              '换自己的 Key 或代理地址；已经在你 Emby 库里的片子会'
              '直接标上「已在库」，点开就能播。',
              style: TextStyle(
                fontSize: 13.5,
                height: 1.55,
                color: LuColors.ink2(context),
              ),
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: () async {
                if (await showTmdbApiKeyDialog(context)) onConfigured();
              },
              icon: const Icon(Icons.key_rounded, size: 18),
              label: const Text('TMDB 连接设置'),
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
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: LuGlassCard(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        child: Row(
          children: [
            Icon(
              Icons.cloud_off_rounded,
              size: 20,
              color: LuColors.ink3(context),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                message,
                style: TextStyle(fontSize: 13, color: LuColors.ink2(context)),
              ),
            ),
            TextButton(onPressed: onRetry, child: const Text('重试')),
          ],
        ),
      ),
    );
  }
}
