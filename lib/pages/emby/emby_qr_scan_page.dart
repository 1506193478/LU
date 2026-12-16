import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import 'package:XL/bean/settings/liquid_glass_controller.dart';
import 'package:XL/pages/emby/emby_preview_style.dart';

/// 二维码里解析出来的一台服务器草稿，拿去预填添加表单。
///
/// 扫码只是「填表」，不直接入库：用户在表单里确认（尤其是二维码里带
/// 密码时）再点保存，保存时照旧真的登录一次验证。
class QrServerDraft {
  const QrServerDraft({
    required this.type,
    this.name = '',
    this.host = '',
    this.path = '',
    this.port = 0,
    this.https = false,
    this.user = '',
    this.password = '',
  });

  /// `emby` / `jellyfin` / `webdav`，决定打开哪种表单。
  final String type;
  final String name;
  final String host;
  final String path;
  final int port;
  final bool https;
  final String user;
  final String password;
}

/// 解析二维码内容。认得的形态：
/// - JSON：`{"server":"https://…","username":"…","password":"…","name":"…"}`
///   （server/url/host/address、username/user、password/pass 都认）
/// - `emby://host:8096/path?user=…&password=…&name=…`（jellyfin/webdav 同理）
/// - 普通 `http(s)://host:port/path` URL（userinfo 里的账号密码也会取）
/// - 裸 `host:port/path`
/// 都不像时整段当服务器地址填进表单，让用户自己改。
/// decodeComponent 对非法 % 转义会抛错（密码里带 % 很常见），兜底原样。
String _safeDecode(String value) {
  try {
    return Uri.decodeComponent(value);
  } catch (_) {
    return value;
  }
}

int _parsePort(Object? value) {
  if (value is num) return value.toInt();
  if (value is String) return int.tryParse(value.trim()) ?? 0;
  return 0;
}

QrServerDraft parseQrServerContent(String raw) {
  final text = raw.trim();
  if (text.isEmpty) return const QrServerDraft(type: 'emby');

  // JSON
  if (text.startsWith('{')) {
    try {
      final decoded = jsonDecode(text);
      if (decoded is Map) {
        final map = Map<String, dynamic>.from(decoded);
        String pick(List<String> keys) {
          for (final k in keys) {
            final v = map[k]?.toString().trim() ?? '';
            if (v.isNotEmpty) return v;
          }
          return '';
        }

        final server = pick(['server', 'url', 'host', 'address', 'baseUrl']);
        final fromUrl = server.isEmpty
            ? const QrServerDraft(type: 'emby')
            : _draftFromUrlLike(server);
        return QrServerDraft(
          type: _normalizeType(pick(['type', 'kind']), fromUrl.type),
          name: pick(['name', 'title', 'label']).isNotEmpty
              ? pick(['name', 'title', 'label'])
              : fromUrl.name,
          host: fromUrl.host,
          path: fromUrl.path,
          // port 可能是字符串 "8096"，不能只认 num（as 强转会抛）。
          port: _parsePort(map['port']) > 0
              ? _parsePort(map['port'])
              : fromUrl.port,
          https: map['https'] == true || fromUrl.https,
          user: pick(['username', 'user', 'account']).isNotEmpty
              ? pick(['username', 'user', 'account'])
              : fromUrl.user,
          password: pick(['password', 'pass', 'pwd']).isNotEmpty
              ? pick(['password', 'pass', 'pwd'])
              : fromUrl.password,
        );
      }
    } catch (_) {
      // 不是合法 JSON 就往下走，当普通文本处理。
    }
  }

  return _draftFromUrlLike(text);
}

String _normalizeType(String raw, String fallback) {
  final t = raw.trim().toLowerCase();
  return switch (t) {
    'emby' || 'jellyfin' || 'webdav' => t,
    _ => fallback,
  };
}

QrServerDraft _draftFromUrlLike(String text) {
  var value = text.trim();
  var type = 'emby';

  // 自定义 scheme：emby:// / jellyfin:// / webdav://
  final schemeMatch = RegExp(
    r'^(emby|jellyfin|webdav)://',
    caseSensitive: false,
  ).firstMatch(value);
  if (schemeMatch != null) {
    type = schemeMatch.group(1)!.toLowerCase();
    // webdav 默认 https，其余默认 http（局域网 Emby 多为 http:8096）。
    value =
        '${type == 'webdav' ? 'https' : 'http'}://'
        '${value.substring(schemeMatch.end)}';
  } else if (!value.contains('://')) {
    // 裸 host:port/path，补个 scheme 让 Uri 能解析。
    value = 'http://$value';
  }

  final uri = Uri.tryParse(value);
  if (uri == null || uri.host.isEmpty) {
    // 实在解析不出主机，整段当地址填进表单。
    return QrServerDraft(type: type, host: text.trim());
  }

  // Emby 网页地址 …/web/index.html 不是 API 基址，剥掉。
  var path = uri.path;
  for (final suffix in const ['/web/index.html', '/web', '/index.html']) {
    if (path.toLowerCase().endsWith(suffix)) {
      path = path.substring(0, path.length - suffix.length);
      break;
    }
  }
  if (path == '/') path = '';

  Map<String, String> query;
  try {
    query = uri.queryParameters;
  } catch (_) {
    query = const {};
  }
  String q(List<String> keys) {
    for (final k in keys) {
      final v = query[k]?.trim() ?? '';
      if (v.isNotEmpty) return v;
    }
    return '';
  }

  // userinfo：http://user:pass@host
  var user = '';
  var password = '';
  if (uri.userInfo.isNotEmpty) {
    final parts = uri.userInfo.split(':');
    user = _safeDecode(parts.first);
    if (parts.length > 1) {
      password = _safeDecode(parts.sublist(1).join(':'));
    }
  }
  if (q(['username', 'user', 'account']).isNotEmpty) {
    user = q(['username', 'user', 'account']);
  }
  if (q(['password', 'pass', 'pwd']).isNotEmpty) {
    password = q(['password', 'pass', 'pwd']);
  }

  return QrServerDraft(
    type: _normalizeType(q(['type']), type),
    name: q(['name', 'title', 'label']),
    host: uri.host,
    path: path,
    port: uri.hasPort ? uri.port : _parsePort(q(['port'])),
    https: uri.scheme.toLowerCase() == 'https',
    user: user,
    password: password,
  );
}

/// 扫码添加服务器页。扫到（或手动粘贴）内容后 pop 回 [QrServerDraft]，
/// 由资源库打开预填好的添加表单。
///
/// Windows / Linux 没有相机扫码实现，直接给手动粘贴；相机权限被拒时
/// errorBuilder 也落到同一套粘贴入口，不会卡在黑屏。
class EmbyQrScanPage extends StatefulWidget {
  const EmbyQrScanPage({super.key});

  @override
  State<EmbyQrScanPage> createState() => _EmbyQrScanPageState();
}

class _EmbyQrScanPageState extends State<EmbyQrScanPage> {
  MobileScannerController? _controller;
  final TextEditingController _paste = TextEditingController();
  bool _handled = false;

  bool get _cameraSupported =>
      kIsWeb ||
      defaultTargetPlatform == TargetPlatform.iOS ||
      defaultTargetPlatform == TargetPlatform.android ||
      defaultTargetPlatform == TargetPlatform.macOS;

  @override
  void initState() {
    super.initState();
    if (_cameraSupported) {
      _controller = MobileScannerController(
        formats: const [BarcodeFormat.qrCode],
        detectionSpeed: DetectionSpeed.noDuplicates,
      );
    }
  }

  @override
  void dispose() {
    _controller?.dispose();
    _paste.dispose();
    super.dispose();
  }

  void _finish(String raw) {
    if (_handled || raw.trim().isEmpty) return;
    _handled = true;
    HapticFeedback.mediumImpact();
    Navigator.of(context).pop(parseQrServerContent(raw));
  }

  Future<void> _pasteFromClipboard() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text?.trim() ?? '';
    if (text.isEmpty) {
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(
          content: Text('剪贴板里没有文本'),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }
    _paste.text = text;
    _finish(text);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        children: [
          if (_controller != null)
            Positioned.fill(
              child: MobileScanner(
                controller: _controller,
                onDetect: (capture) {
                  for (final barcode in capture.barcodes) {
                    final value = barcode.rawValue;
                    if (value != null && value.trim().isNotEmpty) {
                      _finish(value);
                      break;
                    }
                  }
                },
                errorBuilder: (context, error) =>
                    _CameraError(onPaste: _pasteFromClipboard),
              ),
            )
          else
            const Positioned.fill(child: ColoredBox(color: Color(0xFF101014))),
          // 取景框
          if (_controller != null)
            Center(
              child: Container(
                width: 248,
                height: 248,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(28),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.85),
                    width: 2,
                  ),
                ),
              ),
            ),
          SafeArea(
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
                  child: Row(
                    children: [
                      LuAdaptiveIconButton(
                        icon: Icons.close_rounded,
                        dark: true,
                        semanticLabel: '关闭扫码',
                        onTap: () => Navigator.of(context).maybePop(),
                      ),
                      const SizedBox(width: 12),
                      const Text(
                        '扫码添加服务器',
                        style: TextStyle(
                          fontSize: 19,
                          fontWeight: FontWeight.w700,
                          color: Colors.white,
                        ),
                      ),
                    ],
                  ),
                ),
                const Spacer(),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                  child: Text(
                    _controller != null
                        ? '把服务器二维码放进框内，识别后会预填添加表单，确认再保存'
                        : '当前平台不支持相机扫码，粘贴二维码内容同样可以预填表单',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 13,
                      height: 1.45,
                      color: Colors.white.withValues(alpha: 0.75),
                    ),
                  ),
                ),
                // 手动粘贴兜底：双材质底板，跟随总开关。
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 6, 16, 18),
                  child: LuAdaptiveSurface(
                    radius: 20,
                    dark: true,
                    padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
                    child: Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _paste,
                            style: const TextStyle(
                              fontSize: 14,
                              color: Colors.white,
                            ),
                            decoration: InputDecoration(
                              isDense: true,
                              border: InputBorder.none,
                              hintText: '或粘贴服务器地址 / 二维码内容',
                              hintStyle: TextStyle(
                                fontSize: 14,
                                color: Colors.white.withValues(alpha: 0.45),
                              ),
                            ),
                            textInputAction: TextInputAction.go,
                            onSubmitted: _finish,
                          ),
                        ),
                        TextButton(
                          onPressed: _pasteFromClipboard,
                          child: const Text('粘贴'),
                        ),
                        TextButton(
                          onPressed: () => _finish(_paste.text),
                          child: const Text('添加'),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _CameraError extends StatelessWidget {
  const _CameraError({required this.onPaste});

  final VoidCallback onPaste;

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: const Color(0xFF101014),
      child: Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 36),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.no_photography_outlined,
                size: 52,
                color: Colors.white.withValues(alpha: 0.5),
              ),
              const SizedBox(height: 16),
              const Text(
                '相机打不开',
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                  color: Colors.white,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                '可能是相机权限被拒绝了。到系统设置里允许 LU 使用相机，'
                '或者直接粘贴二维码内容添加。',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 13.5,
                  height: 1.5,
                  color: LuColors.ink3(context),
                ),
              ),
              const SizedBox(height: 18),
              FilledButton(onPressed: onPaste, child: const Text('粘贴二维码内容')),
            ],
          ),
        ),
      ),
    );
  }
}
