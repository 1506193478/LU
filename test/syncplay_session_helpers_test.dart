import 'package:flutter_test/flutter_test.dart';
import 'package:XL/services/player/syncplay_client.dart';
import 'package:XL/services/player/syncplay_session_helpers.dart';

void main() {
  group('syncPlayHostUsername', () {
    test('有控场标记时返回房主', () {
      const members = [
        SyncPlayUserInfo(username: 'a'),
        SyncPlayUserInfo(username: 'b', isController: true),
      ];
      expect(syncPlayHostUsername(members), 'b');
      expect(syncPlayHostUsername(members, fallbackToFirst: true), 'b');
    });

    test('无标记时两边兜底不同：独立页退回第一个、播放器返回 null', () {
      const members = [
        SyncPlayUserInfo(username: 'a'),
        SyncPlayUserInfo(username: 'b'),
      ];
      expect(syncPlayHostUsername(members), isNull);
      expect(syncPlayHostUsername(members, fallbackToFirst: true), 'a');
      expect(syncPlayHostUsername(const []), isNull);
      expect(
        syncPlayHostUsername(const [], fallbackToFirst: true),
        isNull,
      );
    });
  });

  group('syncPlayAppendCapped', () {
    test('超过上限丢最旧一条', () {
      final list = <int>[1, 2, 3];
      syncPlayAppendCapped(list, 4, cap: 3);
      expect(list, [2, 3, 4]);
      syncPlayAppendCapped(list, 5, cap: 10);
      expect(list, [2, 3, 4, 5]);
    });
  });

  group('syncPlaySendChunks', () {
    test('按顺序发送全部分片', () async {
      final sent = <String>[];
      await syncPlaySendChunks(
        (chunk) async => sent.add(chunk),
        ['a', 'b', 'c'],
      );
      expect(sent, ['a', 'b', 'c']);
    });
  });

  group('SyncPlayAvatarBroadcaster', () {
    test('没设头像（空路径）不广播', () async {
      final broadcaster = SyncPlayAvatarBroadcaster();
      expect(await broadcaster.prepareChunks(''), isNull);
    });
  });
}
