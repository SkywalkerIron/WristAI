# WristAI 构建指南

## 前置要求

- macOS 14.0+ (Sonoma)
- Xcode 16.0+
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

在 Codemagic 控制台 → 项目 → 工作流 中选择以下工作流：

#### validate 工作流

1. 安装 XcodeGen
2. 生成 Xcode 工程
3. 运行单元测试 (iOS Simulator)
4. 编译 iOS App (Release)
5. 编译 Watch App (Release)
6. 检查工程一致性

#### release 工作流

1. 安装 XcodeGen
2. 生成 Xcode 工程
3. 设置构建版本 (使用 `CM_BUILD_NUMBER`)
4. 归档 iOS + Watch App
5. 导出 IPA

#### watch-archive 工作流

1. 安装 XcodeGen
2. 生成工程
3. 单独归档 Watch App

### 3. 填写签名参数

在 Codemagic 控制台 → 项目 → 环境变量 中添加：

| 变量 | 用途 | 获取方式 |
|------|------|----------|
| `TEAM_ID` | Apple Developer Team ID | Apple Developer 账号 → Membership |
| `PROVISIONING_PROFILE` | 描述文件 UUID | Xcode → Signing & Capabilities |
| `CERTIFICATE_PASSWORD` | 签名证书密码 | 导出证书时设置 |
| `APPSTORE_API_KEY` | App Store Connect API Key | App Store Connect → Users and Access → Keys |
| `APPSTORE_KEY_ID` | API Key ID | 同上 |
| `APPSTORE_ISSUER_ID` | Issuer ID | 同上 |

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

确保 iPhone 和 Watch App 的 Bundle ID 前缀一致：

```
iPhone: com.wristai.app
Watch: com.wristai.app.watchkitapp
```

### 首次构建建议操作流程

1. 在本地使用 XcodeGen 生成工程
2. 在 Xcode 中打开工程，检查所有 target 是否正确
3. 在 Xcode 中配置签名（Team ID 和描述文件）
4. 在 iPhone 模拟器上运行，验证基本功能
5. 连接 Apple Watch，验证 Watch App
6. 推送代码到 Codemagic，手动触发 validate 工作流
7. 如果 validate 通过，手动触发 release 工作流
