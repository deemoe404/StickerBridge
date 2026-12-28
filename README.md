# StickerBridge · 贴纸桥

在 Mac 上浏览 QQ 等应用的本地表情，拖到访达导出，或添加到 iMessage 个人贴纸库。

[下载 v1.2.0](https://github.com/deemoe404/StickerBridge/releases/tag/v1.2.0) · [使用指南](docs/guide.md) · [开发与测试](docs/development.md) · [更新记录](CHANGELOG.md)

## 安装与使用

需要 **Apple Silicon Mac 和 macOS 27.0 或更高版本**。发布包使用临时签名，未经 Apple 公证。

1. 解压 `StickerBridge-1.2.0-arm64.zip`，将「贴纸桥」拖到「应用程序」。
2. 打开贴纸桥，选择 QQ 并点「允许读取」，或直接将本地图片拖入窗口。
3. 点选表情，或从空白处拖动框选。将选中的表情拖到访达，或点「导出」。

**添加到 iMessage** 仅支持 macOS 27.4（26D5036g），使用非公开框架，改动可能经 iCloud 同步。首次添加前请查看[连接步骤](docs/guide.md#添加到-imessage)和[备份说明](docs/guide.md#系统兼容性和备份)。

## 本地开发

安装完整 Xcode，在仓库根目录运行以下命令。无需下载第三方依赖。

```sh
./script/build_and_run.sh  # 构建并启动
./script/test.sh           # 运行测试（完整测试需 macOS 27.4，26D5036g）
```

![贴纸桥浏览 QQ 商城表情包「迪莫的日常」，右侧预览「上班」](docs/preview.png)
