# FastXPU iOS

西安工程大学（XPU）校园服务的第三方 iOS 客户端，SwiftUI 编写、零第三方依赖，直接对接学校各业务系统，不经过任何自建后端。

> 非官方项目，与西安工程大学无任何隶属关系。仅供本人学习与自用。

## 功能

- 一卡通：付款码、余额、消费流水（按月分页，最远覆盖学校保留的 6 个自然月）、消费统计
- 浴室：用水码、洗浴记录与统计（按月查询）
- 教务：课表、成绩、考试
- 学工：请假、签到、离返校
- 校园网：自助解绑
- 通知、公告、问卷

## 环境

| 项 | 值 |
|---|---|
| 最低系统 | iOS 18.0（iPhone / iPad 通用） |
| 架构 | arm64 |
| Bundle ID | `local.fastxpu.ios` |
| 当前版本 | 1.4.2 (build 10) |

## 构建

```bash
# 0. 配置本机密钥（仓库不含真实值）
cp Config/Secrets.example.swift FastXPU/Core/Secrets.swift
#    然后填入你自己的 16 字节 ASCII 密钥

# 1. 生成图标（仓库不存 PNG，用脚本复现）
swift Scripts/make-icon.swift

# 2. 出未签名 IPA，产物在 Build/ 并自动复制到桌面共享目录
bash Scripts/build-ipa.sh
```

Xcode 直接打开 `FastXPU.xcodeproj` 亦可。版本号与 Bundle ID 集中在 `BuildSettings.xcconfig`。

## 目录

```
FastXPU/
├── App/        入口、全局状态
├── Core/       HTTP、Cookie 罐、国密 SM4/SM3、WebVPN、日志、缓存
├── Api/        各业务系统客户端（Portal / Ykt / Bath / Jw / Wz / Xg / Dr）
├── VM/         AppViewModel（状态机 + 预加载）
└── UI/         主题、组件、13 个页面
Scripts/        出包与图标脚本
```

## 说明

- 登录凭据只用于向学校统一认证换取一次性票据，仅保存在本机钥匙串 / UserDefaults，不上传任何第三方。
- 客户端未做任何绕过鉴权的操作，所有数据均来自本人在校账号有权访问的接口。
- 学校接口随时可能变动，接口不可用时以日志定位，不做逆向破解。

## 许可证

MIT License，见 [LICENSE](LICENSE)。本项目与西安工程大学官方无关，属非官方第三方客户端。
