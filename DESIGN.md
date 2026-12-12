# LU 设计语言准则

> 一句话：**LU 双材质是唯一语言，无旧白卡。**

浅色是蓝灰雾面、深色是石墨面；液态玻璃开 = 半透明材质面 + 高光描边，
关 = 优化实色面 + 发丝描边 + 柔和投影。两种材质共用同一套布局、
间距、圆角、字号，只换材质。历史上的 Pv 白卡、Clay 粘土、Neu 拟物
已全部退场，代码里不再有 Pv 命名（持久化键 `pv.*` 除外，不改键）。

---

## 一、分工

| 层 | 用什么 | 在哪 |
|---|---|---|
| **几何令牌** | `LuSpace` / `LuRadius`（`lib/bean/widget/lu_tokens.dart`） | 全 app 唯一间距/圆角/行高来源 |
| **页面底座** | `LuColors.page(context)` | 每个 `Scaffold.backgroundColor`、`SysAppBar` 默认背景 |
| **容器与列表** | `LuGroup` / `LuRow` / `LuSectionHead` / `LuGroupLabel` | 设置、我的、下载、历史、搜索结果 |
| **卡片** | `LuColors.card(context)` + `LuRadius.card` | 下载卡、历史卡、资源库卡 |
| **文字** | `LuText.*`（pageTitle 34/w800、section 17/w700、rowTitle 15/w500） | 页内大标题、区块标题、行标题 |
| **强调与主操作** | `LuColors.blue` / `red` / `green` / `amber*` | 主要按钮、状态点、删除 |
| **底栏** | `KazumiTabBar`（双材质胶囊：液态玻璃 `GlassTabBar.bottom` / 优化实色） | 全局唯一底栏 |
| **按下反馈** | 底色压深 + 1px 下沉，**不用渐变、不用高光边** | 所有可点行 |

唯一例外：**播放器全屏层用深色皮肤**（浮在视频上的控件要厚实高对比），
以及二维码白底（扫码识别需要）。

## 二、几何令牌（对称协调的硬规矩）

| 令牌 | 值 | 说明 |
|---|---|---|
| `LuSpace.page` | 16 | 页面左右边距，设置/Emby/我的/弹层统一 |
| `LuSpace.rowH` | 16 | 行内左右内边距，与页面边距同值 |
| `LuSpace.rowMinHeight` | 54 | 设置行/弹层行最小高 |
| `LuSpace.iconBox` / `iconRadius` / `iconGap` | 30 / 9 / 12 | 行首图标盒全 app 唯一尺寸 |
| `LuSpace.dividerInset` | 58 | 分隔线与标题文字左边缘对齐，右侧 rowH 收尾 |
| `LuSpace.sheetBarHeight` / `sheetBarSide` | 54 / 76 | 弹层顶栏左右等宽，标题真正居中 |
| `LuRadius.group` / `card` / `sheet` / `field` | 20 / 18 / 28 / 12 | 分组卡/独立卡/弹层顶/输入胶囊 |

禁止各页面自写边距数字：16/20/15/14 混用正是「不对称不协调」的来源。
新页面从 `LuPageHead` + `LuGroup` 搭，或走设置层 `SettingsList`。

## 三、颜色令牌

浅色 / 深色成对定义在 `LuColors`，无纯白卡：

| 令牌 | 浅 | 深 | 用途 |
|---|---|---|---|
| `page` | `#E8EBF0` | `#101216` | 页面底 |
| `card` | `#F5F7FA` | `#1C1F26` | 卡片 / 分组 |
| `cardRaised` | `#E3E8F0` | `#262A33` | 卡上次级面 |
| `ink` | `#0B0B0F` | `#F2F2F5` | 主文字 |
| `ink2` | `#6B6B70` | `#A5A5AC` | 次级文字 |
| `ink3` | `#9A9AA0` | `#74747C` | 弱文字 |
| `hair` | `rgba(27,36,54,.10)` | `rgba(255,255,255,.09)` | 发丝线 |
| `blue` | `#007AFF` | 同 | 强调 / 主操作 |
| `searchFill` | `#DDE3EC` | `rgba(255,255,255,.08)` | 搜索/输入底 |

`RexPalette`（Emby 海报区）与 `immersive_theme` 全局主题已同步同一组值，
切页不出现两套底色。

## 四、底盘

- 全局 `scaffoldBackgroundColor` = `LuColors.page`（`immersive_theme.dart`）。
- `SysAppBar` 默认背景 = `LuColors.page`，标题 = 17/w700/`ink`。
- 卡片主题默认色 = `LuColors.card`，所以 `Card()` 不写颜色就是对的。
- 分组卡表面统一走 `luGroupDecoration()`（双材质），不要各画一份。

## 五、设置类页面的唯一入口

设置页二十多个二级页全部经 `bean/settings/settings_list.dart` 的
`SettingsList / SettingsSection / SettingsTile / SettingsSliderTile /
SettingsCategoryTile` 落地，几何全部取 LuSpace，与 Emby 弹层同一套数字。
新加设置项不要自己画卡片。

- 分组标题用 `SettingsSection(title:)`（11.5/w600 灰标签）。
- 开关一律 `SettingsTile.switchTile`（双材质 `LuAdaptiveSwitch`），
  单选一律 `SettingsRadioSection` + `SettingsTile.radioTile`。
- `SettingsDetailScaffold` 顶栏是 `SysAppBar`，二级页不自备 AppBar。

## 六、Emby 弹层

- 顶栏 `SheetTopBar`：左右操作区等宽（76），标题居中，保存不竖排。
- 分组 `SheetGroup`：`LuRadius.group` + 发丝描边，分隔线左右对称。
- 行高 `LuSpace.rowMinHeight`，左右内边距 `LuSpace.rowH`，开关双材质，
  输入胶囊高 38 / `LuRadius.field`。
- 底部弹层表面 `showAdaptiveBottomSheet`：玻璃开 `GlassModalSheet`，
  关优化实色雾面/石墨渐变，顶圆角 `LuRadius.sheet`，抓手 36×5 居中。

## 七、Emby 播放器里的例外

全屏播放器浮层保持深色；横屏右侧浮层与竖屏底部抽屉版式一致，
材质跟随双材质开关。字幕面板横屏不画标题栏，靠点空白收起。

## 八、液态玻璃双材质（liquid_glass_widgets 1.22.0）

组件库用开源包 `liquid_glass_widgets 1.22.0`（MIT），入口在
`lib/bean/settings/liquid_glass_controller.dart`（`LuLiquidGlass`），
`main()` 里 `LiquidGlassWidgets.initialize()` 预热 shader，
`LiquidGlassWidgets.wrap(adaptiveQuality: true, theme: GlassThemeData.ios27())`
包住应用，低系统/低性能由包的自适应质量自动降级。

三个持久化开关（外观设置 → 液态玻璃，键名与提取指南一致）：

| 键 | 作用 |
|---|---|
| `liquid_glass_enabled` | 总开关：液态玻璃 / 优化实色材质 |
| `frostEnabled` | 毛玻璃强度（frost 14 / blur 10，关则 frost 0 / blur 5） |
| `frostedCarousel` | 轮播图作毛玻璃背景（`ProgressiveBlur(maxSigma: 18)`） |

**总开关关闭不回退旧界面。** 两种模式共用同一套布局、间距、圆角
（分组卡 20、底栏胶囊、弹层顶圆角 28（LuRadius））和字号，切换的只是材质：

| 表面 | 液态玻璃开 | 关（优化实色/毛玻璃） |
|---|---|---|
| 底栏 | `GlassTabBar.bottom` 真折射 + 果冻指示器 | 实色胶囊 + 发丝描边 + 双层投影 + 选中胶囊 + 按压缩放 |
| 开关 | `GlassSwitch` | 同尺寸实色开关（绿轨 + 白钮 + 投影 + 弹簧滑动） |
| 分组卡 | 半透明毛玻璃面 + 高光描边 | 实色卡 + 发丝描边 + 柔和投影 |
| 弹层 | `GlassModalSheet` | 优化实色弹层（同高度约束、同抓手） |
| 轮播背景 | `ProgressiveBlur` 渐进模糊 | 同位置 BackdropFilter 毛玻璃 + 渐变 |

硬规矩补充：

1. 玻璃控件不要塞进 `GlassContainer`（包文档反模式：降折射、裁果冻动画）；
   分组卡只用材质色面承载，控件各自用真玻璃。
2. 新表面先想双材质：同一布局写两种材质，不允许只给玻璃模式做、
   关掉就变回旧样子。
3. 播放器全屏层仍是深色例外；浮在视频上的弹层开
   `platformViewBackdrop`，避免玻璃采样不到背景变黑。

### 交互层（第二轮）

- 双材质交互组件都在 `lib/bean/settings/liquid_glass_controller.dart`：
  `LuAdaptiveSlider`（GlassSlider 按压透镜 / 实色大拇指滑杆）、
  `LuAdaptiveSegmented`（GlassSegmentedControl 果冻指示器可拖选 /
  实色弹簧指示器）、`LuAdaptiveChip`（GlassChip 拉伸高光 / 实色胶囊）、
  `LuAdaptiveIconButton`（GlassIconButton 锚点拉伸 / 实色圆）。
  设置页滑杆、单选对勾动画、详情页返回键、搜索筛选 chip、
  Emby 播放器工具行/圆键/面板分段与关闭键都走这一层。
- Emby 播放器：控制层顶/中/底统一淡入淡出+滑移（`_ChromeFade`，
  隐藏时不挡手势）；长按 2× 倍速、松手恢复；进度条拖动浮现拇指；
  面板材质跟随双材质开关（半透明高光描边 / 实色投影），横屏右侧
  浮层与竖屏底部抽屉版式不变。播放业务逻辑（media_kit）未动。

### Emby 画中画（iOS）

- 根因：PiP 此前只有 Android/桌面实现，iOS 原生层无
  AVPictureInPictureController，Emby 播放器也无入口；且 media_kit/mpv
  纹理无法挂 AVPictureInPictureController。
- 方案：`ios/Runner/AppDelegate.swift` 的 `EmbyPipController` 用
  AVPlayer 另开 HLS 流接管（直连/mkv 时 Dart 侧换服务端 HLS 转码地址，
  见 `EmbyPlayerController.pipUrl`），mpv 暂停防双路声音；退出 PiP 把
  位置/播放状态同步回 mpv。格式不支持/超时/系统不允许都 toast 说明，
  不静默失败。Android 走系统 PiP。Info.plist 已有 audio 后台模式，
  启动时激活 AVAudioSession .playback。
- 真机验证（iOS 16）：播放任意 Emby 条目 → 点顶栏画中画键 → 应弹出
  系统小窗且声音不断；切到桌面小窗继续；点小窗回 App 应回到播放器
  且进度连续；mkv 直连片源应自动走 HLS 转码小窗（服务端需允许转码）。

## 八、状态管理约定（新代码按此选，不做大重构）

现状（2026-12 实测）：MobX（56 个文件）、ChangeNotifier（6 个类）、
ValueNotifier（9 个文件）、setState（约 613 处）四套并存。它们各自
长在合适的层上，**不统一、不迁移**——大重构的回归风险远大于收益。
新代码按下表选，改老代码时**跟随所在文件的既有体系**，不要在一个
文件里引入第二套：

| 场景 | 用什么 | 为什么 / 现有例子 |
|---|---|---|
| 跨页共享、细粒度观察的业务状态（播放器、搜索结果、收藏） | **MobX**（`@observable` + `Observer`） | 只有变化的部件重建；`PlayerSyncPlayController`、各 `*_controller.dart`（Store） |
| 单个页面/组件的会话状态，整页刷新可接受 | **ChangeNotifier** | 简单、无代码生成；`SyncPlayController`、`EmbyPlayerController`、`ThemeProvider` |
| 单个标量/小对象、只喂一两个部件 | **ValueNotifier** + `ValueListenableBuilder` | 避免整页重建；头像字节 `avatarBytesNotifier`、播放队列 `playQueue` |
| 纯局部 UI 状态（展开/收起、输入框、loading 旗标） | **setState** | 状态不出这个 State 就别上框架；新页面默认从这里开始 |
| 异步竞态防护（旧请求回写） | `AsyncSessionOwner`（`lib/utils/async_session.dart`） | 不是状态系统，是所有体系共用的防过期写回工具 |

硬规矩补充：

1. 同一状态不要双写两套（如 MobX observable 又同步一份 ValueNotifier），
   除非是给渲染点做局部监听的只读投影，且在声明处注释说明。
2. 高频变化（播放进度、滚动位置）禁止走整页 notify/setState，
   用 ValueNotifier 或 MobX 细粒度 observable 隔离重建范围。
3. 新控制器先问：状态出不出这个页面？不出 → setState/ChangeNotifier；
   出 → MobX。不要为了「统一」把现有控制器换体系。

### Syncplay 两份控制器的分工（剩余重复说明）

`lib/pages/syncplay/syncplay_controller.dart`（独立页，ChangeNotifier）
与 `lib/pages/player/controller/player_syncplay_controller.dart`
（播放器内，MobX）是**两条独立连接**：独立页建房/选片，进播放器时
断开、由播放器侧接管房间。生命周期、状态系统、错误呈现（页面错误
条 vs 播放器 toast/活动条）都不同，合并成一个类会把播放器专属的
追赶/投票/卡顿/源校验逻辑拖进大厅页，**刻意不合并**。

已收敛的共用逻辑（改协议只改一处）：
- 信令编解码：`lib/services/player/syncplay_*.dart`（play_request /
  pull_request / reaction / room_signals / sticker_message /
  avatar_message / drift / catch_up / source_key / endpoint）。
- 会话小逻辑：`syncplay_session_helpers.dart`（房主判定——注意两边
  兜底不同，见该文件注释；聊天 200 条封顶；分片发送；头像广播
  编码+分片上限+30 秒冷却）。
- 拼包器：`SyncPlayStickerAssembler` / `SyncPlayAvatarAssembler` /
  `SyncPlayPlayRequestAssembler` 两边共用同一实例类。

仍重复但刻意保留的：连接建立/断线重连骨架（独立页指数退避重连 vs
播放器自动重连次数与活动条不同）、聊天发送的本地回显与错误处理
（独立页写页面错误、播放器走 best-effort 静默）、成员名单刷新后
的房主易主提示文案。动这些时两边都要看一遍。

### 字体体积

站酷快乐体只在关于页显示一句「只想和你看❤」，已子集化到
16.8KB（原 2.6MB；❤ 本不在字体内走系统回退）。关于页文案改字
必须重跑 `tool/subset_about_font.py`（需完整原字体，OFL）。
MiSans（7.8MB）是全局正文字体、动态文本不可子集，保持全量。

## 九、设置分离：番剧 / Emby / 全局（Batch E）

设置首页（`settings_page.dart`）只分三个区，归属按「设置项实际被哪个
模块读取」判定，不按名字猜。**持久化键一律不变**，只动分组与入口；
所有旧路由（`/settings/player`、`/settings/sync` 等）原样保留，
深链与页内跳转不失效。

| 设置项 | 分离前 | 分离后 | 判定依据 |
|---|---|---|---|
| 番剧播放设置（解码/渲染/超分/播放行为） | 播放区「播放设置」 | 番剧区「番剧播放设置」 | Emby 播放器不读这些键（只读 `embyDirectPlay` 与串流偏好） |
| 弹幕设置（含屏蔽词） | 播放区 | 番剧区 | 弹幕只在番剧播放器，Emby 侧无弹幕代码 |
| 操作设置（按键映射） | 播放区 | 番剧区 | 映射表供番剧播放器；Emby 播放器按键写死 |
| 规则管理 | 资源区 | 番剧区 | 规则源只服务番剧 |
| 下载设置 | 资源区 | 番剧区 | 番剧下载并发/弹幕缓存；Emby 无离线下载 |
| 追番更新提醒 | 番剧区 | 番剧区（不变） | 本地通知按放送日 |
| 同步设置（Bangumi + WebDAV） | 应用区 | 番剧区 | 同步的是追番状态/历史/收藏/弹幕屏蔽词 |
| Emby 设置（服务器/媒体库/转码串流/资源库云盘/画中画说明） | 无（只在 Emby 页签内） | Emby 区唯一入口 `/settings/emby` | 新增枢纽页 `emby_settings_page.dart`，与 Emby 页签同一份数据同一页面 |
| 外观（主题/液态玻璃） | 应用区 | 全局区 | 两边共用 |
| 界面（启动/窗口/番剧展示） | 应用区 | 全局区，页内「展示信息」改名「番剧展示」 | 启动页含 Emby 页签选项，故留全局 |
| 网络（代理/不安全证书/番剧访问加速） | 应用区 | 全局区，镜像段改名「番剧访问加速」 | 代理与不安全证书 Emby 服务器表单也读 |
| 更新（应用/番剧规则） | 其他区 | 全局区，规则项改名「番剧规则更新」 | 应用更新是全局的 |
| 备份与迁移 / 存储与日志 / 关于 | 其他区 | 全局区 | 全量配置包含两边数据 |

Emby 页签「设置」页签同步清理：撤掉跳番剧下载的「离线下载」、写死假数值
且跳番剧播放设置的「渲染后端/硬件解码/播放缓存」、六个无读取方的
`pv.*` 开关（双字幕/字幕翻译/弹幕/片头片尾跳过/上滑锁定/关屏返回首页，
已存值保留不动）；「媒体库管理」改名「服务器管理」；转码与串流归入
「播放器」组；页签标题「我的」改「Emby 设置」与胶囊标签一致。

重复页面/入口审计见 `docs/duplicate-entrances-audit.md`（仅清单，
未删除任何页面，等逐项拍板）。
