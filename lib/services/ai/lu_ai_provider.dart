import 'dart:convert';

import 'package:XL/services/storage/storage.dart';

/// 一个 OpenAI 兼容的 AI 服务商。
///
/// 逆向 CapyPlayer 的 `ai_services_v1` 得到的就是这四件套：baseUrl + apiKey
/// + model + 一点采样参数。它没有自研模型网关，直接打
/// `https://dashscope.aliyuncs.com/compatible-mode/v1`（通义）和
/// `https://open.bigmodel.cn/api/paas/v4`（智谱），所以这里保持同样的形状，
/// 用户能直接抄同一个 baseUrl 过来。
class LuAiProvider {
  const LuAiProvider({
    required this.id,
    required this.name,
    required this.baseUrl,
    required this.apiKey,
    required this.model,
    this.temperature = 0.2,
  });

  final String id;
  final String name;

  /// 不带 `/chat/completions` 后缀，例如
  /// `https://dashscope.aliyuncs.com/compatible-mode/v1`。
  final String baseUrl;
  final String apiKey;
  final String model;
  final double temperature;

  String get endpoint {
    final String base = baseUrl.endsWith('/')
        ? baseUrl.substring(0, baseUrl.length - 1)
        : baseUrl;
    return '$base/chat/completions';
  }

  bool get isComplete =>
      baseUrl.trim().isNotEmpty && model.trim().isNotEmpty && id.isNotEmpty;

  LuAiProvider copyWith({
    String? name,
    String? baseUrl,
    String? apiKey,
    String? model,
    double? temperature,
  }) {
    return LuAiProvider(
      id: id,
      name: name ?? this.name,
      baseUrl: baseUrl ?? this.baseUrl,
      apiKey: apiKey ?? this.apiKey,
      model: model ?? this.model,
      temperature: temperature ?? this.temperature,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'name': name,
        'baseUrl': baseUrl,
        'apiKey': apiKey,
        'model': model,
        'temperature': temperature,
      };

  static LuAiProvider? fromJson(Map<String, dynamic> json) {
    final String id = (json['id'] as String?)?.trim() ?? '';
    if (id.isEmpty) return null;
    return LuAiProvider(
      id: id,
      name: (json['name'] as String?)?.trim() ?? '',
      baseUrl: (json['baseUrl'] as String?)?.trim() ?? '',
      apiKey: (json['apiKey'] as String?)?.trim() ?? '',
      model: (json['model'] as String?)?.trim() ?? '',
      temperature: (json['temperature'] as num?)?.toDouble() ?? 0.2,
    );
  }
}

/// 服务商列表的读写。
///
/// 整份存 JSON 字符串而不是每家用一个 key：服务商是「用户自己加的东西」，
/// 数量不固定，拆成 key 之后删除会留下永远清不掉的孤儿键。
class LuAiProviderStore {
  LuAiProviderStore._();

  static List<LuAiProvider> load() {
    final String raw = GStorage.getSetting<String>(SettingsKeys.aiProviders);
    if (raw.trim().isEmpty) return const <LuAiProvider>[];
    try {
      final dynamic decoded = jsonDecode(raw);
      if (decoded is! List) return const <LuAiProvider>[];
      final List<LuAiProvider> out = <LuAiProvider>[];
      for (final dynamic item in decoded) {
        if (item is Map<String, dynamic>) {
          final LuAiProvider? p = LuAiProvider.fromJson(item);
          if (p != null) out.add(p);
        } else if (item is Map) {
          final LuAiProvider? p =
              LuAiProvider.fromJson(Map<String, dynamic>.from(item));
          if (p != null) out.add(p);
        }
      }
      return out;
    } catch (_) {
      // 存坏了就当没有，不要让设置页打不开。
      return const <LuAiProvider>[];
    }
  }

  static Future<void> save(List<LuAiProvider> providers) {
    return GStorage.putSetting<String>(
      SettingsKeys.aiProviders,
      jsonEncode(<Map<String, dynamic>>[
        for (final LuAiProvider p in providers) p.toJson(),
      ]),
    );
  }

  static Future<void> upsert(LuAiProvider provider) async {
    final List<LuAiProvider> list = load();
    final int index = list.indexWhere((LuAiProvider p) => p.id == provider.id);
    if (index >= 0) {
      list[index] = provider;
    } else {
      list.add(provider);
    }
    await save(list);
  }

  static Future<void> remove(String id) async {
    final List<LuAiProvider> list =
        load().where((LuAiProvider p) => p.id != id).toList();
    await save(list);
    if (GStorage.getSetting<String>(SettingsKeys.aiActiveProvider) == id) {
      await GStorage.putSetting<String>(SettingsKeys.aiActiveProvider, '');
    }
  }

  /// 当前生效的服务商；没选过就退回列表第一个可用的。
  static LuAiProvider? active() {
    final String id = GStorage.getSetting<String>(SettingsKeys.aiActiveProvider);
    final List<LuAiProvider> list = load();
    if (list.isEmpty) return null;
    if (id.isNotEmpty) {
      for (final LuAiProvider p in list) {
        if (p.id == id && p.isComplete) return p;
      }
    }
    for (final LuAiProvider p in list) {
      if (p.isComplete) return p;
    }
    return null;
  }
}
