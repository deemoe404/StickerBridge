import Foundation

// The standalone helper shares the enclosing app's translations. Command-line
// recovery and test tools can still run without any resources installed.
private let stringsBundle: Bundle = {
  let executable = URL(fileURLWithPath: CommandLine.arguments[0])
  if executable.deletingLastPathComponent().lastPathComponent == "Helpers" {
    let app = executable.deletingLastPathComponent().deletingLastPathComponent()
      .deletingLastPathComponent()
    guard app.pathExtension == "app", let bundle = Bundle(url: app) else { return .main }
    if let language = ProcessInfo.processInfo.environment["STICKERBRIDGE_LANGUAGE"],
      ["en", "zh-Hans", "zh-Hant"].contains(language),
      let path = bundle.url(forResource: language, withExtension: "lproj"),
      let localized = Bundle(url: path)
    {
      return localized
    }
    return bundle
  }
  return .main
}()

func L(_ text: String.LocalizationValue) -> String {
  String(localized: text, bundle: stringsBundle)
}

extension String {
  // Scanner identifiers are persisted as part of Destination. Translate only
  // the presentation, never a user's folder name or a stored navigation key.
  var categoryTitle: String {
    switch self {
    case "我的收藏": L("我的收藏")
    case "商城表情": L("商城表情")
    case "系统表情": L("系统表情")
    case "收到的表情": L("收到的表情")
    case "其他缓存": L("其他缓存")
    case "本地文件": L("本地文件")
    case "贴纸包": L("贴纸包")
    case "微信导出": L("微信导出")
    default: self
    }
  }
}
