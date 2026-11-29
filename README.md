# WristAI

WristAI 是 iPhone 和 Apple Watch 上的原生 AI 对话客户端，支持 iOS 18、watchOS 11 及以上版本。两台设备都可以用自己的配置直连 OpenAI 兼容 API。

## 第一次提问

1. 在 iPhone「对话」页选择「添加 API 服务」，填写服务名称、HTTPS Base URL 和 API Key。
2. 选择「测试并获取模型」，从列表选择模型。服务没有模型列表时，填入服务商提供的模型 ID。
3. 选择「开始对话」，使用键盘或键盘听写输入并发送消息。回复支持流式显示、停止、重试和朗读。

Apple Watch 上选择「手动配置 → 添加服务」，填写名称、HTTPS 地址、API Key 和模型 ID，然后选择「保存并选用」。回到首页，点按「语音提问」，在系统输入界面选麦克风。也可以从「文字输入」进入。配对 iPhone 上的「手表 → 立即同步配置」是另一条配置路径，界面会显示手表是否确认收到。

## 安装与验证

- 侧载 IPA 用免签名工作流归档，包含 iPhone App 与嵌套的 Watch App。SideStore 的官方流程仅覆盖 iPhone 安装和续签。安装手表推荐使用 Xcode 与 Apple Account，免费 Personal Team 的描述文件有效期为 7 天。步骤见 [签名与安装指南](Docs/SIGNING_GUIDE.md)。
- v2 产品源码在 Codemagic `validate` #15 中通过双端编译和 110 项测试。`ipa-sideload` #3 产出 `WristAI-v2-unsigned.ipa`。归档详情、后续验证与真机范围见 [开发报告](Docs/DEVELOPMENT_REPORT.md) 与 [已知问题](Docs/KNOWN_ISSUES.md)。

## 工程

`Shared/` 是 API、SwiftData、Keychain、WatchConnectivity、对话、语音和设计组件。`iOS/` 和 `WatchOS/` 实现各自的交互。`WatchWidgets/` 实现表盘和智能叠放的快捷入口。`Tests/` 编译 Shared 并通过模拟器运行。

```sh
brew install xcodegen
xcodegen generate --project . --spec project.yml
python3 scripts/check_signing.py
```

常规工程包含 Widget。使用 `project-sideload.yml` 生成 `WristAISideload.xcodeproj` 可以在安装和续签时省掉 Widget 的签名目标。两份 spec 会生成对应的 Info.plist。工程与 CI 用法见 [构建指南](Docs/BUILD_GUIDE.md)。

| Codemagic 工作流 | 作用 |
| --- | --- |
| `validate` | 生成工程，检查配置，编译 iOS、watchOS 和 Widget，运行 iOS 模拟器测试 |
| `ipa-sideload` | 归档并校验带 Watch、无 Widget 的免签名 IPA |
| `watch-build` | 单独编译 Watch 和 Widget |
| `ipa-unsigned` | 归档含 Widget 的免签名 IPA |
| `release` | 预留正式签名和导出，需另行配置 |

## 隐私

API Key 存入设备 Keychain。提问时，所选 HTTPS 服务会收到请求内容和认证信息。系统负责键盘听写。启用历史同步后，已结束的对话会发送至已配对设备。应用不引入分析 SDK。详见 [安全与隐私](Docs/SECURITY.md)。
