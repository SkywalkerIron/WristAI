# WristAI 签名与安装

## SideStore 装 iPhone

SideStore 官方文档给出 iPhone 安装、刷新和设备配对步骤，未承诺能部署嵌套的 watchOS App。IPA 结构正确只说明 Watch bundle 已归档。Apple Watch 还需要匹配本机的描述文件、Watch 签名以及彼此匹配的 iPhone 和 Watch bundle ID。WatchBridge 和专门的 iLoader 分支实现了额外的 Watch 安装流程。工具作者的设备验证不能替代 WristAI 的侧载验证。若 iPhone 安装后 Watch App 未出现，走下节 Xcode 安装。iPhone 功能可以独立使用。 [SideStore 安装](https://docs.sidestore.io/docs/installation/install.html) · [WatchBridge 上游项目](https://github.com/AdminZachary/WatchBridge)

1. 按 SideStore 文档完成 iPhone 上的信任、Developer Mode 和 LocalDevVPN 配置。
2. 打开 SideStore 的「My Apps」，用「+」选择 `WristAI-v2-unsigned.ipa`，由工具使用你的 Apple Account 签名并安装。
3. 在「My Apps」观察剩余天数。到期前连接 LocalDevVPN，点 WristAI 旁的天数刷新签名，或使用「Refresh All」。同时刷新 SideStore。如果 SideStore 已过期，按官方安装流程恢复 SideStore 后再刷新 WristAI。 [SideStore 续签说明](https://docs.sidestore.io/docs/faq.html) · [LocalDevVPN 要求](https://docs.sidestore.io/docs/installation/prerequisites.html)

## 用 Xcode 与免费 Apple Account 安装 Watch

1. 在 Mac 安装支持两台设备系统版本的 Xcode，把手表配对到 iPhone，将 iPhone 用 USB 连到 Mac。在 Xcode 的设备窗口识别配对手表。根据提示在 iPhone 和 Watch 启用「设置 → 隐私与安全性 → 开发者模式」，重启后在两台设备上确认。 [Apple 开发者模式](https://developer.apple.com/documentation/xcode/enabling-developer-mode-on-a-device) · [Apple 设备管理](https://developer.apple.com/documentation/Xcode/managing-your-simulated-and-physical-devices-in-device-hub)
2. 在 Xcode 的 Accounts 中登录 Apple Account。先使用两 target 工程降低临时 App ID 消耗。执行：

   ```sh
   xcodegen generate --project . --spec project-sideload.yml
   open WristAISideload.xcodeproj
   ```

3. 在 `WristAI`、`WristAIWatch` 的 Signing & Capabilities 中开启 Automatically manage signing，两个目标都选同一个 Personal Team。如果 App ID 已被别的 Team 注册，在 spec 中同时修改 iPhone 和 Watch 的 bundle ID，以及 `WKAppBundleIdentifier` 与 `WKCompanionAppBundleIdentifier`，再重新生成工程并选 Team。两端使用相同的新前缀。
4. 选择 `WristAISideload` scheme 和连接的真机 iPhone，执行 Product → Run。接着选择 `WristAISideloadWatch` scheme 和配对的 Apple Watch 真机，再执行 Run。Apple 的 Watch scheme 默认只部署手表程序，分别运行两个 scheme 能确认两个程序都已安装。带 Widget 时使用 `project.yml` 中的 `WristAI`、`WristAIWatch`，并为 Widget 选择同一个 Team。 [Apple watchOS 工程文档](https://developer.apple.com/documentation/technotes/tn3157-updating-your-watchos-project-for-swiftui-and-widgetkit)
5. 打开两端 WristAI。手表可以在「手动配置」直接填服务信息。同步时先在两台设备上打开 App，在 iPhone「手表 → 立即同步配置」确认回执后看手表模型是否可用。
6. Personal Team 描述文件从签发起有效 7 天。到期后用同一 Team、同一组 bundle ID 再运行上述两个 scheme，以重建和覆盖安装。切换 Team 或标识可能更换 App 容器及 Keychain 可见范围。Apple 也限制临时 App ID 与设备注册数量。 [Apple Personal Team 限制](https://developer.apple.com/help/account/basics/about-your-developer-account/)

如果保存凭证时看到 `-34018`，这次安装的签名没有提供可用的 Keychain 权限。用第 3–4 步覆盖安装后重新输入 API Key。设备锁定导致的 Keychain 错误可在解锁并打开 App 后重试。

## 正式签名与 Codemagic

Bundle ID 为 `com.skywalkeriron.wristai`、`com.skywalkeriron.wristai.watch`、`com.skywalkeriron.wristai.watch.complications`。发布工程为三者分别提供同一 Team 下的有效身份和描述文件，并将后两个嵌入目标设为 `SKIP_INSTALL=YES`。

`validate` 与 `ipa-sideload` 无需签名变量。`release` 使用 `TEAM_ID`，应在 Codemagic 凭证设置中配置三 target 的证书及描述文件，并启用 YAML 内的 `ios_signing` 后才运行。预留的 TestFlight 发布变量是 `APPSTORE_KEY_ID`、`APPSTORE_ISSUER_ID`、`APPSTORE_API_KEY_PATH`。配置和验证正式签名属于独立任务。
