import 'dart:async';

import 'package:XL/services/player/syncplay_avatar_message.dart';
import 'package:XL/services/player/syncplay_client.dart';

/// 一起看两个会话控制器共用的小逻辑。
///
/// 背景：独立页 `SyncPlayController`（ChangeNotifier，约 1200 行）与
/// 播放器内 `PlayerSyncPlayController`（MobX，约 1440 行）是两条独立
/// 连接（进播放器时前者断开、后者接管房间），状态系统与生命周期都
/// 不同，**不适合合并成一个类**。但协议层的小逻辑此前是两份手抄，
/// 改一处漏一处（头像广播三道保险就是典型）。这里收敛真正相同的
/// 部分，行为与原实现逐字一致；剩余差异（错误处理、房主兜底、
/// 播放同步/投票/追赶等播放器专属逻辑）留在各自控制器里，
/// 见 DESIGN.md「状态管理约定」与本文件注释。

/// 当前房主用户名。
///
/// [fallbackToFirst]：独立页在服务端没给控场标记时退回名单第一个人
/// （用于刷新前后对比房主是否换人）；播放器侧则返回 null（拿不准就
/// 不宣布易主）。这个差异是刻意的，不要「统一」掉。
String? syncPlayHostUsername(
  Iterable<SyncPlayUserInfo> members, {
  bool fallbackToFirst = false,
}) {
  SyncPlayUserInfo? first;
  for (final member in members) {
    first ??= member;
    if (member.isController) return member.username;
  }
  return fallbackToFirst ? first?.username : null;
}

/// 聊天列表封顶追加：超过 [cap] 条丢最旧一条（两边原实现都是 200）。
void syncPlayAppendCapped<T>(List<T> list, T item, {int cap = 200}) {
  list.add(item);
  if (list.length > cap) {
    list.removeAt(0);
  }
}

/// 顺序发送分片消息，片间可选间隔（防服务端刷屏保护）。
Future<void> syncPlaySendChunks(
  Future<void> Function(String chunk) send,
  Iterable<String> chunks, {
  Duration? interval,
}) async {
  for (final chunk in chunks) {
    await send(chunk);
    if (interval != null) {
      await Future<void>.delayed(interval);
    }
  }
}

/// 头像广播的准备器：编码 + 三道保险中的两道（分片上限、30 秒冷却
/// 去重），第三道（片间间隔）由调用方用 [syncPlaySendChunks] 的
/// interval 保证。
///
/// 三道保险缺一不可（踩过的坑：一次广播二三十条聊天消息会触发
/// 服务端刷屏保护，被踢下线 → 重连 → 再广播 → 死循环）。
/// 返回 null = 这次不发（没设头像 / 编码失败 / 冷却中 / 分片超限），
/// 都是预期行为，不是错误。
class SyncPlayAvatarBroadcaster {
  String _lastB64 = '';
  DateTime? _lastBroadcastAt;

  static const Duration cooldown = Duration(seconds: 30);

  Future<List<String>?> prepareChunks(String avatarPath) async {
    final String? b64 = await encodeLocalAvatar(avatarPath);
    if (b64 == null) return null;
    final DateTime now = DateTime.now();
    if (b64 == _lastB64 &&
        _lastBroadcastAt != null &&
        now.difference(_lastBroadcastAt!) < cooldown) {
      return null;
    }
    final List<String> chunks = SyncPlayAvatarMessage(b64).encodeChunks();
    if (chunks.length > SyncPlayAvatarMessage.maxChunks) return null;
    _lastB64 = b64;
    _lastBroadcastAt = now;
    return chunks;
  }
}
