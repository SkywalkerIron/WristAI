# WristAI — 隐私与安全

## API Key 存储
- API Key 保存在设备 Keychain 中，不出现在配置文件、日志或普通 UserDefaults 中。
- 删除 API 服务时会同时删除关联的 Keychain 条目。

## 数据存储
- 聊天记录使用 SwiftData 持久化在应用沙盒内。
- 聊天数据不会上传到任何服务器，除非用户主动导出并分享。

## 网络传输
- 默认使用 HTTPS。
- 仅允许 loopback (127.0.0.1 / localhost) 的 HTTP 地址，用于局域网测试。
- 不关闭 TLS 证书校验，不全局放宽 App Transport Security。

## 数据同步
- iPhone 与 Apple Watch 通过 WatchConnectivity 同步配置和聊天记录。
- API Key 通过 WatchConnectivity 的实时消息通道传输，接收后立即写入本地 Keychain。
- 同步过程不经过任何第三方服务器。

## 语音数据
- 语音输入使用系统原生听写功能，音频数据由系统处理，不会离开设备。
- 语音播报使用 AVSpeechSynthesizer，音频数据由系统处理，不会离开设备。
- 不引入第三方语音 SDK，不持续后台监听。

## 日志
- 日志会自动脱敏，API Key 不会出现在日志中。
- 应用内提供错误日志查看和清除功能。

## 数据清除
- 用户可以在设置中一键清除所有聊天记录和配置。
- 清除操作会同时删除 Keychain 中所有 API Key。

## 第三方依赖
- 不引入不必要的分析统计 SDK。
- 不擅自上传聊天记录或录音。
