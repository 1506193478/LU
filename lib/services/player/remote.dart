import 'dart:async';
import 'dart:io';

import 'package:dlna_dart/dlna.dart';
import 'package:flutter/material.dart';
import 'package:XL/bean/dialog/dialog_helper.dart';
import 'package:XL/bean/widget/clay.dart';
import 'package:XL/services/logging/logger.dart';
import 'package:XL/services/platform/cast_service.dart';

/// 从 UPnP deviceType（`urn:schemas-upnp-org:device:MediaRenderer:1`）
/// 里安全地取出设备类型名。格式不对时返回空字符串，绝不越界崩溃——
/// 局域网里什么设备都有，deviceType 不能假设是标准格式。
String dlnaDeviceTypeName(String deviceType) {
  final parts = deviceType.split(':');
  if (parts.length >= 4 && parts[3].trim().isNotEmpty) {
    return parts[3].trim();
  }
  return deviceType.trim();
}

class RemotePlay {
  Future<void> castVideo(String video, String referer) async {
    final searcher = DLNAManager();
    final dlna = await searcher.start();
    List<Widget> dlnaDevice = [];
    StreamSubscription<Map<String, DLNADevice>>? subscription;
    var disposed = false;
    var searching = false;

    Future<void> stopAll() async {
      disposed = true;
      await subscription?.cancel();
      subscription = null;
      try {
        searcher.stop();
      } catch (e) {
        KazumiLogger().w('RemotePlay: failed to stop DLNA search', error: e);
      }
    }

    await KazumiDialog.show(builder: (BuildContext context) {
      return StatefulBuilder(builder: (context, setState) {
        void safeSetState(VoidCallback fn) {
          if (disposed || !context.mounted) return;
          setState(fn);
        }

        void startSearch() {
          // 重复点「搜索」先取消旧订阅，避免多份监听叠加、setState 乱序。
          subscription?.cancel();
          subscription = null;
          safeSetState(() {
            searching = true;
            dlnaDevice = [];
          });
          KazumiDialog.showToast(message: '开始搜索');
          subscription = dlna.devices.stream.listen(
            (deviceList) {
              if (disposed) return;
              final tiles = <Widget>[];
              deviceList.forEach((key, value) {
                try {
                  final info = value.info;
                  final typeName = dlnaDeviceTypeName(info.deviceType);
                  final name = info.friendlyName.trim().isEmpty
                      ? '未知设备'
                      : info.friendlyName;
                  KazumiLogger().i(
                      'RemotePlay: found $name ($typeName) ${info.URLBase}');
                  tiles.add(ListTile(
                    leading: _deviceUPnPIcon(typeName),
                    title: Text(name),
                    subtitle: Text(typeName.isEmpty ? 'DLNA 设备' : typeName),
                    onTap: () async {
                      try {
                        KazumiDialog.showToast(
                          message: '尝试投屏至 $name',
                        );
                        final device = DLNADevice(info);
                        await device.setUrl(video);
                        await device.play();
                      } catch (e) {
                        KazumiLogger().e(
                            'RemotePlay: failed to cast to device',
                            error: e);
                        KazumiDialog.showToast(
                          message: 'DLNA 异常: $e \n尝试重新进入 DLNA 投屏或切换设备',
                        );
                      }
                    },
                  ));
                } catch (e) {
                  // 单台设备信息解析失败只跳过它，不拖垮整个列表。
                  KazumiLogger()
                      .w('RemotePlay: skip unparsable device', error: e);
                }
              });
              safeSetState(() => dlnaDevice = tiles);
            },
            onError: (Object e) {
              KazumiLogger().e('RemotePlay: DLNA search error', error: e);
              if (!disposed) {
                KazumiDialog.showToast(message: 'DLNA 搜索失败: $e');
              }
            },
          );
        }

        return ClayDialog(
          title: '远程投屏',
          icon: Icons.cast_rounded,
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 360),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // 系统投屏与 DLNA 统一在一个面板：iOS 走 AirPlay，
                  // Android 走系统投射设置。
                  if (CastService.supported)
                    ListTile(
                      leading: Icon(Platform.isIOS
                          ? Icons.airplay_rounded
                          : Icons.cast_rounded),
                      title: Text(Platform.isIOS ? 'AirPlay' : '系统投射'),
                      subtitle: const Text('使用系统投屏面板选择设备'),
                      onTap: () async {
                        try {
                          final ok = await CastService.open();
                          if (!ok) {
                            KazumiDialog.showToast(
                                message: '这台设备上找不到系统投屏入口');
                          }
                        } on CastUnsupported catch (e) {
                          KazumiDialog.showToast(message: e.message);
                        }
                      },
                    ),
                  if (dlnaDevice.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 16),
                      child: Text(
                        searching
                            ? '正在搜索 DLNA 设备…请确保设备与手机在同一局域网'
                            : '点「搜索」查找局域网内的 DLNA 设备',
                        textAlign: TextAlign.center,
                      ),
                    )
                  else
                    ...dlnaDevice,
                ],
              ),
            ),
          ),
          actions: [
            ClayButton(
              tone: ClayTone.subtle,
              height: 44,
              onPressed: () {
                KazumiDialog.dismiss();
              },
              child: const Text('退出'),
            ),
            ClayButton(
              tone: ClayTone.accent,
              height: 44,
              onPressed: startSearch,
              child: const Text('搜索'),
            ),
          ],
        );
      });
    }, onDismiss: () {
      // 面板关闭必须取消订阅并停搜索，否则监听泄漏且会往已销毁的
      // StatefulBuilder 里 setState。
      unawaited(stopAll());
    });
  }

  Icon _deviceUPnPIcon(String deviceType) {
    switch (deviceType) {
      case 'MediaRenderer':
        return const Icon(Icons.cast_connected);
      case 'MediaServer':
        return const Icon(Icons.cast_connected);
      case 'InternetGatewayDevice':
        return const Icon(Icons.router);
      case 'BasicDevice':
        return const Icon(Icons.device_hub);
      case 'DimmableLight':
        return const Icon(Icons.lightbulb);
      case 'WLANAccessPoint':
        return const Icon(Icons.lan);
      case 'WLANConnectionDevice':
        return const Icon(Icons.wifi_tethering);
      case 'Printer':
        return const Icon(Icons.print);
      case 'Scanner':
        return const Icon(Icons.scanner);
      case 'DigitalSecurityCamera':
        return const Icon(Icons.camera_enhance_outlined);
      default:
        return const Icon(Icons.question_mark);
    }
  }
}
