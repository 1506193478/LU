import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// 局域网里发现到的一台 Emby / Jellyfin 服务器。
class DiscoveredServer {
  const DiscoveredServer({required this.name, required this.address, this.id});

  final String name;

  /// 形如 http://192.168.1.10:8096
  final String address;
  final String? id;
}

/// Emby 官方局域网发现协议：UDP 7359 广播 "who is EmbyServer?"，
/// 服务器回 JSON {Address, Name, Id}。Jellyfin 兼容同一协议。
Future<List<DiscoveredServer>> discoverEmbyServers({
  Duration timeout = const Duration(seconds: 3),
}) async {
  final found = <String, DiscoveredServer>{};
  RawDatagramSocket? socket;
  try {
    socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
    socket.broadcastEnabled = true;
    final sub = socket.listen((event) {
      if (event != RawSocketEvent.read) return;
      final datagram = socket!.receive();
      if (datagram == null) return;
      try {
        final json = jsonDecode(utf8.decode(datagram.data));
        if (json is! Map) return;
        final address = (json['Address'] as String?)?.trim() ?? '';
        if (address.isEmpty) return;
        found[address] = DiscoveredServer(
          name: (json['Name'] as String?)?.trim().isNotEmpty == true
              ? json['Name'] as String
              : 'Emby 服务器',
          address: address,
          id: json['Id'] as String?,
        );
      } catch (_) {
        // 不是发现协议的回包，忽略。
      }
    });
    final payload = utf8.encode('who is EmbyServer?');
    socket.send(payload, InternetAddress('255.255.255.255'), 7359);
    // 再补一发，UDP 广播容易丢包。
    await Future<void>.delayed(const Duration(milliseconds: 600));
    socket.send(payload, InternetAddress('255.255.255.255'), 7359);
    await Future<void>.delayed(timeout);
    await sub.cancel();
  } catch (_) {
    // 没有网络权限/不支持广播时静默返回已发现的（可能为空）。
  } finally {
    socket?.close();
  }
  return found.values.toList();
}
