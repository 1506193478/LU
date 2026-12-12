import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:logger/logger.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:synchronized/synchronized.dart';

const Symbol _forceLogKey = #_forceLog;

String _singleLineLogText(Object? value) {
  return value.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
}

/// 日志脱敏：token/密码/Authorization/Cookie/URL 内嵌账号等一律打码。
///
/// 日志文件会落盘、可能被用户导出发给别人排查问题，完整 URL 里常带
/// `api_key=`（Emby）、`access_token=`（云盘）之类凭据，绝不能原样写。
/// 在 printer 层统一处理，控制台与文件都覆盖；dio 拦截器再显式调一次。
String redactSecrets(String text) {
  var result = text;
  // Authorization: Bearer xxx / Basic xxx / MediaBrowser Token="xxx"
  result = result.replaceAllMapped(
    RegExp(r'(authorization\s*[:=]\s*)[^\s,;"]+(?:\s+[^\s,;"]+)?',
        caseSensitive: false),
    (m) => '${m[1]}***',
  );
  result = result.replaceAllMapped(
    RegExp(r'\b(bearer|basic)\s+[A-Za-z0-9._~+/=-]+', caseSensitive: false),
    (m) => '${m[1]} ***',
  );
  // Cookie 头
  result = result.replaceAllMapped(
    RegExp(r'(cookie\s*[:=]\s*)[^\s;]+', caseSensitive: false),
    (m) => '${m[1]}***',
  );
  // URL 内嵌账号密码 scheme://user:pass@host
  result = result.replaceAllMapped(
    RegExp(r'(://[^:/@\s]+):([^@\s]+)@'),
    (m) => '${m[1]}:***@',
  );
  // key=value / key: value / "key":"value" 形式的敏感字段
  result = result.replaceAllMapped(
    RegExp(
        r'''((?:api[_-]?key|access[_-]?token|refresh[_-]?token|auth[_-]?token|token|password|passwd|pwd|secret|x-emby-token|x-mediabrowser-token)["']?\s*[:=]\s*["']?)([^\s&"',;}\]]+)''',
        caseSensitive: false),
    (m) => '${m[1]}***',
  );
  return result;
}

class KazumiLogFilter extends LogFilter {
  @override
  bool shouldLog(LogEvent event) {
    final forceLog = Zone.current[_forceLogKey] as bool? ?? false;
    if (forceLog) {
      return true;
    }
    return event.level.index >= Logger.level.index;
  }
}

class KazumiLogPrinter extends LogPrinter {
  static const int _fatalStackFrameLimit = 8;

  @override
  List<String> log(LogEvent event) {
    final time = _formatTime(event.time);
    final level = _colorizeLevel(event.level);
    final message =
        redactSecrets(_singleLineLogText(_stringifyMessage(event.message)));
    final error = event.error == null
        ? ''
        : ' | ${redactSecrets(_singleLineLogText(event.error))}';
    final lines = <String>['$time $level $message$error'];

    if (event.level == Level.fatal) {
      lines.addAll(_formatStackTrace(event.stackTrace ?? StackTrace.current));
    }

    return lines;
  }

  String _colorizeLevel(Level level) {
    const reset = '\x1B[0m';
    final color = switch (level) {
      Level.trace => '\x1B[90m',
      Level.debug => '\x1B[36m',
      Level.info => '\x1B[32m',
      Level.warning => '\x1B[33m',
      Level.error => '\x1B[31m',
      Level.fatal => '\x1B[35m',
      _ => '',
    };
    final name = level.name.toUpperCase().padRight(7);
    return '$color$name$reset';
  }

  String _formatTime(DateTime time) {
    String twoDigits(int value) => value.toString().padLeft(2, '0');
    final milliseconds = time.millisecond.toString().padLeft(3, '0');
    return '${twoDigits(time.hour)}:${twoDigits(time.minute)}:'
        '${twoDigits(time.second)}.$milliseconds';
  }

  String _stringifyMessage(dynamic message) {
    final value = message is Function ? message() : message;
    if (value is Map || value is Iterable) {
      try {
        return jsonEncode(
          value,
          toEncodable: (object) => object.toString(),
        );
      } catch (_) {
        return value.toString();
      }
    }
    return value.toString();
  }

  Iterable<String> _formatStackTrace(StackTrace stackTrace) {
    return stackTrace
        .toString()
        .split('\n')
        .where((line) =>
            line.trim().isNotEmpty &&
            !line.contains('package:logger/') &&
            !line.contains('package:XL/services/logging/logger.dart'))
        .take(_fatalStackFrameLimit)
        .map((line) => '  ${line.trim()}');
  }
}

class KazumiLogOutput extends LogOutput {
  static final Lock _logLock = Lock();
  static String? _logFilePath;

  /// 单文件上限与保留份数：2MB ×（当前 + 3 份归档），避免日志无限膨胀。
  static const int maxLogFileBytes = 2 * 1024 * 1024;
  static const int maxLogArchives = 3;

  static Future<String> _getLogFilePath() async {
    if (_logFilePath != null) return _logFilePath!;

    final dir = (await getApplicationSupportDirectory()).path;
    final logDir = p.join(dir, "logs");
    final directory = Directory(logDir);
    if (!await directory.exists()) {
      await directory.create(recursive: true);
    }
    _logFilePath = p.join(logDir, "kazumi_logs.log");
    return _logFilePath!;
  }

  @override
  void output(OutputEvent event) {
    for (var line in event.lines) {
      print(line);
    }

    // Write to file if: warning/error/fatal OR forceLog is enabled
    final forceLog = Zone.current[_forceLogKey] as bool? ?? false;
    if (event.level.index >= Level.warning.index || forceLog) {
      _writeToFile(event);
    }
  }

  void _writeToFile(OutputEvent event) {
    _logLock.synchronized(() async {
      try {
        final filePath = await _getLogFilePath();
        final file = File(filePath);
        await _rotateIfNeeded(filePath);

        final buffer = StringBuffer();
        for (var line in event.lines) {
          final cleanLine = _removeAnsiCodes(line);
          buffer.writeln(cleanLine);
        }

        await file.writeAsString(
          buffer.toString(),
          mode: FileMode.writeOnlyAppend,
        );
      } catch (e) {
        print('Failed to write log to file: ${_singleLineLogText(e)}');
      }
    });
  }

  /// 超过上限就轮转：kazumi_logs.log -> .1 -> .2 -> .3（最旧的删掉）。
  Future<void> _rotateIfNeeded(String filePath) async {
    try {
      final file = File(filePath);
      if (!await file.exists()) return;
      if (await file.length() < maxLogFileBytes) return;
      final oldest = File('$filePath.$maxLogArchives');
      if (await oldest.exists()) await oldest.delete();
      for (var i = maxLogArchives - 1; i >= 1; i--) {
        final archive = File('$filePath.$i');
        if (await archive.exists()) {
          await archive.rename('$filePath.${i + 1}');
        }
      }
      await file.rename('$filePath.1');
    } catch (e) {
      print('Failed to rotate log file: ${_singleLineLogText(e)}');
    }
  }

  /// Remove ANSI escape codes from string to ensure clean log files
  String _removeAnsiCodes(String text) {
    return text.replaceAll(RegExp(r'\x1B\[[0-9;]*m'), '');
  }
}

class KazumiLogger {
  KazumiLogger._internal() {
    _logger = Logger(
      filter: KazumiLogFilter(),
      printer: KazumiLogPrinter(),
      output: KazumiLogOutput(),
    );
  }

  static final KazumiLogger _instance = KazumiLogger._internal();
  factory KazumiLogger() {
    return _instance;
  }

  late final Logger _logger;
  void _log(void Function() logFn, bool forceLog) {
    if (forceLog) {
      runZoned(logFn, zoneValues: {_forceLogKey: true});
    } else {
      logFn();
    }
  }

  /// Trace log - lowest level, very detailed information
  void t(dynamic message,
      {Object? error, StackTrace? stackTrace, bool forceLog = false}) {
    _log(() => _logger.t(message, error: error), forceLog);
  }

  /// Debug log - detailed information for debugging
  void d(dynamic message,
      {Object? error, StackTrace? stackTrace, bool forceLog = false}) {
    _log(() => _logger.d(message, error: error), forceLog);
  }

  /// Info log - informational messages
  void i(dynamic message,
      {Object? error, StackTrace? stackTrace, bool forceLog = false}) {
    _log(() => _logger.i(message, error: error), forceLog);
  }

  /// Warning log - potentially harmful situations
  void w(dynamic message,
      {Object? error, StackTrace? stackTrace, bool forceLog = false}) {
    _log(() => _logger.w(message, error: error), forceLog);
  }

  /// Error log - error events that might still allow the app to continue
  void e(dynamic message,
      {Object? error, StackTrace? stackTrace, bool forceLog = false}) {
    _log(() => _logger.e(message, error: error), forceLog);
  }

  /// Fatal log - very severe error events that may cause the app to abort.
  void f(dynamic message,
      {Object? error, StackTrace? stackTrace, bool forceLog = false}) {
    _log(
      () => _logger.f(
        message,
        error: error,
        stackTrace: stackTrace ?? StackTrace.current,
      ),
      forceLog,
    );
  }
}

Future<File> getLogsPath() async {
  final dir = (await getApplicationSupportDirectory()).path;
  final logDir = p.join(dir, "logs");
  final filename = p.join(logDir, "kazumi_logs.log");

  final directory = Directory(logDir);
  if (!await directory.exists()) {
    await directory.create(recursive: true);
  }

  final file = File(filename);
  if (!await file.exists()) {
    await KazumiLogOutput._logLock.synchronized(() async {
      if (!await file.exists()) {
        await file.create();
      }
    });
  }
  return file;
}

Future<bool> clearLogs() async {
  try {
    final file = await getLogsPath();
    await KazumiLogOutput._logLock.synchronized(() async {
      await file.writeAsString('');
      for (var i = 1; i <= KazumiLogOutput.maxLogArchives; i++) {
        final archive = File('${file.path}.$i');
        if (await archive.exists()) await archive.delete();
      }
    });
    return true;
  } catch (e) {
    print('Error clearing file: ${_singleLineLogText(e)}');
    return false;
  }
}
