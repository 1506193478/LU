import 'package:flutter/material.dart';
import 'package:XL/pages/player/controller/player_aspect_ratio.dart';
import 'package:XL/pages/player/controller/player_super_resolution.dart';
import 'package:XL/pages/settings/background_settings_page.dart';
import 'package:XL/services/player/cache_profile.dart';
import 'package:XL/services/platform/cast_service.dart';
import 'package:XL/services/storage/storage.dart';
import 'package:XL/services/theme/lu_background.dart';
import 'package:XL/theme/glass/lu_glass_tokens.dart';
import 'package:XL/utils/constants.dart';
import 'package:XL/v2/settings/lu_v2_setting_spec.dart';

/// 每个 v2 设置子页的元数据 + 内容构建器。
///
/// 之所以集中放一份：15 个页面如果各写一个文件，行距、脚注文案、选项顺序
/// 会在两周内漂成 15 种风格。这里全部用 [LuSettingSection] 声明，渲染器
/// 只有一个，改样式是改一处。
class LuV2SettingDef {
  const LuV2SettingDef({
    required this.path,
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.color,
    required this.build,
    this.hubGroup = LuV2HubGroup.playback,
  });

  /// 相对 `/v2/settings` 的子路径。
  final String path;
  final String title;
  final String subtitle;
  final IconData icon;
  final Color color;
  final List<LuSettingSection> Function() build;
  final LuV2HubGroup hubGroup;
}

enum LuV2HubGroup { playback, media, system, about }

// ── 播放 ─────────────────────────────────────────────────────────────────

List<LuSettingSection> _playback() => [
      LuSettingSection(
        header: '起播',
        items: [
          LuSettingSwitch(
            title: '自动播放',
            subtitle: '进入播放页立即开始',
            icon: Icons.play_circle_outline_rounded,
            key: SettingsKeys.autoPlay,
          ),
          LuSettingSwitch(
            title: '自动连播下一集',
            subtitle: '本集结束前预加载下一集',
            icon: Icons.skip_next_rounded,
            key: SettingsKeys.autoPlayNext,
          ),
          LuSettingSwitch(
            title: '记忆播放进度',
            subtitle: '从上次离开的位置继续',
            icon: Icons.history_rounded,
            key: SettingsKeys.playResume,
          ),
          LuSettingSwitch(
            title: '播放时保持后台运行',
            subtitle: '切到后台继续出声，锁屏也能控制',
            icon: Icons.headphones_rounded,
            key: SettingsKeys.backgroundPlayback,
          ),
        ],
      ),
      LuSettingSection(
        header: '进度与跳转',
        items: [
          LuSettingChoice(
            title: '默认倍速',
            icon: Icons.speed_rounded,
            key: SettingsKeys.defaultPlaySpeed,
            options: [
              for (final double s in defaultPlaySpeedList)
                LuChoice(s, '${s}x'),
            ],
          ),
          LuSettingChoice(
            title: '长按倍速',
            icon: Icons.fast_forward_rounded,
            key: SettingsKeys.defaultShortcutForwardPlaySpeed,
            options: const [
              LuChoice(1.5, '1.5x'),
              LuChoice(2.0, '2x'),
              LuChoice(3.0, '3x'),
              LuChoice(4.0, '4x'),
            ],
          ),
          LuSettingSlider(
            title: '顶部按钮快进',
            subtitle: '点一次跳多少秒',
            icon: Icons.forward_10_rounded,
            key: SettingsKeys.buttonSkipTime,
            min: 5,
            max: 120,
            divisions: 23,
            format: (double v) => '${v.round()} 秒',
          ),
          LuSettingSlider(
            title: '方向键快进',
            icon: Icons.keyboard_arrow_right_rounded,
            key: SettingsKeys.arrowKeySkipTime,
            min: 1,
            max: 60,
            divisions: 59,
            format: (double v) => '${v.round()} 秒',
          ),
        ],
      ),
      LuSettingSection(
        header: '画面',
        items: [
          LuSettingChoice(
            title: '默认画面比例',
            icon: Icons.aspect_ratio_rounded,
            key: SettingsKeys.defaultAspectRatioType,
            options: [
              for (final PlayerAspectRatio m in PlayerAspectRatio.values)
                LuChoice(m.storageValue, m.label),
            ],
          ),
          LuSettingSwitch(
            title: '插帧到屏幕刷新率',
            subtitle: '低帧片源补到高刷，会有肥皂剧感且更耗电',
            icon: Icons.animation_rounded,
            key: SettingsKeys.videoFrameInterpolation,
          ),
          LuSettingSwitch(
            title: 'OLED 纯黑增强',
            subtitle: '把接近黑的色阶压到纯黑',
            icon: Icons.contrast_rounded,
            key: SettingsKeys.oledEnhance,
          ),
          LuSettingSwitch(
            title: '显示播放错误',
            icon: Icons.error_outline_rounded,
            key: SettingsKeys.showPlayerError,
          ),
        ],
      ),
      LuSettingSection(
        header: '缓冲',
        footer: '省内存更容易被系统杀后台；极致只在局域网原盘、内存充足时用。',
        items: [
          LuSettingChoice(
            title: '播放缓存档位',
            icon: Icons.layers_outlined,
            key: SettingsKeys.playbackCacheProfile,
            options: [
              for (final PlaybackCacheProfile p in PlaybackCacheProfile.values)
                LuChoice(
                  p.storageValue,
                  p.label,
                  detail: '前向 ${p.forwardBytes ~/ (1024 * 1024)} MB',
                ),
            ],
          ),
          LuSettingSwitch(
            title: '卡顿时自动换源',
            icon: Icons.swap_horiz_rounded,
            key: SettingsKeys.autoSwitchSourceOnStall,
          ),
        ],
      ),
      LuSettingSection(
        header: '调试',
        items: [
          LuSettingSwitch(
            title: '关闭播放器动画',
            subtitle: '低端机可减轻掉帧',
            icon: Icons.motion_photos_off_rounded,
            key: SettingsKeys.playerDisableAnimations,
          ),
          LuSettingSwitch(
            title: '播放器调试模式',
            icon: Icons.bug_report_outlined,
            key: SettingsKeys.playerDebugMode,
          ),
        ],
      ),
    ];

// ── 弹幕 ─────────────────────────────────────────────────────────────────

List<LuSettingSection> _danmaku() => [
      LuSettingSection(
        header: '总开关',
        items: [
          LuSettingSwitch(
            title: '默认开启弹幕',
            subtitle: '每集进入时自动加载',
            icon: Icons.subtitles_rounded,
            key: SettingsKeys.danmakuEnabledByDefault,
          ),
          LuSettingSwitch(
            title: '暂停时才能编辑',
            subtitle: '防止改样式时漏看剧情',
            icon: Icons.pause_circle_outline_rounded,
            key: SettingsKeys.pauseOnDanmakuEdit,
          ),
          LuSettingChoice(
            title: '弹幕来源',
            icon: Icons.cloud_download_outlined,
            key: SettingsKeys.danmakuSource,
            options: const [
              LuChoice('bilibili', 'B站', detail: '番剧库匹配，覆盖率最高'),
              LuChoice('dandanplay', '弹弹play', detail: '按文件哈希匹配，冷门片更全'),
            ],
          ),
          LuSettingChoice(
            title: '简繁转换',
            icon: Icons.translate_rounded,
            key: SettingsKeys.danmakuChConvert,
            compact: true,
            options: const [
              LuChoice(0, '不转'),
              LuChoice(1, '简体'),
              LuChoice(2, '繁体'),
            ],
          ),
        ],
      ),
      LuSettingSection(
        header: '轨道',
        items: [
          LuSettingSwitch(
            title: '顶部固定',
            icon: Icons.vertical_align_top_rounded,
            key: SettingsKeys.danmakuTop,
          ),
          LuSettingSwitch(
            title: '滚动',
            icon: Icons.swap_horiz_rounded,
            key: SettingsKeys.danmakuScroll,
          ),
          LuSettingSwitch(
            title: '底部固定',
            icon: Icons.vertical_align_bottom_rounded,
            key: SettingsKeys.danmakuBottom,
          ),
          LuSettingSwitch(
            title: '防挡脸',
            subtitle: '字幕区不铺弹幕',
            icon: Icons.face_retouching_natural_rounded,
            key: SettingsKeys.danmakuMassive,
          ),
          LuSettingSwitch(
            title: '合并重复弹幕',
            icon: Icons.merge_type_rounded,
            key: SettingsKeys.danmakuDeduplication,
          ),
        ],
      ),
      LuSettingSection(
        header: '样式',
        items: [
          LuSettingSlider(
            title: '显示区域',
            subtitle: '占屏幕高度的比例',
            icon: Icons.crop_free_rounded,
            key: SettingsKeys.danmakuArea,
            min: 0.1,
            max: 1.0,
            divisions: 9,
            format: (double v) => '${(v * 100).round()}%',
          ),
          LuSettingSlider(
            title: '字号',
            icon: Icons.format_size_rounded,
            key: SettingsKeys.danmakuFontSize,
            min: 12,
            max: 40,
            divisions: 28,
            format: (double v) => v.round().toString(),
          ),
          LuSettingSlider(
            title: '不透明度',
            icon: Icons.opacity_rounded,
            key: SettingsKeys.danmakuOpacity,
            min: 0.1,
            max: 1.0,
            divisions: 18,
            format: (double v) => '${(v * 100).round()}%',
          ),
          LuSettingSlider(
            title: '行高',
            icon: Icons.format_line_spacing_rounded,
            key: SettingsKeys.danmakuLineHeight,
            min: 1.0,
            max: 2.0,
            divisions: 10,
            format: (double v) => v.toStringAsFixed(1),
          ),
          LuSettingSlider(
            title: '滚动时长',
            subtitle: '越大飘得越慢',
            icon: Icons.timer_outlined,
            key: SettingsKeys.danmakuDuration,
            min: 4,
            max: 20,
            divisions: 16,
            format: (double v) => '${v.round()} 秒',
          ),
          LuSettingSlider(
            title: '时间轴偏移',
            subtitle: '弹幕和画面不同步时微调',
            icon: Icons.timeline_rounded,
            key: SettingsKeys.danmakuTimeOffset,
            min: -10,
            max: 10,
            divisions: 40,
            format: (double v) => '${v.toStringAsFixed(1)} 秒',
          ),
          LuSettingSwitch(
            title: '弹幕描边',
            icon: Icons.border_color_outlined,
            key: SettingsKeys.danmakuBorder,
          ),
          LuSettingSwitch(
            title: '彩色弹幕',
            icon: Icons.palette_outlined,
            key: SettingsKeys.danmakuColor,
          ),
          LuSettingSwitch(
            title: '随速度缩放',
            icon: Icons.linear_scale_rounded,
            key: SettingsKeys.danmakuFollowSpeed,
          ),
        ],
      ),
      LuSettingSection(
        header: '屏蔽与来源',
        footer: '屏蔽词、来源优先级等在专门的弹幕设置页里维护。',
        items: [
          LuSettingNav(
            title: '弹幕屏蔽与高级设置',
            subtitle: '屏蔽词、来源开关、缓存',
            icon: Icons.tune_rounded,
            route: '/settings/danmaku',
          ),
        ],
      ),
    ];

// ── 显示 / 解码 / 渲染 ───────────────────────────────────────────────────

List<LuSettingSection> _display() => [
      LuSettingSection(
        header: '解码',
        footer: '选到设备不支持的解码器会自动回退软解，画面会变卡但不会黑屏。',
        items: [
          LuSettingChoice(
            title: '硬件解码器',
            icon: Icons.memory_rounded,
            key: SettingsKeys.hardwareDecoder,
            options: [
              for (final MapEntry<String, String> e
                  in hardwareDecodersList.entries)
                LuChoice(e.key, e.key, detail: e.value),
            ],
          ),
          LuSettingSwitch(
            title: '启用高精度解码',
            subtitle: 'hAenable，部分设备上更稳',
            icon: Icons.high_quality_rounded,
            key: SettingsKeys.hAenable,
          ),
        ],
      ),
      LuSettingSection(
        header: '渲染',
        items: [
          LuSettingChoice(
            title: 'Android 视频渲染器',
            icon: Icons.videocam_outlined,
            key: SettingsKeys.androidVideoRenderer,
            options: [
              for (final MapEntry<String, String> e
                  in androidVideoRenderersList.entries)
                LuChoice(e.key, e.key, detail: e.value),
            ],
          ),
          LuSettingSwitch(
            title: 'Android 启用 OpenSL ES',
            subtitle: '低延迟音频输出，个别机型会有杂音',
            icon: Icons.graphic_eq_rounded,
            key: SettingsKeys.androidEnableOpenSLES,
          ),
        ],
      ),
      LuSettingSection(
        header: '超分辨率',
        items: [
          LuSettingChoice(
            title: '默认超分档位',
            icon: Icons.auto_awesome_rounded,
            key: SettingsKeys.defaultSuperResolutionMode,
            options: [
              for (final SuperResolutionMode m in SuperResolutionMode.values)
                LuChoice(m.storageValue, m.label, detail: m.description),
            ],
          ),
          LuSettingSwitch(
            title: '不再提示超分不可用',
            icon: Icons.notifications_off_outlined,
            key: SettingsKeys.disableSuperResolutionWarning,
          ),
        ],
      ),
      LuSettingSection(
        header: '更多',
        items: [
          LuSettingNav(
            title: '渲染器详细设置',
            icon: Icons.tune_rounded,
            route: '/settings/player/renderer',
          ),
          LuSettingNav(
            title: '解码器详细设置',
            icon: Icons.developer_board_rounded,
            route: '/settings/player/decoder',
          ),
        ],
      ),
    ];

// ── 下载 ─────────────────────────────────────────────────────────────────

List<LuSettingSection> _download() => [
      LuSettingSection(
        header: '并发',
        footer: '并发越高越吃带宽和磁盘，机械盘或弱网建议调低。',
        items: [
          LuSettingSlider(
            title: '同时下载集数',
            icon: Icons.playlist_add_rounded,
            key: SettingsKeys.downloadParallelEpisodes,
            min: 1,
            max: 8,
            divisions: 7,
            format: (double v) => '${v.round()} 集',
          ),
          LuSettingSlider(
            title: '单集分段并发',
            icon: Icons.call_split_rounded,
            key: SettingsKeys.downloadParallelSegments,
            min: 1,
            max: 16,
            divisions: 15,
            format: (double v) => '${v.round()} 段',
          ),
        ],
      ),
      LuSettingSection(
        header: '内容',
        items: [
          LuSettingSwitch(
            title: '同时保存弹幕',
            subtitle: '离线播放也能看到弹幕',
            icon: Icons.subtitles_rounded,
            key: SettingsKeys.downloadDanmaku,
          ),
          LuSettingNav(
            title: '下载目录',
            icon: Icons.folder_outlined,
            route: '/settings/download-settings',
            value: '选择位置',
          ),
          LuSettingNav(
            title: '下载任务管理',
            icon: Icons.download_done_rounded,
            route: '/download',
          ),
        ],
      ),
    ];

// ── 存储 / 低内存 ────────────────────────────────────────────────────────

List<LuSettingSection> _storage() => [
      LuSettingSection(
        header: '内存',
        footer: '「自动」只在检测到低内存设备时启用省内存策略。',
        items: [
          LuSettingChoice(
            title: '低内存模式',
            icon: Icons.sd_storage_outlined,
            key: SettingsKeys.lowMemoryPolicy,
            options: const [
              LuChoice('auto', '自动', detail: '按设备内存判断'),
              LuChoice('always', '总是开启', detail: '弱设备/4K 原盘推荐'),
              LuChoice('never', '从不', detail: '内存充足，优先画质'),
            ],
          ),
          LuSettingChoice(
            title: '播放缓存档位',
            icon: Icons.layers_outlined,
            key: SettingsKeys.playbackCacheProfile,
            options: [
              for (final PlaybackCacheProfile p in PlaybackCacheProfile.values)
                LuChoice(
                  p.storageValue,
                  p.label,
                  detail: '前向 ${p.forwardBytes ~/ (1024 * 1024)} MB',
                ),
            ],
          ),
        ],
      ),
      LuSettingSection(
        header: '空间',
        items: [
          LuSettingNav(
            title: '存储占用与清理',
            subtitle: '缓存、下载、日志',
            icon: Icons.cleaning_services_outlined,
            route: '/settings/storage',
          ),
          LuSettingNav(
            title: '运行日志',
            icon: Icons.receipt_long_outlined,
            route: '/settings/storage/logs',
          ),
        ],
      ),
    ];

// ── 代理 / 网络 ──────────────────────────────────────────────────────────

List<LuSettingSection> _proxy() => [
      LuSettingSection(
        header: 'HTTP 代理',
        footer: '代理只影响 LU 自身的请求，不会改系统代理设置。',
        items: [
          LuSettingSwitch(
            title: '启用代理',
            icon: Icons.vpn_lock_rounded,
            key: SettingsKeys.proxyEnable,
          ),
          LuSettingNav(
            title: '代理地址',
            subtitle: '支持 http:// 与 socks5://',
            icon: Icons.link_rounded,
            route: '/settings/proxy',
            value: GStorage.getSetting<String>(SettingsKeys.proxyUrl).isEmpty
                ? '未配置'
                : GStorage.getSetting<String>(SettingsKeys.proxyUrl),
          ),
          LuSettingSwitch(
            title: '跟随系统代理',
            icon: Icons.settings_ethernet_rounded,
            key: SettingsKeys.enableSystemProxy,
          ),
        ],
      ),
      LuSettingSection(
        header: '分线路加速',
        items: [
          LuSettingSwitch(
            title: '番剧数据走代理',
            icon: Icons.cloud_outlined,
            key: SettingsKeys.enableBangumiProxy,
          ),
          LuSettingSwitch(
            title: 'GitHub 走代理',
            subtitle: '规则仓库、插件更新',
            icon: Icons.code_rounded,
            key: SettingsKeys.enableGitProxy,
          ),
          LuSettingChoice(
            title: '图片加载策略',
            icon: Icons.image_outlined,
            key: SettingsKeys.imageAcceleration,
            options: const [
              LuChoice('default', '直连'),
              LuChoice('proxy', '走代理'),
              LuChoice('mirror', '镜像加速'),
            ],
          ),
        ],
      ),
      LuSettingSection(
        header: '高级',
        items: [
          LuSettingNav(
            title: '代理详细设置',
            subtitle: '测试地址、规则镜像',
            icon: Icons.tune_rounded,
            route: '/settings/proxy',
          ),
        ],
      ),
    ];

// ── 主题 ─────────────────────────────────────────────────────────────────

List<LuSettingSection> _theme() => [
      LuSettingSection(
        header: '外观',
        items: [
          LuSettingChoice(
            title: '主题模式',
            icon: Icons.brightness_6_rounded,
            key: SettingsKeys.themeMode,
            compact: true,
            options: const [
              LuChoice('system', '跟随'),
              LuChoice('light', '浅色'),
              LuChoice('dark', '深色'),
            ],
          ),
          LuSettingSwitch(
            title: '动态取色',
            subtitle: '从壁纸/系统色板生成主题色',
            icon: Icons.colorize_rounded,
            key: SettingsKeys.useDynamicColor,
          ),
          LuSettingSwitch(
            title: '使用系统字体',
            subtitle: '关掉后使用内置字体，中文字形更统一',
            icon: Icons.font_download_outlined,
            key: SettingsKeys.useSystemFont,
          ),
        ],
      ),
      LuSettingSection(
        header: '背景',
        footer: '玻璃要有东西可折射。纯色底上玻璃会退化成灰板，油画类背景才撑得住折射和色散。',
        items: [
          LuSettingCustom(
            title: '背景预设',
            subtitle: '当前：油画',
            icon: Icons.wallpaper_rounded,
            builder: (BuildContext context) => _BackgroundRow(
              onOpen: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const BackgroundSettingsPage(),
                ),
              ),
            ),
          ),
        ],
      ),
      LuSettingSection(
        header: '界面',
        items: [
          LuSettingNav(
            title: '界面与布局',
            subtitle: '卡片样式、导航行为、返回手势',
            icon: Icons.dashboard_customize_outlined,
            route: '/settings/interface',
          ),
          LuSettingNav(
            title: '显示模式',
            icon: Icons.devices_rounded,
            route: '/settings/theme/display',
          ),
        ],
      ),
    ];

// ── 键盘 / 手势 ──────────────────────────────────────────────────────────

List<LuSettingSection> _keyboard() => [
      LuSettingSection(
        header: '快捷键',
        items: [
          LuSettingNav(
            title: '播放器快捷键',
            subtitle: '桌面端键盘映射',
            icon: Icons.keyboard_rounded,
            route: '/settings/keyboard',
          ),
          LuSettingSlider(
            title: '方向键快进',
            icon: Icons.keyboard_arrow_right_rounded,
            key: SettingsKeys.arrowKeySkipTime,
            min: 1,
            max: 60,
            divisions: 59,
            format: (double v) => '${v.round()} 秒',
          ),
        ],
      ),
    ];

List<LuSettingSection> _gesture() => [
      LuSettingSection(
        header: '屏幕手势',
        items: [
          LuSettingSwitch(
            title: '左右滑动调亮度/音量',
            subtitle: '左半边亮度，右半边音量',
            icon: Icons.swipe_rounded,
            key: SettingsKeys.brightnessVolumeGesture,
          ),
          LuSettingSwitch(
            title: '双击涟漪反馈',
            icon: Icons.touch_app_rounded,
            key: SettingsKeys.doubleTapRipple,
          ),
        ],
      ),
      LuSettingSection(
        header: '返回手势',
        footer: 'iOS 上选「右滑」才符合系统习惯；Android 一般用「左滑」。',
        items: [
          LuSettingChoice(
            title: '边缘返回方向',
            icon: Icons.swipe_left_rounded,
            key: SettingsKeys.backGesture,
            compact: true,
            options: const [
              LuChoice('right', '右滑'),
              LuChoice('left', '左滑'),
              LuChoice('off', '关闭'),
            ],
          ),
        ],
      ),
    ];

// ── 投屏 / 画中画 / 图标 / 锁屏 ──────────────────────────────────────────

List<LuSettingSection> _airplay() => [
      LuSettingSection(
        header: '状态',
        footer: CastService.supported
            ? '投屏使用系统 AirPlay / Cast 通道，声音和画面一起投，投屏时本机屏幕会变暗。'
            : '当前平台没有接入投屏通道（桌面端请直接用系统投屏或 HDMI）。',
        items: [
          LuSettingCustom(
            title: '投屏通道',
            subtitle: CastService.supported ? '可用' : '当前平台不可用',
            icon: Icons.airplay_rounded,
            builder: (BuildContext context) => _CastRow(),
          ),
        ],
      ),
    ];

List<LuSettingSection> _pip() => [
      LuSettingSection(
        header: '画中画',
        footer: '系统画中画需要播放器处于播放状态，被系统回收后会自动回到应用内。',
        items: [
          LuSettingSwitch(
            title: '返回桌面自动画中画',
            subtitle: 'Android / iOS 通用',
            icon: Icons.picture_in_picture_alt_rounded,
            key: SettingsKeys.androidAutoEnterPIP,
          ),
          LuSettingSwitch(
            title: '后台播放',
            subtitle: '画中画的音频前提',
            icon: Icons.headphones_rounded,
            key: SettingsKeys.backgroundPlayback,
          ),
        ],
      ),
      LuSettingSection(
        header: '更多',
        items: [
          LuSettingNav(
            title: '画中画详细设置',
            icon: Icons.tune_rounded,
            route: '/settings/interface',
          ),
        ],
      ),
    ];

List<LuSettingSection> _icon() => [
      LuSettingSection(
        header: '应用图标',
        footer: '换图标需要在原生工程里预置 AlternateIcons 资源，当前构建没有打包这套资源，'
            '所以这里只做展示 —— 不给你一个点了没反应的开关。',
        items: [
          LuSettingCustom(
            title: '动态图标',
            subtitle: '当前构建未接入',
            icon: Icons.apps_rounded,
            builder: (BuildContext context) => _UnavailableRow(),
          ),
        ],
      ),
    ];

List<LuSettingSection> _lockscreen() => [
      LuSettingSection(
        header: '锁屏与通知',
        items: [
          LuSettingSwitch(
            title: '锁屏显示播放控制',
            subtitle: '锁屏界面和通知中心显示当前剧集',
            icon: Icons.lock_clock_rounded,
            key: SettingsKeys.backgroundPlayback,
          ),
          LuSettingNav(
            title: '通知设置',
            subtitle: '新集提醒、下载完成提醒',
            icon: Icons.notifications_active_outlined,
            route: '/settings/notifications',
          ),
        ],
      ),
    ];

// ── 注册表 ───────────────────────────────────────────────────────────────

final List<LuV2SettingDef> luV2SettingDefs = <LuV2SettingDef>[
  LuV2SettingDef(
    path: '/playback',
    title: '播放设置',
    subtitle: '起播、倍速、画面、缓冲',
    icon: Icons.play_circle_outline_rounded,
    color: LuGlassTokens.blue,
    build: _playback,
    hubGroup: LuV2HubGroup.playback,
  ),
  LuV2SettingDef(
    path: '/danmaku',
    title: '弹幕设置',
    subtitle: '来源、轨道、样式',
    icon: Icons.subtitles_rounded,
    color: LuGlassTokens.amber,
    build: _danmaku,
    hubGroup: LuV2HubGroup.playback,
  ),
  LuV2SettingDef(
    path: '/display',
    title: '显示 / 解码 / 渲染',
    subtitle: '解码器、渲染器、超分',
    icon: Icons.memory_rounded,
    color: LuGlassTokens.purple,
    build: _display,
    hubGroup: LuV2HubGroup.playback,
  ),
  LuV2SettingDef(
    path: '/download',
    title: '下载',
    subtitle: '并发、目录、弹幕',
    icon: Icons.download_outlined,
    color: LuGlassTokens.green,
    build: _download,
    hubGroup: LuV2HubGroup.media,
  ),
  LuV2SettingDef(
    path: '/storage',
    title: '存储与内存',
    subtitle: '低内存、缓存、清理',
    icon: Icons.sd_storage_outlined,
    color: LuGlassTokens.blue,
    build: _storage,
    hubGroup: LuV2HubGroup.system,
  ),
  LuV2SettingDef(
    path: '/proxy',
    title: '代理与网络',
    subtitle: 'HTTP 代理、分线路加速',
    icon: Icons.vpn_lock_rounded,
    color: LuGlassTokens.purple,
    build: _proxy,
    hubGroup: LuV2HubGroup.system,
  ),
  LuV2SettingDef(
    path: '/theme',
    title: '主题与背景',
    subtitle: '深浅、取色、背景预设',
    icon: Icons.palette_outlined,
    color: LuGlassTokens.purple,
    build: _theme,
    hubGroup: LuV2HubGroup.system,
  ),
  LuV2SettingDef(
    path: '/keyboard',
    title: '键盘',
    subtitle: '播放器快捷键',
    icon: Icons.keyboard_rounded,
    color: LuGlassTokens.blue,
    build: _keyboard,
    hubGroup: LuV2HubGroup.system,
  ),
  LuV2SettingDef(
    path: '/gesture',
    title: '手势',
    subtitle: '滑动、双击、边缘返回',
    icon: Icons.swipe_rounded,
    color: LuGlassTokens.green,
    build: _gesture,
    hubGroup: LuV2HubGroup.system,
  ),
  LuV2SettingDef(
    path: '/airplay',
    title: 'AirPlay 投屏',
    subtitle: '系统投屏通道',
    icon: Icons.airplay_rounded,
    color: LuGlassTokens.blue,
    build: _airplay,
    hubGroup: LuV2HubGroup.media,
  ),
  LuV2SettingDef(
    path: '/pip',
    title: '画中画',
    subtitle: '后台播放与浮窗',
    icon: Icons.picture_in_picture_alt_rounded,
    color: LuGlassTokens.green,
    build: _pip,
    hubGroup: LuV2HubGroup.media,
  ),
  LuV2SettingDef(
    path: '/icon',
    title: '动态图标',
    subtitle: '应用图标',
    icon: Icons.apps_rounded,
    color: LuGlassTokens.amber,
    build: _icon,
    hubGroup: LuV2HubGroup.about,
  ),
  LuV2SettingDef(
    path: '/lockscreen',
    title: '锁屏控制',
    subtitle: '锁屏与通知栏',
    icon: Icons.lock_clock_rounded,
    color: LuGlassTokens.blue,
    build: _lockscreen,
    hubGroup: LuV2HubGroup.about,
  ),
];

// ── 自定义行 ─────────────────────────────────────────────────────────────

class _BackgroundRow extends StatelessWidget {
  const _BackgroundRow({required this.onOpen});

  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final bool dark = LuGlassTokens.isDark(context);
    final LuBgPreset preset = LuBackground.presetFor(dark);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onOpen,
      child: Container(
        constraints: const BoxConstraints(minHeight: LuGlassTokens.rowHeight),
        padding: const EdgeInsets.symmetric(
          horizontal: LuGlassTokens.s14,
          vertical: LuGlassTokens.s10,
        ),
        child: Row(
          children: [
            Icon(
              Icons.wallpaper_rounded,
              size: 19,
              color: LuGlassTokens.purple,
            ),
            const SizedBox(width: LuGlassTokens.s10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    '背景预设',
                    style: TextStyle(
                      fontSize: LuGlassTokens.fRow,
                      color: LuGlassTokens.ink(context),
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    preset.name,
                    style: TextStyle(
                      fontSize: LuGlassTokens.fCaption,
                      color: LuGlassTokens.ink3(context),
                    ),
                  ),
                ],
              ),
            ),
            Container(
              width: 46,
              height: 30,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(LuGlassTokens.rChip),
                gradient: LinearGradient(
                  colors: preset.colors.take(3).toList(),
                ),
                border: Border.all(
                  width: 0.5,
                  color: Colors.white.withValues(alpha: 0.35),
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
}

class _CastRow extends StatefulWidget {
  const _CastRow();

  @override
  State<_CastRow> createState() => _CastRowState();
}

class _CastRowState extends State<_CastRow> {
  bool _busy = false;

  Future<void> _open() async {
    if (!CastService.supported || _busy) return;
    setState(() => _busy = true);
    try {
      await CastService.open();
    } catch (_) {
      // 通道没起或用户取消，都不该炸到界面上。
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final bool enabled = CastService.supported;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _open,
      child: Container(
        constraints: const BoxConstraints(minHeight: LuGlassTokens.rowHeight),
        padding: const EdgeInsets.symmetric(
          horizontal: LuGlassTokens.s14,
          vertical: LuGlassTokens.s10,
        ),
        child: Row(
          children: [
            Icon(
              Icons.airplay_rounded,
              size: 19,
              color: enabled ? LuGlassTokens.blue : LuGlassTokens.ink3(context),
            ),
            const SizedBox(width: LuGlassTokens.s10),
            Expanded(
              child: Text(
                '选择投屏设备',
                style: TextStyle(
                  fontSize: LuGlassTokens.fRow,
                  color: enabled
                      ? LuGlassTokens.ink(context)
                      : LuGlassTokens.ink3(context),
                ),
              ),
            ),
            Text(
              _busy ? '搜索中…' : (enabled ? '打开' : '不可用'),
              style: TextStyle(
                fontSize: LuGlassTokens.fFoot,
                color: LuGlassTokens.ink3(context),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _UnavailableRow extends StatelessWidget {
  const _UnavailableRow();

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: const BoxConstraints(minHeight: LuGlassTokens.rowHeight),
      padding: const EdgeInsets.symmetric(
        horizontal: LuGlassTokens.s14,
        vertical: LuGlassTokens.s10,
      ),
      child: Row(
        children: [
          Icon(
            Icons.apps_rounded,
            size: 19,
            color: LuGlassTokens.ink3(context),
          ),
          const SizedBox(width: LuGlassTokens.s10),
          Expanded(
            child: Text(
              '动态图标',
              style: TextStyle(
                fontSize: LuGlassTokens.fRow,
                color: LuGlassTokens.ink3(context),
              ),
            ),
          ),
          Text(
            '未接入',
            style: TextStyle(
              fontSize: LuGlassTokens.fFoot,
              color: LuGlassTokens.ink3(context),
            ),
          ),
        ],
      ),
    );
  }
}
