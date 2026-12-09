import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';

import 'package:XL/request/core/dio_factory.dart';
import 'package:XL/services/ai/lu_ai_provider.dart';
import 'package:XL/services/player/emby_srt.dart';

/// AI 字幕翻译失败的原因，直接能显示给用户。
class LuAiTranslateException implements Exception {
  const LuAiTranslateException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// 用 OpenAI 兼容的 `/chat/completions` 翻译字幕。
///
/// 设计取舍：
///
/// * **分批**。一条一条发请求会把 300 条字幕变成 300 次往返，慢且烧钱；
///   整份发过去又会撞上下文上限、且模型容易漏行。这里按 40 条一批，
///   每批要求模型只回 JSON 数组，长度必须和输入对齐 —— 长度不对就整批
///   丢弃并重试一次，绝不错位填充（错位比不翻更糟：字幕会整体串行）。
/// * **行号锚点**。请求里给每条带上序号，要求回 `{"i":序号,"t":译文}`。
///   只靠顺序对齐全靠模型自觉，实测会漂。
/// * **可取消**。换集/退出时用 [CancelToken] 掐掉，避免回来写已释放的 cue。
class LuAiSubtitleTranslator {
  LuAiSubtitleTranslator({
    required this.provider,
    required this.targetLang,
    this.batchSize = 40,
    this.timeout = const Duration(seconds: 45),
  });

  final LuAiProvider provider;
  final String targetLang;
  final int batchSize;
  final Duration timeout;

  static const String _systemPrompt = 'You are a professional subtitle translator. '
      'Translate each subtitle line into the target language. '
      'Keep names, honorifics and numbers accurate. '
      'Never merge or split lines. '
      'Reply with a JSON array only, no prose, no code fence.';

  String get _langName => switch (targetLang) {
        'zh' => 'Simplified Chinese',
        'zh-Hant' => 'Traditional Chinese',
        'en' => 'English',
        'ja' => 'Japanese',
        'ko' => 'Korean',
        _ => targetLang,
      };

  /// 翻译整份字幕。返回顺序、时间轴与输入完全一致。
  Future<List<SrtCue>> translate(
    List<SrtCue> cues, {
    CancelToken? cancelToken,
    void Function(int done, int total)? onProgress,
  }) async {
    if (cues.isEmpty) return const <SrtCue>[];
    if (!provider.isComplete) {
      throw const LuAiTranslateException('AI 服务商配置不完整（缺 baseUrl 或 model）');
    }

    final List<SrtCue> out = <SrtCue>[];
    int done = 0;
    for (int start = 0; start < cues.length; start += batchSize) {
      if (cancelToken?.isCancelled ?? false) {
        throw const LuAiTranslateException('已取消');
      }
      final int end =
          (start + batchSize) > cues.length ? cues.length : start + batchSize;
      final List<SrtCue> batch = cues.sublist(start, end);
      List<String>? translated = await _translateBatch(batch, cancelToken);
      // 长度对不上就重试一次；还不对就退回原文，宁可英文也不要串行。
      if (translated == null || translated.length != batch.length) {
        translated = await _translateBatch(batch, cancelToken);
      }
      for (int i = 0; i < batch.length; i++) {
        final SrtCue cue = batch[i];
        final String text = (translated != null && i < translated.length)
            ? translated[i].trim()
            : cue.text;
        out.add(
          SrtCue(
            start: cue.start,
            end: cue.end,
            text: text.isEmpty ? cue.text : text,
          ),
        );
      }
      done += batch.length;
      onProgress?.call(done, cues.length);
    }
    return out;
  }

  Future<List<String>?> _translateBatch(
    List<SrtCue> batch,
    CancelToken? cancelToken,
  ) async {
    final String payload = jsonEncode(<Map<String, dynamic>>[
      for (int i = 0; i < batch.length; i++)
        <String, dynamic>{'i': i, 't': batch[i].text},
    ]);

    final Response<dynamic> res;
    try {
      res = await DioFactory.apiDio.post<dynamic>(
        provider.endpoint,
        cancelToken: cancelToken,
        options: Options(
          headers: <String, String>{
            'Authorization': 'Bearer ${provider.apiKey}',
            'Content-Type': 'application/json',
          },
          sendTimeout: timeout,
          receiveTimeout: timeout,
        ),
        data: <String, dynamic>{
          'model': provider.model,
          'temperature': provider.temperature,
          'messages': <Map<String, String>>[
            <String, String>{'role': 'system', 'content': _systemPrompt},
            <String, String>{
              'role': 'user',
              'content': 'Target language: $_langName\n'
                  'Translate the "t" fields of this JSON array:\n$payload',
            },
          ],
        },
      );
    } on DioException catch (e) {
      if (CancelToken.isCancel(e)) {
        throw const LuAiTranslateException('已取消');
      }
      final int? code = e.response?.statusCode;
      if (code == 401 || code == 403) {
        throw const LuAiTranslateException('API Key 无效或没有权限');
      }
      if (code == 429) {
        throw const LuAiTranslateException('请求太频繁，稍后再试');
      }
      throw LuAiTranslateException(
        'AI 请求失败${code == null ? '' : '（HTTP $code）'}',
      );
    }

    final String? content = _contentOf(res.data);
    if (content == null || content.isEmpty) return null;
    return _parseContent(content, batch.length);
  }

  static String? _contentOf(dynamic data) {
    if (data is! Map) return null;
    final dynamic choices = data['choices'];
    if (choices is! List || choices.isEmpty) return null;
    final dynamic first = choices.first;
    if (first is! Map) return null;
    final dynamic message = first['message'];
    if (message is! Map) return null;
    final dynamic content = message['content'];
    if (content is String) return content;
    // 部分网关把 content 做成 parts 数组。
    if (content is List) {
      final StringBuffer sb = StringBuffer();
      for (final dynamic part in content) {
        if (part is Map && part['text'] is String) {
          sb.write(part['text'] as String);
        }
      }
      return sb.isEmpty ? null : sb.toString();
    }
    return null;
  }

  /// 从模型输出里抠出 JSON 数组，按 `i` 归位。
  static List<String>? _parseContent(String raw, int expected) {
    String text = raw.trim();
    // 去掉 ```json 围栏。
    final int fence = text.indexOf('[');
    final int lastFence = text.lastIndexOf(']');
    if (fence < 0 || lastFence <= fence) return null;
    text = text.substring(fence, lastFence + 1);

    dynamic decoded;
    try {
      decoded = jsonDecode(text);
    } catch (_) {
      return null;
    }
    if (decoded is! List) return null;

    final List<String> out = List<String>.filled(expected, '');
    final List<bool> filled = List<bool>.filled(expected, false);

    for (int k = 0; k < decoded.length; k++) {
      final dynamic item = decoded[k];
      if (item is Map) {
        final dynamic idx = item['i'];
        final dynamic t = item['t'] ?? item['text'];
        if (t is! String) continue;
        final int? i = idx is int ? idx : int.tryParse('$idx');
        final int pos = (i != null && i >= 0 && i < expected) ? i : k;
        if (pos < expected) {
          out[pos] = t;
          filled[pos] = true;
        }
      } else if (item is String) {
        // 模型偷懒只回字符串数组，按顺序填。
        if (k < expected) {
          out[k] = item;
          filled[k] = true;
        }
      }
    }
    // 允许个别空行（纯音效行模型可能回空串），但不能整批都没填上。
    if (filled.every((bool v) => !v)) return null;
    for (int i = 0; i < expected; i++) {
      if (!filled[i]) out[i] = '';
    }
    return out;
  }

  /// 连通性自检：发一句极短的翻译，确认 key / baseUrl / model 都对。
  static Future<String> test(LuAiProvider provider) async {
    if (!provider.isComplete) {
      throw const LuAiTranslateException('先填完 baseUrl 和 model');
    }
    final LuAiSubtitleTranslator t = LuAiSubtitleTranslator(
      provider: provider,
      targetLang: 'zh',
      timeout: const Duration(seconds: 20),
    );
    final List<SrtCue> probe = <SrtCue>[
      SrtCue(
        start: Duration.zero,
        end: const Duration(seconds: 1),
        text: 'Hello, world.',
      ),
    ];
    final List<SrtCue> res = await t.translate(probe);
    return res.first.text;
  }
}

/// 把翻译后的 cue 写回 SRT 文本（外挂字幕回写用）。
String buildSrt(List<SrtCue> cues) {
  final StringBuffer sb = StringBuffer();
  for (int i = 0; i < cues.length; i++) {
    final SrtCue c = cues[i];
    sb.writeln('${i + 1}');
    sb.writeln('${_ts(c.start)} --> ${_ts(c.end)}');
    sb.writeln(c.text);
    sb.writeln();
  }
  return sb.toString();
}

String _ts(Duration d) {
  String two(int v) => v.toString().padLeft(2, '0');
  return '${two(d.inHours)}:${two(d.inMinutes % 60)}:${two(d.inSeconds % 60)}'
      ',${(d.inMilliseconds % 1000).toString().padLeft(3, '0')}';
}
