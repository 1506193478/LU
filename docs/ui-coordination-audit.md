# 全 app UI 协调审计（2026-12-13）

Clara 反馈：不要 Pv 白卡；设置项与 Emby 弹层不对称不协调；
要求彻底检查全 app UI 是否协调。

## 审计方法

- 全仓 grep：`Pv*` 命名、硬编码 `Colors.white` 卡面、
  `EdgeInsets.fromLTRB` 左右不对称、页面边距 20/16/15/14 混用、
  圆角 12/14/15/16/18/20 混用、行高 48/50/54 混用。
- 逐层看共享件：设置层、分组卡、弹层表面、Emby 表单零件、
  上下文面板、主题（immersive_theme / RexPalette）。

## 发现的不协调（已修）

| 问题 | 例子 | 修复 |
|---|---|---|
| Pv 白卡是唯一语言 | `LuColors.card` 浅色纯白、页面粉灰底 | 雾面/石墨双材质，Pv 命名全仓退场（持久化键 `pv.*` 不改） |
| 页面边距四套 | 设置 16、Emby 分组 20、行内 15、弹层 14/6 | `LuSpace.page/rowH = 16` 全 app 统一 |
| 行高三套 | 设置 54、LuRow 50、Emby 表单行 48 | `LuSpace.rowMinHeight = 54` |
| 图标盒两套 | 28×28 r8 与 30×30 r9 | `LuSpace.iconBox 30 / iconRadius 9` |
| 分隔线不对称 | 左 15/16、右贴边 | 与标题对齐（58）+ 右侧 16 收尾 |
| 弹层顶栏标题偏心 | 左 52 右 76 | 左右等宽 76，标题居中 |
| 弹层行左右不等 | 左 14 右 12/6，嵌套行 26/8 | 左右统一 16 |
| 分组圆角四套 | 12/15/16/20 | `LuRadius.group 20 / card 18 / sheet 28 / field 12` |
| 弹层表面纯白渐变 | adaptive sheet 浅色 #FFFFFF 起 | 与卡面同族雾面渐变 |
| 主题三套底色 | immersive / RexPalette / LuColors 各一份 | 同步同一组值 |
| 开关两套 | 表单行缩放 Material Switch | 双材质 `LuAdaptiveSwitch` |
| 资源库卡白渐变 | LuLibTone 以纯白开头 | 带色雾面渐变 + 发丝描边 |
| 统计卡/直播卡纯白 | emby_page 硬编码 white | `LuColors.card` |
| 一起看行 50/15 | syncplay 自绘行 | 54/16 与设置行一致 |

覆盖页面：设置全部二级页、Emby 首页/资源库/搜索/设置/弹层/表单、
发现/TMDB、我的、推荐、搜索、历史、下载、收藏、一起看、时间表、
规则管理、同步设置、桌面侧栏、上下文面板、底部弹层。

保留例外：播放器全屏深色皮肤、二维码白底（扫码需要）、
海报/背景图上的白色文字与徽章（透明水印徽章不变）。

## 直播 / 音乐 / 有声书现状（等预览确认后再做专用 UI）

- 直播 `EmbyLiveTvPage`：频道列表 + 节目单，播放复用视频播放器
  （禁 seek）。缺：专用直播 UI（频道墙/节目单时间轴/换台手势）。
- 音乐 `EmbyMusicPage` + `EmbyAudioPlayerPage`：专辑/歌手/歌曲列表 +
  通用音频页（倍速/睡眠定时/队列）。缺：专用音乐播放器
  （唱片视觉/歌词/迷你播放器/后台播放）。
- 有声书 `EmbyAudiobooksPage` + `EmbyAudiobookPage`：列表/详情/章节续播，
  播放复用通用音频页。缺：专用有声书播放器（章节目录/书签/进度记忆 UI）。
- 本轮只把三者的列表页边距/卡面纳入令牌统一，未动播放器；
  专用 UI+播放器等 Clara 确认预览后再实现。

## 验证

- `flutter analyze --no-fatal-infos`：0 error / 0 warning（126 条既有 info）
- `flutter test`：302/302 通过（含新增令牌/匹配测试）
- 真机视觉仍需 Clara 确认：浅色雾面是否够「不白」、胶囊/面板恢复形态、
  TMDB 无服务器首页、设置/弹层对齐。
