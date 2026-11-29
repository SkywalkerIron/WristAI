# WristAI 构建指南

## 工程和本地验证

XcodeGen 从 `project.yml` 生成完整工程，从 `project-sideload.yml` 生成省略 Widget 的侧载工程。修改 Bundle ID、部署版本、Info.plist 属性或嵌入目标时改对应 spec。生成工程会覆盖 spec 所引用的 plist。

```sh
brew install xcodegen
xcodegen generate --project . --spec project.yml
xcodebuild -list -project WristAI.xcodeproj
xcodebuild build -project WristAI.xcodeproj -scheme WristAI \
  -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO
xcodebuild build -project WristAI.xcodeproj -scheme WristAIWatch \
  -destination 'generic/platform=watchOS Simulator' CODE_SIGNING_ALLOWED=NO
xcodebuild test -project WristAI.xcodeproj -scheme WristAI \
  -destination 'platform=iOS Simulator,name=iPhone 16' \
  -parallel-testing-enabled NO -resultBundlePath build/TestResults.xcresult CODE_SIGNING_ALLOWED=NO
```

静态校验 `scripts/check_signing.py` 需要 PyYAML。Linux 可以执行它来检查两个工程的标识、嵌入关系、图标及 ATS 设置。Xcode 相关步骤由 macOS 上的 Codemagic 执行。

## 云端流程

1. 将改动提交并推送到 GitHub 的 `origin/master`。
2. 手动触发 `validate`。它用 Xcode 16.4 生成主工程，检查目标和签名配置，编译 iOS、watchOS 和 Widget，然后在 iPhone 16 模拟器上运行 XCTest。汇总脚本保留各阶段的成功或失败标记，并输出 `xcresulttool` 测试摘要。
3. 检查构建详情中的 commit 与本地一致。所有步骤通过后手动触发 `ipa-sideload`。它对同一分支执行免签名设备归档，导出 `build/WristAI-v2-unsigned.ipa`。
4. 下载产物并检查 `Payload/WristAI.app/Watch/WristAIWatch.app` 与关联 bundle ID，确认包中省略 Widget。安装与续签见 [签名指南](SIGNING_GUIDE.md)。

两个工作流都无需签名变量。Codemagic 项目 ID 为 `6b0ac233c35baddb623ee7f3`。使用 MCP 时为本任务授权 `master` 和两个指定工作流，并等待当前构建进入终态再触发下一次。

`watch-build` 单独验证手表与 Widget，`ipa-unsigned` 归档含 Widget 的免签名包。所有工作流都为手动触发。需要正式签名和导出时，按 [签名指南](SIGNING_GUIDE.md) 单独配置 `release` 的 Team 与描述文件。
