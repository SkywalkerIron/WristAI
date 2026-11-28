# WristAI 构建指南

## 前置要求

- macOS 14.0+ (Sonoma)
- Xcode 16.0+（`codemagic.yaml` 固定用 **16.4**；`project.yml` 里的
  `SWIFT_DEFAULT_ACTOR_ISOLATION` 只有 Xcode 26 才认识，在 16.x 下会被忽略，
  语义等价——Swift 6.0 默认就是 nonisolated）
- XcodeGen (`brew install xcodegen`)

## 本地构建

### 1. 生成 Xcode 工程

```bash
brew install xcodegen
cd WristAI
xcodegen generate --project . --spec project.yml
```

### 2. 打开工程

```bash
open WristAI.xcodeproj
```

### 3. 运行测试

```bash
xcodebuild test -scheme WristAI -destination "platform=iOS Simulator,name=iPhone 16"
```

### 4. 编译

```bash
# iOS
xcodebuild build -scheme WristAI -destination "generic/platform=iOS" -configuration Release

# Watch
xcodebuild build -scheme WristAIWatch -destination "generic/platform=watchOS" -configuration Release
```

## Codemagic 云端构建

### 1. 推送代码

```bash
git remote add codemagic git@bitbucket.org:your-repo.git
git push codemagic main
```

### 2. 手动触发工作流

`codemagic.yaml` 中三个工作流的 `triggering.events` 都是空数组，**只能手动触发**。

在 Codemagic 控制台 → 项目 → 工作流 中选择：

#### validate 工作流（不需要签名）

1. 安装 XcodeGen
2. 生成 Xcode 工程
3. `xcodebuild -list` 检查 target/scheme
4. 运行单元测试（iOS 模拟器，`iPhone 16`）
5. 编译 iOS App（`generic/platform=iOS Simulator`，`CODE_SIGNING_ALLOWED=NO`）
6. 编译 Watch App（`generic/platform=watchOS Simulator`，免签名）

#### release 工作流（需要签名）

1. 检查 `TEAM_ID` 是否存在（缺失则立即失败）
2. 安装 XcodeGen
3. 把 `CM_BUILD_NUMBER` 写进 `project.yml` 的 `CURRENT_PROJECT_VERSION`，再生成工程
4. 归档 iOS + Watch App（`-allowProvisioningUpdates`）
5. 用 `PlistBuddy` 写入 `teamID` 后导出 IPA

#### watch-build 工作流（不需要签名）

1. 安装 XcodeGen
2. 生成工程
3. 编译 Watch App（`generic/platform=watchOS`）——**只做编译验证**，
   Watch App 的 `SKIP_INSTALL=YES`，单独 archive 产不出可分发包

### 3. 填写签名参数

在 Codemagic 控制台 → 项目 → 环境变量 中添加：

| 变量 | 用途 | 必需 |
|------|------|------|
| `TEAM_ID` | Apple Developer Team ID | 是 |
| `APPSTORE_KEY_ID` | App Store Connect API Key ID | 否（仅上传 TestFlight） |
| `APPSTORE_ISSUER_ID` | Issuer ID | 否（同上） |
| `APPSTORE_API_KEY_PATH` | `.p8` 私钥在构建机上的路径 | 否（同上） |

`PROVISIONING_PROFILE` / `CERTIFICATE_PASSWORD` 已不再使用：工作流走自动签名，
证书和描述文件由 Codemagic 的代码签名集成提供（见 `Docs/SIGNING_GUIDE.md`）。

## 故障排查

### xcodegen 找不到

```bash
brew install xcodegen
```

### 工程生成失败

检查 `project.yml` 语法是否正确：

```bash
xcodegen generate --project . --spec project.yml --verbose
```

### 编译失败

检查 Xcode 版本是否满足要求：

```bash
xcodebuild -version
```

### 签名失败

检查描述文件和证书是否正确配置：

```bash
security find-identity -v -p codesigning
```

### Watch App 无法安装

确保 iPhone 和 Watch App 的 Bundle ID 前缀一致（Watch ID 必须是主 App ID 的子标识符）：

```
iPhone: com.skywalkeriron.wristai
Watch:  com.skywalkeriron.wristai.watch
表盘:   com.skywalkeriron.wristai.watch.complications   （仅 ipa-unsigned）
```

侧载（免费个人团队）请用 `ipa-sideload` 工作流，它不含表盘扩展，只需要注册前两个 App ID。

### 首次构建建议操作流程

1. 在本地使用 XcodeGen 生成工程
2. 在 Xcode 中打开工程，检查所有 target 是否正确
3. 在 Xcode 中配置签名（Team ID 和描述文件）
4. 在 iPhone 模拟器上运行，验证基本功能
5. 连接 Apple Watch，验证 Watch App
6. 推送代码到 Codemagic，手动触发 validate 工作流
7. 如果 validate 通过，手动触发 release 工作流
