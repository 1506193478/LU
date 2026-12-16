import 'package:flutter/material.dart';

import 'package:XL/pages/emby/emby_preview_style.dart';

import 'local_media_service.dart';

/// 封面网格：一行 3 个，封面（16:9 抽帧）+ 时长角标 + 名称两行。
/// tile 建出来才懒加载封面/时长（见 LocalMediaMetaService 限并发），
/// 抽帧失败占位图标，文件失效角标「已失效」。
class LocalMediaGrid extends StatelessWidget {
  const LocalMediaGrid({
    super.key,
    required this.items,
    required this.onTap,
    this.onLongPress,
    this.shrinkWrap = false,
    this.physics,
    this.padding = const EdgeInsets.fromLTRB(14, 8, 14, 40),
  });

  final List<LocalMediaItem> items;
  final void Function(LocalMediaItem item, int index) onTap;
  final void Function(LocalMediaItem item, int index)? onLongPress;
  final bool shrinkWrap;
  final ScrollPhysics? physics;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final cellWidth = (constraints.maxWidth - padding.horizontal - 16) / 3;
        final extent = cellWidth * 9 / 16 + 46;
        return GridView.builder(
          shrinkWrap: shrinkWrap,
          physics: physics,
          padding: padding,
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 3,
            crossAxisSpacing: 8,
            mainAxisSpacing: 14,
            mainAxisExtent: extent,
          ),
          itemCount: items.length,
          itemBuilder: (context, i) => LocalMediaTile(
            item: items[i],
            onTap: () => onTap(items[i], i),
            onLongPress: onLongPress == null
                ? null
                : () => onLongPress!(items[i], i),
          ),
        );
      },
    );
  }
}

class LocalMediaTile extends StatefulWidget {
  const LocalMediaTile({
    super.key,
    required this.item,
    required this.onTap,
    this.onLongPress,
  });

  final LocalMediaItem item;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  @override
  State<LocalMediaTile> createState() => _LocalMediaTileState();
}

class _LocalMediaTileState extends State<LocalMediaTile> {
  LocalMediaMeta? _meta;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(LocalMediaTile old) {
    super.didUpdateWidget(old);
    if (old.item.path != widget.item.path) {
      _meta = null;
      _load();
    }
  }

  Future<void> _load() async {
    final meta = await LocalMediaMetaService.instance.metaFor(widget.item.path);
    if (mounted && widget.item.path.isNotEmpty) {
      setState(() => _meta = meta);
    }
  }

  @override
  Widget build(BuildContext context) {
    final dark = LuColors.isDark(context);
    final meta = _meta;
    final duration = LocalMediaMetaService.formatDuration(meta?.durationMs);
    return GestureDetector(
      onTap: widget.onTap,
      onLongPress: widget.onLongPress,
      behavior: HitTestBehavior.opaque,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AspectRatio(
            aspectRatio: 16 / 9,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  ColoredBox(
                    color: dark
                        ? const Color(0xFF26262C)
                        : const Color(0xFFE4E4EA),
                    child: meta?.coverFile != null
                        ? Image.file(
                            meta!.coverFile!,
                            fit: BoxFit.cover,
                            cacheWidth: 360,
                            errorBuilder: (_, _, _) => _placeholder(dark),
                          )
                        : _placeholder(dark),
                  ),
                  if (duration.isNotEmpty)
                    Positioned(right: 5, bottom: 5, child: _badge(duration)),
                  if (meta?.missing == true)
                    Positioned(left: 5, bottom: 5, child: _badge('已失效')),
                ],
              ),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            widget.item.name,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 12.5,
              height: 1.25,
              fontWeight: FontWeight.w500,
              color: LuColors.ink(context),
            ),
          ),
        ],
      ),
    );
  }

  Widget _placeholder(bool dark) => Center(
    child: Icon(
      Icons.movie_outlined,
      size: 26,
      color: dark ? Colors.white24 : const Color(0xFFB9B9C2),
    ),
  );

  Widget _badge(String text) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
    decoration: BoxDecoration(
      color: Colors.black.withValues(alpha: 0.62),
      borderRadius: BorderRadius.circular(5),
    ),
    child: Text(
      text,
      style: const TextStyle(
        fontSize: 10.5,
        fontWeight: FontWeight.w600,
        color: Colors.white,
      ),
    ),
  );
}
