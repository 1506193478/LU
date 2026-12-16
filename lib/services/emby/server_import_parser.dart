import 'package:XL/services/emby/lu_media_vault.dart';

/// Result of recognizing server information pasted from a message, a web
/// page, a QR payload or the clipboard.
class ParsedServerImport {
  const ParsedServerImport({
    this.name = '',
    this.note = '',
    this.host = '',
    this.path = '',
    this.port = 0,
    this.https,
    this.user = '',
    this.password = '',
    this.backupLines = const [],
  });

  final String name;
  final String note;
  final String host;
  final String path;
  final int port;
  final bool? https;
  final String user;
  final String password;
  final List<LuBackupLine> backupLines;

  bool get hasServer => host.trim().isNotEmpty;
  bool get hasAny =>
      hasServer ||
      name.isNotEmpty ||
      note.isNotEmpty ||
      user.isNotEmpty ||
      password.isNotEmpty ||
      backupLines.isNotEmpty;
}

class _Address {
  const _Address({
    required this.host,
    this.path = '',
    this.port = 0,
    this.https,
    this.user = '',
    this.password = '',
  });

  final String host;
  final String path;
  final int port;
  final bool? https;
  final String user;
  final String password;
}

/// decodeComponent 对非法 % 转义会抛错，兜底原样返回。
String _safeDecode(String value) {
  try {
    return Uri.decodeComponent(value);
  } catch (_) {
    return value;
  }
}

String _clean(String value) =>
    value.trim().replaceAll(RegExp(r'^[「『\],，。;；]+$'), '').trim();

_Address? _parseAddress(String raw) {
  var text = _clean(raw);
  if (text.isEmpty) return null;
  text = text.replaceAll('：', ':').replaceAll('／', '/');
  final hasScheme = RegExp(r'^https?://', caseSensitive: false).hasMatch(text);
  final uri = Uri.tryParse(hasScheme ? text : 'http://$text');
  if (uri == null || uri.host.isEmpty) return null;
  final host = uri.host;
  final looksLikeHost =
      host.contains('.') ||
      host == 'localhost' ||
      RegExp(r'^\d{1,3}(?:\.\d{1,3}){3}$').hasMatch(host) ||
      host.contains(':');
  if (!looksLikeHost) return null;
  var path = uri.path;
  if (path == '/') path = '';
  // People often paste a web-client URL. The server root is before /web.
  path = path.replaceFirst(RegExp(r'/web(?:/.*)?$'), '');
  return _Address(
    host: host,
    path: path,
    port: uri.hasPort ? uri.port : 0,
    https: hasScheme ? uri.scheme.toLowerCase() == 'https' : null,
    user: uri.userInfo.isEmpty
        ? ''
        : _safeDecode(uri.userInfo.split(':').first),
    password: uri.userInfo.contains(':')
        ? _safeDecode(uri.userInfo.split(':').skip(1).join(':'))
        : '',
  );
}

/// Recognizes common server-sharing formats:
///
/// - `https://host:8096/emby`
/// - `host:8096`, `user:pass@host`
/// - labelled text such as `地址：... 用户名：... 密码：...`
/// - several addresses, where the first is primary and the rest become
/// backup lines
/// - expiry/account ownership lines, kept as the note
ParsedServerImport parseServerImportText(String input) {
  final text = input.trim();
  if (text.isEmpty) return const ParsedServerImport();

  var name = '';
  var note = '';
  var user = '';
  var password = '';
  _Address? primary;
  final backups = <LuBackupLine>[];
  final seenAddresses = <String>{};

  void addAddress(_Address? address, {bool forcePrimary = false}) {
    if (address == null) return;
    final key =
        '${address.https}|${address.host}|${address.port}|${address.path}';
    if (!seenAddresses.add(key)) return;
    if (primary == null || forcePrimary) {
      if (primary != null && forcePrimary) {
        backups.insert(
          0,
          LuBackupLine(
            id: 'clip-${DateTime.now().microsecondsSinceEpoch}-old',
            host: primary!.host,
            path: primary!.path,
            port: primary!.port,
            https: primary!.https ?? false,
          ),
        );
      }
      primary = address;
    } else {
      backups.add(
        LuBackupLine(
          id: 'clip-${DateTime.now().microsecondsSinceEpoch}-${backups.length}',
          host: address.host,
          path: address.path,
          port: address.port,
          https: address.https ?? false,
        ),
      );
    }
    if (user.isEmpty) user = address.user;
    if (password.isEmpty) password = address.password;
  }

  final labelPattern = RegExp(
    r'^(名称|服务器名称|备注|到期(?:时间)?|账号归属|地址|服务器地址|主机|域名|端口|路径|用户名|账号|账户|用户|密码|password|username|user|host|server|url|port|path|name|note)\s*[:：=]\s*(.+)$',
    caseSensitive: false,
  );
  final urlPattern = RegExp(r'https?://[^\s<>"，。；;]+', caseSensitive: false);
  final hostPattern = RegExp(
    r'(?:[A-Za-z0-9_-]+\.)+[A-Za-z]{2,}(?::\d{1,5})?(?:/[^\s，。；;]*)?|(?:\d{1,3}\.){3}\d{1,3}(?::\d{1,5})?(?:/[^\s，。；;]*)?',
  );

  final plainLines = <String>[];
  for (final rawLine in text.split(RegExp(r'\r?\n'))) {
    final line = rawLine.trim();
    if (line.isEmpty) continue;
    final labelled = labelPattern.firstMatch(line);
    if (labelled != null) {
      final label = labelled.group(1)!.toLowerCase();
      final value = _clean(labelled.group(2)!);
      if (label.contains('名称') || label == 'name') {
        name = value;
      } else if (label.contains('备注') ||
          label.contains('到期') ||
          label.contains('归属') ||
          label == 'note') {
        note = note.isEmpty ? value : '$note · $value';
      } else if (label.contains('用户') ||
          label.contains('账号') ||
          label.contains('账户') ||
          label == 'user' ||
          label == 'username') {
        user = value;
      } else if (label.contains('密码') || label == 'password') {
        password = value;
      } else if (label.contains('端口') || label == 'port') {
        final port = int.tryParse(value.replaceAll(RegExp(r'\D'), '')) ?? 0;
        if (primary != null && port > 0) {
          primary = _Address(
            host: primary!.host,
            path: primary!.path,
            port: port,
            https: primary!.https,
            user: primary!.user,
            password: primary!.password,
          );
        }
      } else if (label.contains('路径') || label == 'path') {
        if (primary != null) {
          primary = _Address(
            host: primary!.host,
            path: value.startsWith('/') ? value : '/$value',
            port: primary!.port,
            https: primary!.https,
            user: primary!.user,
            password: primary!.password,
          );
        }
      } else {
        addAddress(_parseAddress(value), forcePrimary: true);
      }
      continue;
    }

    if (line.contains('到期') || line.contains('账号归属')) {
      note = note.isEmpty ? line : '$note · $line';
      continue;
    }

    var foundAddress = false;
    for (final match in urlPattern.allMatches(line)) {
      addAddress(_parseAddress(match.group(0)!));
      foundAddress = true;
    }
    if (!foundAddress) {
      for (final match in hostPattern.allMatches(line)) {
        addAddress(_parseAddress(match.group(0)!));
        foundAddress = true;
      }
    }
    if (!foundAddress) plainLines.add(line);
  }

  // A common three-line share is address / username / password. Only use
  // that interpretation when an address was actually recognized.
  if (primary != null && plainLines.isNotEmpty) {
    if (user.isEmpty) user = plainLines.first;
    if (password.isEmpty && plainLines.length > 1) {
      password = plainLines[1];
    }
    if (name.isEmpty && plainLines.length > 2) name = plainLines[2];
  }

  final address = primary;
  return ParsedServerImport(
    name: name,
    note: note,
    host: address?.host ?? '',
    path: address?.path ?? '',
    port: address?.port ?? 0,
    https: address?.https,
    user: user,
    password: password,
    backupLines: backups,
  );
}
