# 构建与测试

[返回首页](../README.md) · [系统兼容性和备份](guide.md#系统兼容性和备份)

使用 Apple Silicon Mac 和完整 Xcode。部署目标统一读取 `Resources/Info.plist` 的 `LSMinimumSystemVersion`。首次构建从 [Sparkle 官方发布页](https://github.com/sparkle-project/Sparkle/releases/tag/2.11.1) 下载固定版本到 `work/sparkle`，核对 SHA-256 和框架签名。常规构建不需要更新签名私钥。

```sh
./script/build_and_run.sh --build-only
./script/test.sh
./script/build_and_run.sh --gallery
```

1. 第一条命令生成 `outputs/Stickie 1.4.0/Stickie.app` 和 `Stickie-1.4.0-arm64.zip`。正式运行可直接打开 App。`./script/build_and_run.sh --verify` 会构建、启动正式应用并检查进程。构建脚本不会强制关闭正在使用的同一版本。
2. 第二条命令验证图像识别、导出字节、动画、批次、重复项、权限错误、备份提取和独立库回读。完整框架测试需本机能加载 Stickers 并通过独立库自检。
3. 第三条命令编译独立的验收版，生成离线素材，用独立偏好设置在两个进程中检查导航、选区、授权恢复和导出。代码中只包含测试写入助手。运行需要兼容的 Stickers 框架、图形会话和窗口截图权限。另运行 `./script/gallery.sh zh-Hant` 和 `./script/gallery.sh en` 可复用独立验收版检查繁体中文和英文。日志位于 `work/qa/latest.txt`，窗口截图位于 `work/qa/shots/`。若项目已有指定的本地验收素材，会优先复用这些素材。源码包不附个人贴纸、授权书签、备份或密钥。

工具栏与设置使用系统控件。图标源文件位于 `Resources/AppIcon.icon`，使用 Xcode 的 `actool` 编译。`./script/icon-previews.sh` 可以在 `work/mac/icon-previews` 生成六种外观和小尺寸预览。

可通过 `./script/source-archive.sh` 重新生成源码包。手工专项测试不在常规流程内，涉及实际来源或外部大图的测试需要单独准备样本。

参考 Apple 的[文件访问说明](https://developer.apple.com/documentation/security/accessing-files-from-the-macos-app-sandbox)、[从集合视图拖出文件](https://developer.apple.com/documentation/appkit/supporting-collection-view-drag-and-drop-through-file-promises)、[Liquid Glass](https://developer.apple.com/documentation/technologyoverviews/adopting-liquid-glass) 和 [MSSticker 的文件要求](https://developer.apple.com/documentation/messages/mssticker/init%28contentsoffileurl%3Alocalizeddescription%3A%29)。公开的 Messages 扩展接口与本机个人库的兼容性需要分别验证。

## macOS 26 验证

本次使用完整 Xcode 的 actool 编译图标，Swift 和 Clang 使用 Command Line Tools 中的 macOS 26.1 SDK。若本机安装了该工具链，可按下面的方式复现。直接运行原命令则使用当前选中的 Xcode。

```sh
export STICKERBRIDGE_SWIFT_DEVELOPER_DIR=/Library/Developer/CommandLineTools
./script/test.sh
./script/build_and_run.sh --build-only
./script/build_and_run.sh --gallery
./script/gallery.sh en
```

助手链接 SDK 自带的 Stickers.tbd，并在构建机核对实际符号。主程序只在独立进程使用 Stickers。首次显示窗口时运行 `--probe`，用新建的临时库、静态 PNG 和两帧 GIF 检查保存、回读和加密备份恢复。无有效回执时禁用添加。每批正式请求还会在助手内重做自检、重新确认目录并对用户库的快照试写。助手兼容性不能通过版本号或 SDK 链接单独判定。

验收记录来自 macOS 27.4（26D5036g），包含 SDK 26.1 编译、独立库测试与两个语言的 GUI 测试。仍需 26 实机验证启动、自检、授权和系统「信息」面板。不要在自动化中向个人库添加贴纸。

## 本地化

使用 `L("…")` 包装面向用户的 `String.LocalizationValue`，在 `Resources/{zh-Hans,zh-Hant,en}.lproj` 中维护 Localizable 和 InfoPlist 两组 strings。主程序将当前语言传给写入助手。分类持久化键沿用 1.2.0 的值。发布构建通过编译器导出的 stringsdata 核对三种语言、显示名、键集合和格式参数。

## 名称与兼容性

应用包固定为 `Stickie.app`。未本地化的 `CFBundleDisplayName`、`CFBundleName` 和可执行文件名均为 `Stickie`，开发语言为英文。简体中文显示「贴贴」，繁体中文显示「貼貼」。旧版原位更新可能沿用旧文件名，参见[升级说明](guide.md#从贴纸桥升级)。仓库仍为 deemoe404/StickerBridge。保留 local.stickerbridge.mac、Sparkle 公钥和清单地址，以及 Application Support/StickerBridge 目录和原备份格式。不要把这些兼容性标识随显示名批量替换。

## GitHub Releases 更新

1. 递增 `CFBundleShortVersionString` 和整数 `CFBundleVersion` 后构建。Sparkle 以构建号判断新旧。已交付的试用包也需要更高的构建号才能收到更新。
2. 运行 `/usr/bin/python3 script/test_update.py`。它在 127.0.0.1 上使用临时应用标识和一次性密钥，模拟从旧名贴纸桥（构建号 9）升级到 Stickie（构建号 10），验证真实 Sparkle 下载、验签、退出安装及替换后签名，不使用发布私钥。
3. 在拥有贴贴签名密钥的 Mac 上运行 `./script/prepare_update.sh`。它会解压并验证归档、核对公钥与包标识、生成并复核签名清单与 ZIP，输出到同一版本目录。签名账户为 `local.stickerbridge.mac`，私钥在登录钥匙串中。妥善保管该密钥，丢失后现有临时签名安装无法直接信任新密钥。不要把私钥放进代码或 Release。参考 [Sparkle 签名说明](https://sparkle-project.org/documentation/)。
4. 获准发布时，将 **同一批** `Stickie-<版本>-arm64.zip`、`appcast.xml`、`SHA256SUMS.txt` 作为 `v<版本>` 的 Release 资产，让该版本成为最新正式版。脚本不会上传。重新压缩、改名或修改清单后必须重新准备并核验。已发布的旧版本不必改动。
5. 发布后从 `https://github.com/deemoe404/StickerBridge/releases/latest/download/appcast.xml` 回读，核对其签名、版本、最低系统和 ZIP 的下载地址及哈希，再用旧构建验证更新。草稿、预发布和本地测试无法替代这一步。
