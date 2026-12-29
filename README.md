# Stickie · 贴贴

把自己存的图片拖进「贴贴」，框选后一起添加到 Mac 的 iMessage 个人贴纸库。也可以浏览 QQ 本地表情、微信系统表情，打开 Telegram Desktop 导出的静态贴纸，或拖到访达导出。

[下载 1.4.0（Apple Silicon）](https://github.com/deemoe404/StickerBridge/releases/download/v1.4.0/Stickie-1.4.0-arm64.zip) · [发布说明](https://github.com/deemoe404/StickerBridge/releases/tag/v1.4.0) · [使用指南](docs/guide.md) · [开发与测试](docs/development.md) · [贡献指南](#贡献指南) · [更新记录](CHANGELOG.md)

1.3.1 起，应用文件统一为 `Stickie.app`。简体中文显示「贴贴」，繁体中文显示「貼貼」，英文显示 Stickie。

## 安装与使用

需要 **Apple Silicon Mac 和 macOS 26.0 或更高版本**。应用使用临时签名，未经 Apple 公证。下载后可用 [SHA256SUMS.txt](https://github.com/deemoe404/StickerBridge/releases/download/v1.4.0/SHA256SUMS.txt) 核对文件。

1. 解压下载包，把里面的应用拖到「应用程序」。从旧版升级请先阅读[改名说明](docs/guide.md#从贴纸桥升级)。
2. 打开应用，在微信旁点「系统表情」即可加载本机微信自带的图片，无需选择账号文件夹。也可以选择 QQ 并点「允许读取」，或直接将本地图片拖入窗口。
3. 点选表情，或从空白处拖动框选。将选中的表情拖到访达，或点「导出」。

![贴贴浏览 QQ 商城表情包「迪莫的日常」，右侧预览「上班」](docs/preview.png)

### 添加到 iMessage

**macOS 26 的写入支持仍为实验功能。** 先在「设置 → iMessage」查看兼容性自检。应用在 macOS 26 和 27.4（26D5036g）上用临时库测试静态图和 GIF，自检通过后才开放连接。其他系统版本或自检未通过时，仍可浏览和导出。

写入使用非公开框架，添加前会生成加密备份并在副本上试写。贴纸可能通过 iCloud 同步。请先阅读[连接步骤](docs/guide.md#添加到-imessage)和[备份说明](docs/guide.md#系统兼容性和备份)。

### 更新与语言

- **1.2.0 用户请手动下载一次**，退出旧版后替换应用。1.3.0 用户可直接在「贴纸桥 → 检查更新…」中升级。
- 从 1.3.0 起，应用默认每天检查 GitHub Releases。可以在「设置 → 通用」开启自动下载并在退出时安装，或从「贴贴 → 检查更新…」手动检查。更新清单和安装包均会验签。
- 1.3.1 起支持简体中文、繁体中文和英文。默认跟随 macOS，也可在「系统设置 → 通用 → 语言与地区 → 应用程序」中为贴贴单独选择语言。

## 贡献指南

想为贴贴做点什么？可以从下面三个方向挑一个小问题入手。欢迎先到 [Issues](https://github.com/deemoe404/StickerBridge/issues) 分享使用场景、样本或实现思路。

### 从微信导入表情

希望能把「我的收藏」和商城表情分开导入，保留收藏顺序和 GIF 动画。可以先从用户主动导出的图片入手，测试无扩展名图片的识别、原图与缩略图的去重。请勿读取聊天记录、提取密钥或要求用户关闭 SIP。

### 从 Telegram 导入贴纸

希望能分别浏览「我的收藏」和已添加的贴纸包。可以先用同一张贴纸既在收藏里、又在贴纸包里的样本，验证分类是否完整、合并浏览时是否只显示一次。也欢迎测试 TGS 和 WebM 动态贴纸的透明背景、播放速度和循环效果。

### 导出到 Telegram，制作贴纸包

希望能在贴贴里多选图片，调整顺序、给每张贴纸关联 Emoji，再创建 Telegram 贴纸包。可以先做静态图片的尺寸和文件大小检查，标出需要调整的图片。上传前应让用户预览整包并确认。

### 提交改动

导入可从 [Scanner.swift](Sources/Services/Scanner.swift) 看起，图片处理和导出可参考 [Renderer.swift](Sources/Services/Renderer.swift) 与 [Exports.swift](Sources/Services/Exports.swift)。提交 Pull Request 时，请说明改动内容和[测试方法](docs/development.md)。如果涉及动图，请注明是否验证了实际播放。样本请使用可公开分享的素材，避免提交聊天数据、登录凭据或个人信息。

## 本地开发

安装完整 Xcode，在仓库根目录运行以下命令。首次构建自动下载并校验 Sparkle 2.11.1。

```sh
./script/build_and_run.sh  # 构建并启动
./script/test.sh           # 离线测试，含独立贴纸库回读
```

## 许可证

Stickie 的代码采用 [MIT 许可证](LICENSE)。第三方依赖遵循各自的许可证。截图中的第三方表情归原权利人所有，不在本项目的 MIT 授权范围内。
