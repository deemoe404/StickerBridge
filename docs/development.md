# 构建与测试

[返回首页](../README.md) · [系统兼容性和备份](guide.md#系统兼容性和备份)

使用已配置完整 Xcode 的 Mac，本次构建使用 macOS 27.0 SDK 和 Xcode 自带的 Swift、Clang，不需下载第三方包。在源码目录运行以下命令。

```sh
./script/build_and_run.sh --build-only
./script/test.sh
./script/build_and_run.sh --gallery
```

1. 第一条命令生成 `outputs/贴纸桥 1.2.0/贴纸桥.app` 和 `贴纸桥.zip`。正式运行可直接打开 App。`./script/build_and_run.sh --verify` 会构建、启动正式应用并检查进程。构建脚本不会强制关闭正在使用的同一版本。
2. 第二条命令验证图像识别、导出字节、动画、批次、重复项、权限错误、备份提取和独立库回读。完整框架测试要求 Apple Silicon 和 macOS 27.4（26D5036g）。
3. 第三条命令编译独立的验收版，生成离线素材，用独立偏好设置在两个进程中检查导航、选区、授权恢复和导出。代码中只包含测试写入助手。运行需要 macOS 27.4（26D5036g）、图形会话和窗口截图权限。日志位于 `work/qa/latest.txt`，窗口截图位于 `work/qa/shots/`。若项目已有指定的本地验收素材，会优先复用这些素材。源码包不附个人贴纸、授权书签、备份或密钥。

工具栏与设置使用系统控件。图标源文件位于 `Resources/AppIcon.icon`，使用 Xcode 的 `actool` 编译。`./script/icon-previews.sh` 可以在 `work/mac/icon-previews` 生成六种外观和小尺寸预览。

可通过 `./script/source-archive.sh` 重新生成源码包。手工专项测试不在常规流程内，涉及实际来源或外部大图的测试需要单独准备样本。

参考 Apple 的[文件访问说明](https://developer.apple.com/documentation/security/accessing-files-from-the-macos-app-sandbox)、[从集合视图拖出文件](https://developer.apple.com/documentation/appkit/supporting-collection-view-drag-and-drop-through-file-promises)、[Liquid Glass](https://developer.apple.com/documentation/technologyoverviews/adopting-liquid-glass) 和 [MSSticker 的文件要求](https://developer.apple.com/documentation/messages/mssticker/init%28contentsoffileurl%3Alocalizeddescription%3A%29)。公开的 Messages 扩展接口与本机个人库的兼容性需要分别验证。
