import 'package:flutter/material.dart';

import 'package:XL/services/ai/lu_ai_provider.dart';
import 'package:XL/services/ai/lu_ai_subtitle_translator.dart';
import 'package:XL/services/storage/storage.dart';
import 'package:XL/theme/glass/lu_glass_kit.dart';
import 'package:XL/theme/glass/lu_glass_tokens.dart';
import 'package:XL/v2/settings/lu_v2_setting_spec.dart';
import 'package:XL/v2/settings/lu_v2_settings_page.dart';

/// AI 字幕翻译的服务商设置。
///
/// 结构照 CapyPlayer 的「设置 > AI 服务」：服务商是 OpenAI 兼容的一组
/// (baseUrl, apiKey, model)，再加一个「目标语言」。
class LuV2AiServicesPage extends StatefulWidget {
  const LuV2AiServicesPage({super.key});

  @override
  State<LuV2AiServicesPage> createState() => _LuV2AiServicesPageState();
}

class _LuV2AiServicesPageState extends State<LuV2AiServicesPage> {
  late List<LuAiProvider> _providers = LuAiProviderStore.load();
  late String _activeId =
      GStorage.getSetting<String>(SettingsKeys.aiActiveProvider);

  @override
  Widget build(BuildContext context) {
    return LuV2SettingLayout(
      title: 'AI 服务',
      subtitle: '用于字幕翻译与实时翻译',
      sections: <LuSettingSection>[
        LuSettingSection(
          header: '服务商',
          footer: '填 OpenAI 兼容的 baseUrl 即可。通义：'
              'https://dashscope.aliyuncs.com/compatible-mode/v1；'
              '智谱：https://open.bigmodel.cn/api/paas/v4。',
          items: <LuSettingItem>[
            if (_providers.isEmpty)
              LuSettingNote(text: '还没有配置服务商。点下面的「添加服务商」开始。'),
            for (final LuAiProvider p in _providers)
              LuSettingCustom(
                title: p.name.isEmpty ? p.model : p.name,
                subtitle: p.isComplete ? p.model : '配置不完整',
                icon: Icons.cloud_outlined,
                builder: (BuildContext context) =>
                    _providerRow(context, p),
              ),
            LuSettingAction(
              title: '添加服务商',
              icon: Icons.add_rounded,
              showChevron: false,
              onTap: (BuildContext context) => _edit(context, null),
            ),
          ],
        ),
        LuSettingSection(
          header: '字幕翻译',
          items: <LuSettingItem>[
            LuSettingChoice(
              title: '目标语言',
              icon: Icons.translate_rounded,
              key: SettingsKeys.aiSubtitleTargetLang,
              options: const <LuChoice>[
                LuChoice('zh', '简体中文'),
                LuChoice('zh-Hant', '繁体中文'),
                LuChoice('en', 'English'),
                LuChoice('ja', '日本語'),
                LuChoice('ko', '한국어'),
              ],
            ),
            LuSettingSwitch(
              title: '打开外挂字幕时自动翻译',
              subtitle: '会调用 AI 接口并消耗额度',
              icon: Icons.auto_awesome_rounded,
              key: SettingsKeys.aiSubtitleAutoTranslate,
            ),
          ],
        ),
      ],
    );
  }

  Widget _providerRow(BuildContext context, LuAiProvider p) {
    final bool active = _activeId == p.id;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => _edit(context, p),
      child: Container(
        constraints: const BoxConstraints(minHeight: LuGlassTokens.rowHeight),
        padding: const EdgeInsets.symmetric(
          horizontal: LuGlassTokens.s14,
          vertical: LuGlassTokens.s10,
        ),
        child: Row(
          children: [
            Icon(
              Icons.cloud_outlined,
              size: 19,
              color: p.isComplete
                  ? LuGlassTokens.blue
                  : LuGlassTokens.ink3(context),
            ),
            const SizedBox(width: LuGlassTokens.s10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    p.name.isEmpty ? '未命名服务商' : p.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: LuGlassTokens.fRow,
                      color: LuGlassTokens.ink(context),
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    p.isComplete ? p.model : '缺少 baseUrl 或 model',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: LuGlassTokens.fCaption,
                      color: p.isComplete
                          ? LuGlassTokens.ink3(context)
                          : LuGlassTokens.red,
                    ),
                  ),
                ],
              ),
            ),
            if (active)
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: LuGlassTokens.s8,
                  vertical: 3,
                ),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(LuGlassTokens.rChip),
                  color: LuGlassTokens.blue.withValues(alpha: 0.16),
                ),
                child: Text(
                  '使用中',
                  style: TextStyle(
                    fontSize: LuGlassTokens.fMicro,
                    fontWeight: FontWeight.w700,
                    color: LuGlassTokens.blue,
                  ),
                ),
              ),
            const SizedBox(width: LuGlassTokens.s6),
            Icon(
              Icons.chevron_right_rounded,
              size: 18,
              color: LuGlassTokens.ink3(context),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _edit(BuildContext context, LuAiProvider? existing) async {
    final LuAiProvider? result = await showModalBottomSheet<LuAiProvider>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (BuildContext ctx) =>
          _ProviderEditor(existing: existing, onDelete: existing == null
              ? null
              : () => LuAiProviderStore.remove(existing.id)),
    );
    if (result == null) return;
    await LuAiProviderStore.upsert(result);
    if (!mounted) return;
    setState(() {
      _providers = LuAiProviderStore.load();
      if (_activeId.isEmpty && result.isComplete) {
        _activeId = result.id;
        GStorage.putSetting<String>(SettingsKeys.aiActiveProvider, result.id);
      }
    });
  }
}

/// 服务商编辑弹层。
class _ProviderEditor extends StatefulWidget {
  const _ProviderEditor({required this.existing, required this.onDelete});

  final LuAiProvider? existing;
  final Future<void> Function()? onDelete;

  @override
  State<_ProviderEditor> createState() => _ProviderEditorState();
}

class _ProviderEditorState extends State<_ProviderEditor> {
  late final TextEditingController _name = TextEditingController(
    text: widget.existing?.name ?? '',
  );
  late final TextEditingController _baseUrl = TextEditingController(
    text: widget.existing?.baseUrl ??
        'https://dashscope.aliyuncs.com/compatible-mode/v1',
  );
  late final TextEditingController _apiKey = TextEditingController(
    text: widget.existing?.apiKey ?? '',
  );
  late final TextEditingController _model = TextEditingController(
    text: widget.existing?.model ?? 'qwen-plus',
  );
  bool _busy = false;
  String? _message;
  bool _ok = false;

  @override
  void dispose() {
    _name.dispose();
    _baseUrl.dispose();
    _apiKey.dispose();
    _model.dispose();
    super.dispose();
  }

  Future<void> _test() async {
    setState(() {
      _busy = true;
      _message = null;
      _ok = false;
    });
    try {
      final String out = await LuAiSubtitleTranslator.test(_build());
      if (!mounted) return;
      setState(() {
        _ok = true;
        _message = '连通正常 · 模型返回「$out」';
      });
    } on LuAiTranslateException catch (e) {
      if (!mounted) return;
      setState(() => _message = e.message);
    } catch (e) {
      if (!mounted) return;
      setState(() => _message = '测试失败：$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  LuAiProvider _build() {
    return LuAiProvider(
      id: widget.existing?.id ??
          'p${DateTime.now().microsecondsSinceEpoch.toString()}',
      name: _name.text.trim(),
      baseUrl: _baseUrl.text.trim(),
      apiKey: _apiKey.text.trim(),
      model: _model.text.trim(),
      temperature: widget.existing?.temperature ?? 0.2,
    );
  }

  @override
  Widget build(BuildContext context) {
    final double inset = MediaQuery.viewInsetsOf(context).bottom;
    return Padding(
      padding: EdgeInsets.only(bottom: inset),
      child: LuGlassKit.sheet(
        context: context,
        title: widget.existing == null ? '添加服务商' : '编辑服务商',
        subtitle: 'OpenAI 兼容接口',
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _field(context, '名称', _name, '例如：通义千问'),
              _field(
                context,
                'Base URL',
                _baseUrl,
                'https://dashscope.aliyuncs.com/compatible-mode/v1',
              ),
              _field(context, 'API Key', _apiKey, 'sk-…', obscure: true),
              _field(context, '模型', _model, 'qwen-plus'),
              if (_message != null)
                Padding(
                  padding: const EdgeInsets.only(top: LuGlassTokens.s10),
                  child: Text(
                    _message!,
                    style: TextStyle(
                      fontSize: LuGlassTokens.fCaption,
                      height: 1.35,
                      color: _ok ? LuGlassTokens.green : LuGlassTokens.red,
                    ),
                  ),
                ),
              const SizedBox(height: LuGlassTokens.s14),
              Row(
                children: [
                  if (widget.onDelete != null) ...[
                    LuGlassKit.button(
                      context: context,
                      label: '删除',
                      icon: Icons.delete_outline_rounded,
                      onTap: () async {
                        await widget.onDelete!();
                        if (context.mounted) Navigator.of(context).pop();
                      },
                    ),
                    const SizedBox(width: LuGlassTokens.s10),
                  ],
                  Expanded(
                    child: LuGlassKit.button(
                      context: context,
                      label: _busy ? '测试中…' : '测试连接',
                      icon: Icons.wifi_tethering_rounded,
                      onTap: _busy ? null : _test,
                    ),
                  ),
                  const SizedBox(width: LuGlassTokens.s10),
                  Expanded(
                    child: LuGlassKit.button(
                      context: context,
                      label: '保存',
                      primary: true,
                      icon: Icons.check_rounded,
                      onTap: () => Navigator.of(context).pop(_build()),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _field(
    BuildContext context,
    String label,
    TextEditingController controller,
    String hint, {
    bool obscure = false,
  }) {
    final bool dark = LuGlassTokens.isDark(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: LuGlassTokens.s12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: TextStyle(
              fontSize: LuGlassTokens.fCaption,
              fontWeight: FontWeight.w600,
              color: LuGlassTokens.ink3(context),
            ),
          ),
          const SizedBox(height: LuGlassTokens.s6),
          Container(
            height: LuGlassTokens.fieldHeight,
            padding: const EdgeInsets.symmetric(horizontal: LuGlassTokens.s12),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(LuGlassTokens.rField),
              color: dark
                  ? Colors.white.withValues(alpha: 0.07)
                  : Colors.black.withValues(alpha: 0.05),
              border: Border.all(
                width: 0.5,
                color: dark
                    ? Colors.white.withValues(alpha: 0.12)
                    : Colors.black.withValues(alpha: 0.07),
              ),
            ),
            child: Center(
              child: TextField(
                controller: controller,
                obscureText: obscure,
                style: TextStyle(
                  fontSize: LuGlassTokens.fBody,
                  color: LuGlassTokens.ink(context),
                ),
                decoration: InputDecoration(
                  isDense: true,
                  border: InputBorder.none,
                  hintText: hint,
                  hintStyle: TextStyle(
                    fontSize: LuGlassTokens.fBody,
                    color: LuGlassTokens.ink3(context),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
