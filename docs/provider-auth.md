# 服务商浏览器授权登录（Batch F）

Clara 的要求：添加的服务器直接对接官方 API，点击后在 App 里拉起浏览器进入
网站登录授权，授权后返回 App 登录成功——**除了 Emby**（保持手动服务器+账号）。

## 通用机制

- 应用内浏览器：`url_launcher` 的 `inAppBrowserView`
  （iOS = SFSafariViewController，Android = Custom Tab；桌面回退系统浏览器）。
- 回调地址统一复用 App 已有 scheme `kazumi`：
  `kazumi://auth/<provider>`（iOS Info.plist 已注册 scheme，Android
  intent-filter 已加 `host=auth`）。授权页跳回该地址时系统切回 App，
  `app_links` 把回调交给等待中的流程；校验 `state` 后用 code 换 token。
- 令牌只存本机安全存储（iOS Keychain / Android KeyStore 加密）；
  退出登录即删除本机令牌（各家官方大多无 revoke 接口，也可在官网撤销应用授权）。
- 配置来源：各添加卡片/设置页里填的 client_id（存设置盒）+ client_secret
  （只进安全存储），或编译期 `--dart-define`（见下）。**仓库里不内置任何
  client_id/secret**，需要注册的必须 Clara 用自己的开发者账号注册。

## 各家流程与注册要求

### Plex —— 无需注册，点开即用

官方 PIN 流程：App 本地生成 UUID 作 `X-Plex-Client-Identifier`
（官方允许自生成，无 secret）→ `POST https://plex.tv/api/v2/pins`
（`strong=true`）→ 应用内浏览器打开 `https://app.plex.tv/auth`
登录授权（`forwardUrl=kazumi://auth/plex`）→ 轮询
`GET /api/v2/pins/{id}` 拿 `authToken` → `GET /api/v2/user` +
`GET /api/v2/resources?includeHttps=1&includeRelay=1&includeIPv6=1`
列服务器供选择（连接地址 local 优先、relay 最后）→ 选中的服务器写入
资源库，服务器 token 进安全存储。

入口：资源库「添加来源 → Plex（浏览器授权）」。

### Jellyfin —— 无需注册，需服务器开启 Quick Connect

Quick Connect：填服务器地址 → `GET /QuickConnect/Enabled` →
`POST /QuickConnect/Initiate` 拿 6 位码 → 应用内浏览器打开服务器
Web 端（`{服务器}/web/index.html`），登录后在「设置 → Quick Connect」
输入卡片上显示的码 → App 轮询 `GET /QuickConnect/Connect?secret=…` →
`POST /Users/AuthenticateWithQuickConnect` 换 token 入库。
服务器未开启 Quick Connect 时明确提示，改用账号密码（表单保留）。
管理员开启方式：Jellyfin 控制台 → 常规 → 勾选 Quick Connect。

入口：资源库「添加来源 → Jellyfin → Quick Connect 浏览器授权」。

### Bangumi —— 需注册应用（client_id + client_secret）

官方 OAuth 授权码流程，无 PKCE 公共客户端，必须带 secret：
`https://bgm.tv/oauth/authorize` → 回调 `kazumi://auth/bangumi` →
`POST https://bgm.tv/oauth/access_token` 换 token（带 refresh_token，
快过期自动刷新）。secret 只存本机安全存储，不要提交到仓库/分享。

Clara 要做的注册（一次性）：

1. 登录 bgm.tv → 设置 → 开发者/应用（创建应用）；
2. 应用名随意（如 `LU`），回调地址（redirect_uri）填
   `kazumi://auth/bangumi`（若平台不接受自定义 scheme，需改走
   个人 Access Token 的旧方式，App 里保留）；
3. 把拿到的 `client_id`、`client_secret` 填到
   设置 → 番剧 → 追番同步 → Bangumi 账号卡片里，再点
   「浏览器授权登录 Bangumi」。
   或编译时传 `--dart-define=LU_BANGUMI_CLIENT_ID=... --dart-define=LU_BANGUMI_CLIENT_SECRET=...`。

入口只在番剧设置（追番同步页），不进 Emby/全局设置。

### 阿里网盘 —— 需注册应用（client_id；secret 可选）

开放平台 OAuth：`https://www.alipan.com/o/oauth/authorize`
（scope `user:base,file:all:read,file:all:write`）→ 回调
`kazumi://auth/aliyun` → `POST https://openapi.alipan.com/oauth/access_token`。
支持 PKCE 公共客户端：只填 client_id 也能授权（官方 PKCE 模式
access_token 约 30 天、无 refresh_token，到期重新授权）；
填了 client_secret 则走机密客户端并拿到 refresh_token 自动续期。

注册：阿里云盘开放平台（openapi.alipan.com 控制台）创建应用，
回调地址填 `kazumi://auth/aliyun`（若控制台只接受 https 回调，
需在控制台按其移动应用接入方式配置，或继续用高级粘贴令牌兜底）。
client_id/secret 填到添加卡片，或
`--dart-define=LU_ALIYUN_CLIENT_ID=... --dart-define=LU_ALIYUN_CLIENT_SECRET=...`。

### 百度网盘 —— 需注册应用（client_id + client_secret）

官方 OAuth：`https://openapi.baidu.com/oauth/2.0/authorize`
（scope `basic,netdisk`）→ 回调 `kazumi://auth/baidu` →
`GET https://openapi.baidu.com/oauth/2.0/token` 换 token
（带 refresh_token 自动续期）。无 PKCE，必须 secret。

注册：百度网盘开放平台创建应用，回调地址填 `kazumi://auth/baidu`
（若平台只接受 https 回调，同上用高级粘贴令牌兜底）。
或 `--dart-define=LU_BAIDU_CLIENT_ID=... --dart-define=LU_BAIDU_CLIENT_SECRET=...`。

### OneDrive —— 需注册应用（client_id，PKCE 无 secret）

Microsoft 身份平台授权码 + PKCE 公共客户端：
`https://login.microsoftonline.com/common/oauth2/v2.0/authorize`
（scope `offline_access User.Read Files.Read`）→ 回调
`kazumi://auth/onedrive` → `POST .../common/oauth2/v2.0/token`
（`code_verifier`，无 secret），refresh_token 自动续期。

注册：Microsoft Entra 管理中心 → 应用注册 → 新注册：
支持的账户类型选「任何组织目录 + 个人 Microsoft 帐户」；
重定向 URI 平台选「移动和桌面应用程序」，填 `kazumi://auth/onedrive`；
API 权限加 Microsoft Graph 委托权限 `Files.Read`、`User.Read`、
`offline_access`。把「应用程序(客户端) ID」填到添加卡片，
或 `--dart-define=LU_ONEDRIVE_CLIENT_ID=...`。不要创建客户端密码。

### Dropbox —— 需注册应用（App key，PKCE 无 secret）

官方 PKCE 流程（推荐给移动端）：
`https://www.dropbox.com/oauth2/authorize`
（`token_access_type=offline`）→ 回调 `kazumi://auth/dropbox` →
`POST https://api.dropboxapi.com/oauth2/token`（`code_verifier`，
无 secret），refresh_token 自动续期。

注册：Dropbox App Console 创建 Scoped access 应用，
Permissions 勾 `account_info.read`、`files.metadata.read`、
`files.content.read`；OAuth 2 Redirect URIs 加
`kazumi://auth/dropbox`。把 App key 填到添加卡片的 client_id，
或 `--dart-define=LU_DROPBOX_CLIENT_ID=...`。不要填 App secret。

### 不走浏览器授权的

- **Emby**：按要求排除，保持手动服务器 + 账号密码。
- **飞牛影视**：Emby-like API，无 OAuth 网站；手动表单 + 保存时
  AuthenticateByName 连通性校验。
- **123 云盘**：官方账号密码接口换 token（原有）。
- **115 网盘**：官方扫码登录（原有）。
- **WebDAV**：凭据表单，保存时 PROPFIND 连通性校验。
- **SMB / FTP**：无 OAuth 网站，凭据表单保存配置（暂无连通性校验客户端）。
- **光鸭云盘**：无公开接口，只存账号（原有）。

## 设置分离

- Bangumi 授权只在番剧设置（追番同步页）。
- Plex / Jellyfin / 各网盘授权只在资源库添加卡片与 Emby 设置枢纽入口。
- 全局设置不出现任何服务商授权项。

## 已知限制

- 需要注册的五家（Bangumi/阿里/百度/OneDrive/Dropbox）在 Clara
  完成注册并填入 client_id 前，点浏览器授权会明确提示先注册，
  不会用假 id 请求官方接口；高级粘贴令牌兜底始终可用。
- 若某家控制台不接受 `kazumi://` 自定义 scheme 回调，该家只能用
  粘贴令牌兜底，或后续加 https 中转页再跳回 App。
- 桌面端没有应用内浏览器且 scheme 注册不一，浏览器授权以
  iOS/Android 为准。

## TMDB（发现页）

TMDB 已内置连接配置，开箱即用，无需注册填 Key：

- 接口地址（内置）：`https://api.themoviedb.org/3`
- API 代理地址（内置）：`https://api.tmdb.org`，请求实际走
  「代理地址 + 接口路径」即 `https://api.tmdb.org/3/...`
- 图片代理地址（内置）：`https://images.tmdb.org/t/p`，海报/
  背景/logo/头像按「图片代理/尺寸/路径」拼接
- API Key：应用内置默认值，界面不展示（设置里 Key 框留空
  即表示正在用内置）

四项都可在 Emby 设置枢纽「发现与 TMDB → TMDB 连接设置」里
自定义：填写覆盖内置，清空恢复内置；API 代理填 `-` 关闭代理
直连接口地址。自定义 Key（v3 Key 或 v4 Read Access Token 均可）
存安全存储，旧版本填过的 Key 自动成为自定义覆盖。设置弹窗内
有「测试连接」，用当前填写的配置探活且不回显凭据。
