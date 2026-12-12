import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';
import 'package:XL/bean/dialog/dialog_helper.dart';
import 'package:XL/bean/settings/network_mirror_settings.dart';
import 'package:XL/bean/settings/settings_detail_scaffold.dart';
import 'package:XL/bean/settings/settings_list.dart';
import 'package:XL/services/network/proxy_manager.dart';
import 'package:XL/services/storage/storage.dart';

class ProxySettingsPage extends StatefulWidget {
  const ProxySettingsPage({super.key});

  @override
  State<ProxySettingsPage> createState() => _ProxySettingsPageState();
}

class _ProxySettingsPageState extends State<ProxySettingsPage> {
  Future<void> _setProxyEnabled(bool value) async {
    if (value && !GStorage.getSetting(SettingsKeys.proxyConfigured)) {
      KazumiDialog.showToast(message: '请先在代理配置中完成测试');
      return;
    }
    await GStorage.putSetting(SettingsKeys.proxyEnable, value);
    if (value) {
      ProxyManager.applyProxy();
    } else {
      ProxyManager.clearProxy();
    }
    if (mounted) setState(() {});
  }

  Future<void> _setAllowBadCertificates(bool value) async {
    await GStorage.putSetting(SettingsKeys.allowBadCertificates, value);
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final proxyEnabled = GStorage.getSetting(SettingsKeys.proxyEnable);
    final allowBadCertificates =
        GStorage.getSetting(SettingsKeys.allowBadCertificates);
    return SettingsDetailScaffold(
      title: const Text('网络设置'),
      body: SettingsList(
        sections: [
          const NetworkMirrorSettings(),
          SettingsSection(
            title: const Text('代理'),
            tiles: [
              SettingsTile.switchTile(
                leading: Icons.vpn_key_rounded,
                onToggle: (value) => _setProxyEnabled(value ?? !proxyEnabled),
                title: const Text('启用代理'),
                description: const Text('启用后网络请求将通过代理服务器'),
                initialValue: proxyEnabled,
              ),
              SettingsTile.switchTile(
                leading: Icons.gpp_maybe_rounded,
                onToggle: (value) =>
                    _setAllowBadCertificates(value ?? !allowBadCertificates),
                title: const Text('允许不安全证书'),
                description: const Text(
                    '默认关闭。仅在代理或局域网自签证书服务器连不上时开启，'
                    '开启后将不再校验 HTTPS 证书，存在中间人风险'),
                initialValue: allowBadCertificates,
              ),
              SettingsTile(
                leading: Icons.tune_rounded,
                onPressed: (_) async {
                  await context.pushNamed('/settings/proxy/editor');
                  if (mounted) setState(() {});
                },
                title: const Text('代理配置'),
                description: const Text('配置代理服务器地址和认证信息'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
