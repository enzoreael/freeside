# Freeside 简体中文汉化版

基于 [enzoreael/freeside](https://github.com/enzoreael/freeside) v1.0.2（build 16）源码，
于 2027-01-02 加入简体中文（zh-Hans）本地化，版本记为 1.0.2（build 17）。
本修改版与原项目一样以 AGPL-3.0 发布，源码即本仓库。

## 汉化范围

- 界面文字：主页、应用、软件源、设置、账户与签名、证书、描述文件、安装选项、
  配对、插件、日志页标题、弹窗与错误提示等，共 800 余条，见
  `Freeside/Localizable.xcstrings`。
- 本地网络权限说明见 `Freeside/InfoPlist.xcstrings`。
- iPhone 语言为简体中文时自动显示中文；其他语言仍显示英文原文。
- 以下内容保持原文：技术日志（方便对照上游排查问题）、软件源提供的应用名称与
  介绍、Bundle ID / App ID 等标识符、证书名称。

实现方式：共享视图组件把英文字符串作为 `LocalizedStringKey` 查找翻译；
带变量拼成的句子通过 `Freeside/App/Localization.swift` 的 `L()` 按英文句式查表后填入变量。

## 编译

需要 macOS + Xcode 26.6 或更高版本（iOS 27 SDK），与原项目要求相同：

```sh
./scripts/build_unsigned_ipa.sh   # 产出 build/Freeside.ipa（未签名）
```

没有 Mac 时可用仓库自带的 GitHub Actions 工作流
`.github/workflows/build-zh-hans-ipa.yml`：在 macOS runner 上编译未签名 IPA，
并作为 artifact 与 Release 附件发布。

## 安装

产出的 IPA 未签名，安装前需要用自己的 Apple Development 身份签名
（AltStore / SideStore / Feather / Sideloadly / Zeus 等），与原版相同。
签名后在 Freeside 内按提示添加证书与描述文件即可。

支持范围与原版相同：A12 及以上 iPhone，iOS 27.0.1–27.2.1。
超出该 iOS 范围时设备访问引擎无法工作，请先确认系统版本再安装。

> 构建状态：汉化源码在 `zh-hans` 分支，推送后由 GitHub Actions 在 macOS 上编译未签名 IPA 并发布到 Releases。
