import 'package:XL/services/storage/storage.dart';

/// Emby 首页轨道显隐（Swiftfin 式首页定制）。
class EmbyHomePrefs {
  EmbyHomePrefs._();

  static const rails = <String, String>{
    'resume': '继续观看',
    'cross': '其他服务器',
    'libraries': '我的媒体与各库',
    'media': '音乐 / 有声书',
    'live': '直播',
  };

  static Set<String> get hidden => GStorage.getSetting(
    SettingsKeys.embyHomeHiddenRails,
  ).split(',').where((e) => e.isNotEmpty).toSet();

  static bool visible(String rail) => !hidden.contains(rail);

  static Future<void> setVisible(String rail, bool show) async {
    final next = hidden;
    if (show) {
      next.remove(rail);
    } else {
      next.add(rail);
    }
    await GStorage.putSetting(SettingsKeys.embyHomeHiddenRails, next.join(','));
  }
}
