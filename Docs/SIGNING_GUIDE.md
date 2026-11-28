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
- 上传 TestFlight 后 7 天内有效，之后需要重新上架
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

在 Codemagic 控制台 → 项目 → 环境变量 中添加：

```
TEAM_ID=你的 Team ID
PROVISIONING_PROFILE=描述文件 UUID
CERTIFICATE_PASSWORD=证书密码
APPSTORE_API_KEY=API Key
APPSTORE_KEY_ID=Key ID
APPSTORE_ISSUER_ID=Issuer ID
```

### 5. Watch App 签名

Watch App 和 Watch Complication 都需要单独签名：

- Watch App: `com.wristai.app.watchkitapp`
- Watch Complication: `com.wristai.app.watchkitapp.watchcomplication`

## 证书管理

### 导出证书

```bash
# 导出证书
security find-identity -v -p codesigning
security find-identity -v -p codesigning -c "Apple Distribution" -p "Your Team ID"
```

### 导入证书

在 Xcode → Preferences → Accounts → Apple ID → Manage Certificates：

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
