import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:XL/services/network/image_file_service.dart';

class ProxyAwareImageCacheManager extends CacheManager with ImageCacheManager {
  static final ProxyAwareImageCacheManager instance =
      ProxyAwareImageCacheManager._(ImageFileService());

  ProxyAwareImageCacheManager._(this._fileService)
    : super(
        Config(
          DefaultCacheManager.key,
          fileService: _fileService,
          // 海报墙是图片大户：不设上限时磁盘缓存能涨到几个 GB。
          // 800 个对象 / 30 天过期，够覆盖常用库，超了按 LRU 清。
          maxNrOfCacheObjects: 800,
          stalePeriod: const Duration(days: 30),
        ),
      );

  final ImageFileService _fileService;

  @override
  Future<void> dispose() async {
    _fileService.close();
    await super.dispose();
  }
}
