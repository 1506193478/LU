# 推送自动出包（一次性网页修改）

Muse 的 GitHub 连接没有 workflows 权限，推不了 `.github/workflows/*`，
也触发不了手动构建。Clara 在网页端改一次 `ios.yml` 后，
以后每次推 main（改了 lib/pubspec/ios）自动构建未签名 IPA，
不用再手动点 Run workflow。

## 步骤

1. 打开 https://github.com/1506193478/LU/blob/main/.github/workflows/ios.yml
2. 点右上角铅笔（Edit this file）
3. 把文件开头这段：

```yaml
name: iOS IPA

# 只在手动点击时跑，不占每次 push 的额度，也方便反复重试。
on:
  workflow_dispatch:
```

替换成：

```yaml
name: iOS IPA

# 推 main 自动出包（只在代码相关路径变化时），也可手动触发重试。
on:
  workflow_dispatch:
  push:
    branches: [main]
    paths:
      - 'lib/**'
      - 'ios/**'
      - 'assets/**'
      - 'pubspec.yaml'
      - 'pubspec.lock'
      - '.github/workflows/ios.yml'

concurrency:
  group: ios-ipa-${{ github.ref }}
  cancel-in-progress: true
```

4. 点 Commit changes 提交到 main。这次提交本身会触发一次构建，
   跑完在 Actions → iOS IPA → 最新运行底部 Artifacts 下载 `LU-ios-ipa`。

之后 Muse 推代码会自动出包；构建失败 Muse 会看日志直接修再推。
