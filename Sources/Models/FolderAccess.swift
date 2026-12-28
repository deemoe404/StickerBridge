import Foundation

/// The selected app is known to the UI. Never infer installation or login status
/// from a failed directory read. Cocoa errors frequently wrap a POSIX error.
enum FolderFailure: Equatable {
  case permission, missing, other

  static func classify(_ error: Error) -> Self {
    var next: NSError? = error as NSError
    var missing = false
    for _ in 0..<8 {
      guard let e = next else { break }
      switch e.domain {
      case NSCocoaErrorDomain:
        if e.code == CocoaError.fileReadNoPermission.rawValue { return .permission }
        if [CocoaError.fileNoSuchFile.rawValue, CocoaError.fileReadNoSuchFile.rawValue].contains(
          e.code)
        {
          missing = true
        }
      case NSPOSIXErrorDomain:
        if [Int(EACCES), Int(EPERM)].contains(e.code) { return .permission }
        if [Int(ENOENT), Int(ENOTDIR)].contains(e.code) { missing = true }
      default: break
      }
      next = e.userInfo[NSUnderlyingErrorKey] as? NSError
    }
    return missing ? .missing : .other
  }

  func message(_ source: Source, error: Error) -> String {
    switch self {
    case .permission:
      if source.folder != nil {
        return
          L("macOS 拒绝了读取请求。请用系统选择器重新选取\(source.grantFolderName)文件夹。若仍受限，可在「隐私与安全性 → 文件与文件夹」中查看贴纸桥的权限。")
      }
      return L("macOS 拒绝了读取请求。请重新选择要读取的图片或文件夹。")
    case .missing: return L("原来的位置已不存在或暂时不可用。请重新选取\(source.grantFolderName)文件夹。")
    case .other:
      if let problem = error as? BridgeError { return problem.message }
      return L("读取 \(source.title) 时遇到问题。\(error.localizedDescription)")
    }
  }
}

extension Source {
  // Construct a path hint only. No stat, directory listing or direct read of
  // another app's protected data before the Open panel returns a selection.
  func isBroadFolder(_ folder: URL) -> Bool {
    let root = folder.standardizedFileURL.path
    let home = FileManager.default.homeDirectoryForCurrentUser.path
    return root == "/" || root == home
      || [
        "Library", "Library/Containers", "Library/Group Containers", "Library/Application Support",
        "Documents", "Desktop", "Downloads", "Pictures",
      ].contains { root == home + "/" + $0 }
  }
  var initialDirectoryPath: String? {
    switch self {
    case .qq: "Library/Containers/com.tencent.qq/Data/Library/Application Support/QQ"
    case .wechat: "Library/Containers/com.tencent.xinWeChat/Data/Documents/xwechat_files"
    case .whatsapp: "Library/Group Containers/group.net.whatsapp.WhatsApp.shared/stickers"
    case .telegram, .files: nil
    }
  }
  var grantFolderName: String {
    switch self {
    case .qq: L(" QQ 或 Emoji ")
    case .wechat: L(" xwechat_files 或表情图片")
    case .whatsapp, .telegram: L(" stickers ")
    case .files: L("图片或")
    }
  }
  var selectionInstructions: String {
    switch self {
    case .qq: L("如果当前文件夹是 QQ，直接点「允许读取」。也可只选一个账号下的 nt_data/Emoji。授权有效时会自动记住。")
    case .wechat: L("选择 xwechat_files 或已导出的表情图片文件夹。仅处理系统可识别的图片。")
    case .whatsapp: L("选择 WhatsApp 的 stickers 文件夹。仅查找本地 WebP 贴纸。")
    case .telegram: L("请选择 Telegram Desktop 导出目录里的 stickers 文件夹。")
    case .files: L("选择图片或文件夹。")
    }
  }
}
