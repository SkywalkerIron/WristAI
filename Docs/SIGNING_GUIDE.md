# WristAI 签名指南

## 签名类型

### 免费签名（7 天有效期）

- 使用 Xcode 登录 Apple ID
- 选择 "Personal Team"
- 可以编译和真机安装
- 7 天后自动过期，需要重新编译
- 适用于开发和测试

### 正式签名（Apple Developer Program）

- 需要付费 Apple Developer 账号（$99/年）
- 在 Apple Developer 网站创建 App ID 和描述文件
- 在 Xcode 中选择 "Automatically manage signing"
- **TestFlight 构建的有效期是 90 天**：每个上传的构建在 90 天后过期，测试者需要更新到新构建；
  过期后重新上传即可，不需要「重新上架」
- 适用于发布

## 签名配置

### 1. 创建 App ID

在 Apple Developer 网站 → Certificates, Identifiers & Profiles → Identifiers：

- iPhone App: `com.wristai.app`
- Watch App: `com.wristai.app.watchkitapp`
- Watch Complication: `com.wristai.app.watchkitapp.watchcomplication`

### 2. 创建描述文件

在 Apple Developer 网站 → Certificates, Identifiers & Profiles → Profiles：

- 选择 "iOS App Development" 或 "App Store"
- 选择上述 App ID
- 选择设备（开发用）或所有设备（发布用）
- 下载描述文件

### 3. 在 Xcode 中配置

1. 打开 Xcode → 选择项目 → Signing & Capabilities
2. 选择 Team
3. 选择 "Automatically manage signing"
4. Xcode 会自动下载描述文件

### 4. 在 Codemagic 中配置

`codemagic.yaml` 的 `release` 工作流用**自动签名**（`CODE_SIGN_STYLE=Automatic` +
`-allowProvisioningUpdates`），因此需要两样东西：

1. 构建机上有可用的分发证书和描述文件 —— 在 Codemagic → 项目 → 代码签名 里配置，
   然后把 `codemagic.yaml` 中注释掉的 `ios_signing` 段取消注释：

   ```yaml
   environment:
     ios_signing:
       distribution_type: app_store
       bundle_identifier: com.wristai.app
   ```

2. 环境变量（Codemagic → 项目 → 环境变量）：

   | 变量 | 用途 | 必需 |
   |------|------|------|
   | `TEAM_ID` | Apple Developer Team ID | 是（缺失时工作流会在第一步明确失败） |
   | `APPSTORE_KEY_ID` | App Store Connect API Key ID | 否，仅上传 TestFlight 时需要 |
   | `APPSTORE_ISSUER_ID` | Issuer ID | 否，同上 |
   | `APPSTORE_API_KEY_PATH` | 构建机上 `.p8` 私钥路径 | 否，同上 |

   > 旧版本的 `PROVISIONING_PROFILE` / `CERTIFICATE_PASSWORD` 已不再被 `codemagic.yaml` 读取：
   > 描述文件由自动签名管理，证书由 Codemagic 的代码签名集成安装。只有在你改回手动签名时才会用到它们。

`exportOptions.plist` 里的 `teamID` 是占位符 `$TEAM_ID`，`xcodebuild` 不会展开它，
工作流在导出前用 `PlistBuddy` 把真实值写进 `build/exportOptions.plist` 的副本。

### 5. Watch App 签名

Watch App 和 Watch Complication 都需要单独签名：

- Watch App: `com.wristai.app.watchkitapp`
- Watch Complication: `com.wristai.app.watchkitapp.watchcomplication`

两者的 `SKIP_INSTALL` 都是 `YES`：它们作为内嵌内容随 iOS App 一起归档分发。
**不要单独归档 Watch App**（`watch-build` 工作流只做编译验证），App Store 只接受
包含 Watch App 的 iOS 归档。

## 证书管理

### 导出证书

```bash
# 查看本机可用的代码签名身份（只能列出，导出需要在「钥匙串访问」里右键证书 → 导出 .p12）
security find-identity -v -p codesigning
```

### 导入证书

在 Xcode → Settings → Accounts → Apple ID → Manage Certificates：

- 点击 "+" 添加证书
- 选择证书类型
- 输入密码

## 常见问题

### 证书不匹配

错误信息：`Provisioning profile doesn't include signing certificate`

解决方法：重新生成描述文件，确保证书和描述文件匹配。

### Team ID 不匹配

错误信息：`No signing certificate "iPhone Distribution" found`

解决方法：在 Xcode 中选择正确的 Team ID。

### 设备不在描述文件中

错误信息：`The device is not in the provisioning profile`

解决方法：在 Apple Developer 网站添加设备 UDID 到描述文件。

### Watch App 无法安装

错误信息：`Watch App is not signed correctly`

解决方法：确保 Watch App 和 iPhone App 的 Bundle ID 前缀一致。

## 首次构建建议操作流程

1. 在 Xcode 中配置签名（Team ID 和描述文件）
2. 在 iPhone 模拟器上运行，验证基本功能
3. 连接 Apple Watch，验证 Watch App
4. 推送代码到 Codemagic，手动触发 validate 工作流
5. 如果 validate 通过，手动触发 release 工作流
6. 在 Codemagic 控制台下载 IPA
7. 上传到 TestFlight 或直接安装到设备
