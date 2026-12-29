import AppKit

/// Only the installed app's public artwork. No WeChat account is required.
struct WeChatEmoji {
  static var installed: URL? {
    let id = "com.tencent.xinWeChat"
    let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)
      ?? URL(fileURLWithPath: "/Applications/WeChat.app")
    guard Bundle(url: app)?.bundleIdentifier == id else { return nil }
    let resource = app.appendingPathComponent("Contents/Resources/emoji.rcc")
    return FileManager.default.isReadableFile(atPath: resource.path) ? resource : nil
  }

  // Qt RCC v3 uses big-endian offsets into three separate sections. Read only
  // uncompressed PNG leaves. Never use names from the archive as filesystem paths.
  static func images(in data: Data) -> [(name: String, png: Data)] {
    func number(_ i: Int, _ width: Int = 4) -> Int {
      data[i..<i + width].reduce(0) { $0 * 256 + Int($1) }
    }
    guard data.count >= 24, data.starts(with: "qres".utf8), number(4) == 3 else { return [] }
    let tree = number(8), payload = number(12), names = number(16)
    guard payload >= 24, payload < names, names < tree, tree <= data.count,
      (data.count - tree) % 22 == 0, (data.count - tree) / 22 <= 2048
    else { return [] }
    var entries = [(name: String, png: Data)]()
    var seen = Set<String>()
    var remaining = names - payload
    for node in stride(from: tree, to: data.count, by: 22) where number(node + 4, 2) == 0 {
      let n = names + number(node), p = payload + number(node + 10)
      guard n + 6 <= tree, p + 4 <= names else { continue }
      let end = n + 6 + 2 * number(n, 2), size = number(p)
      guard end <= tree, end - n <= 262, size <= remaining, p + 4 + size <= names,
        let filename = String(data: data[n + 6..<end], encoding: .utf16BigEndian),
        filename.hasSuffix(".png"), !filename.contains("/"),
        data[p + 4..<p + 4 + size].starts(with: [137, 80, 78, 71, 13, 10, 26, 10]),
        seen.insert(filename).inserted
      else { continue }
      remaining -= size
      entries.append((String(filename.dropLast(4)), data.subdata(in: p + 4..<p + 4 + size)))
    }
    return entries.sorted {
      let lhs = $0.name.hasPrefix("expression_"), rhs = $1.name.hasPrefix("expression_")
      return lhs != rhs ? lhs : $0.name.localizedStandardCompare($1.name) == .orderedAscending
    }
  }

  static func load(_ resource: URL, cache: URL = URL.cachesDirectory) throws -> [Asset] {
    let values = try resource.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
    guard values.isRegularFile == true, values.isSymbolicLink != true,
      let size = values.fileSize, size <= 32 * 1024 * 1024 else { return [] }
    let data = try Data(contentsOf: resource)
    let entries = images(in: data)
    guard !entries.isEmpty else { return [] }
    let version = sha(data).map { String(format: "%02x", $0) }.joined()
    let folder = cache.appendingPathComponent("local.stickerbridge.mac/WeChatEmoji/" + version)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    var assets = [Asset]()
    for (index, entry) in entries.enumerated() {
      try Task.checkCancellation()
      let file = folder.appendingPathComponent("\(index).png")
      if (try? Data(contentsOf: file)) != entry.png {
        try entry.png.write(to: file, options: .atomic)
      }
      let label = labels[entry.name]
      let title = label?.title ?? entry.name
      if let asset = Asset.read(file, .wechat, ScannerService.builtIn, title: title,
        keywords: entry.name + " " + (label?.keywords ?? ""), quality: .original)
      {
        assets.append(asset)
      }
    }
    return assets
  }
}

// These names are display and search metadata only. Unknown resources keep
// their original stem, so a WeChat update can introduce new images.
extension WeChatEmoji {
  private static let labels: [String: (title: String, keywords: String)] = {
    let locale = Bundle.main.preferredLocalizations.first
    return names.mapValues { cn, tw, en in
      (locale == "en" ? en : locale == "zh-Hant" ? tw : cn, "\(cn) \(tw) \(en)")
    }
  }()

  private static let names: [String: (String, String, String)] = [
    "expression_1": ("微笑", "微笑", "Smile"),
    "expression_2": ("撇嘴", "撇嘴", "Grimace"),
    "expression_3": ("色", "色", "Drool"),
    "expression_4": ("发呆", "發呆", "Scowl"),
    "expression_5": ("得意", "得意", "Cool"),
    "expression_6": ("流泪", "流淚", "Tears"),
    "expression_7": ("害羞", "害羞", "Shy"),
    "expression_8": ("闭嘴", "閉嘴", "Silent"),
    "expression_9": ("睡", "睡", "Sleep"),
    "expression_10": ("大哭", "大哭", "Sob"),
    "expression_11": ("尴尬", "尷尬", "Awkward"),
    "expression_12": ("发怒", "發怒", "Angry"),
    "expression_13": ("调皮", "調皮", "Tongue"),
    "expression_14": ("呲牙", "呲牙", "Grin"),
    "expression_15": ("惊讶", "驚訝", "Surprised"),
    "expression_16": ("难过", "難過", "Frown"),
    "expression_17": ("酷", "酷", "Sunglasses"),
    "expression_18": ("冷汗", "冷汗", "Flushed"),
    "expression_19": ("抓狂", "抓狂", "Scream"),
    "expression_20": ("吐", "吐", "Vomit"),
    "expression_21": ("偷笑", "偷笑", "Chuckle"),
    "expression_22": ("愉快", "愉快", "Joy"),
    "expression_23": ("白眼", "白眼", "EyeRoll"),
    "expression_24": ("傲慢", "傲慢", "Pout"),
    "expression_25": ("饥饿", "飢餓", "Hungry"),
    "expression_26": ("困", "困", "Drowsy"),
    "expression_27": ("惊恐", "驚恐", "Panic"),
    "expression_28": ("流汗", "流汗", "Sweat"),
    "expression_29": ("憨笑", "憨笑", "Laugh"),
    "expression_30": ("悠闲", "悠閒", "Relax"),
    "expression_31": ("奋斗", "奮鬥", "Fight"),
    "expression_32": ("咒骂", "咒罵", "Curse"),
    "expression_33": ("疑问", "疑問", "Question"),
    "expression_34": ("嘘", "噓", "Quiet"),
    "expression_35": ("晕", "暈", "Dizzy"),
    "expression_36": ("疯了", "瘋了", "Crazy"),
    "expression_37": ("衰", "衰", "Gloom"),
    "expression_38": ("骷髅", "骷髏", "Skull"),
    "expression_39": ("敲打", "敲打", "Hammer"),
    "expression_40": ("再见", "再見", "Goodbye"),
    "expression_41": ("擦汗", "擦汗", "WipeSweat"),
    "expression_42": ("抠鼻", "摳鼻", "NosePick"),
    "expression_43": ("鼓掌", "鼓掌", "Clap"),
    "expression_44": ("糗大了", "糗大了", "Oops"),
    "expression_45": ("坏笑", "壞笑", "Mischief"),
    "expression_46": ("左哼哼", "左哼哼", "LeftHuff"),
    "expression_47": ("右哼哼", "右哼哼", "RightHuff"),
    "expression_48": ("哈欠", "哈欠", "Yawn"),
    "expression_49": ("鄙视", "鄙視", "Disdain"),
    "expression_50": ("委屈", "委屈", "Slighted"),
    "expression_51": ("快哭了", "快哭了", "Whimper"),
    "expression_52": ("阴险", "陰險", "Sly"),
    "expression_53": ("亲亲", "親親", "Kiss"),
    "expression_54": ("吓", "嚇", "Scared"),
    "expression_55": ("可怜", "可憐", "PuppyEyes"),
    "expression_56": ("菜刀", "菜刀", "Cleaver"),
    "expression_57": ("西瓜", "西瓜", "Watermelon"),
    "expression_58": ("啤酒", "啤酒", "Beer"),
    "expression_59": ("篮球", "籃球", "Basketball"),
    "expression_60": ("乒乓", "乒乓", "PingPong"),
    "expression_61": ("咖啡", "咖啡", "Coffee"),
    "expression_62": ("饭", "飯", "Rice"),
    "expression_63": ("猪头", "豬頭", "Pig"),
    "expression_64": ("玫瑰", "玫瑰", "Rose"),
    "expression_65": ("凋谢", "凋謝", "Wilt"),
    "expression_66": ("嘴唇", "嘴唇", "Lips"),
    "expression_67": ("爱心", "愛心", "Heart"),
    "expression_68": ("心碎", "心碎", "Heartbreak"),
    "expression_69": ("蛋糕", "蛋糕", "Cake"),
    "expression_70": ("闪电", "閃電", "Lightning"),
    "expression_71": ("炸弹", "炸彈", "Bomb"),
    "expression_72": ("刀", "刀", "Knife"),
    "expression_73": ("足球", "足球", "Football"),
    "expression_74": ("瓢虫", "瓢蟲", "Ladybug"),
    "expression_75": ("便便", "便便", "Poop"),
    "expression_76": ("月亮", "月亮", "Moon"),
    "expression_77": ("太阳", "太陽", "Sun"),
    "expression_78": ("礼物", "禮物", "Gift"),
    "expression_79": ("拥抱", "擁抱", "Hug"),
    "expression_80": ("强", "強", "ThumbsUp"),
    "expression_81": ("弱", "弱", "ThumbsDown"),
    "expression_82": ("握手", "握手", "Handshake"),
    "expression_83": ("胜利", "勝利", "Victory"),
    "expression_84": ("抱拳", "抱拳", "Salute"),
    "expression_85": ("勾引", "勾引", "Beckon"),
    "expression_86": ("拳头", "拳頭", "Fist"),
    "expression_87": ("差劲", "差勁", "Pinky"),
    "expression_88": ("爱你", "愛你", "LoveYou"),
    "expression_89": ("不要", "不要", "No"),
    "expression_90": ("OK", "OK", "OK"),
    "expression_91": ("爱情", "愛情", "Love"),
    "expression_92": ("飞吻", "飛吻", "FlyingKiss"),
    "expression_93": ("跳跳", "跳跳", "Jump"),
    "expression_94": ("发抖", "發抖", "Shake"),
    "expression_95": ("怄火", "慪火", "Rage"),
    "expression_96": ("转圈", "轉圈", "Spin"),
    "expression_97": ("磕头", "磕頭", "Bow"),
    "expression_98": ("回头", "回頭", "Turn"),
    "expression_99": ("跳绳", "跳繩", "Skip"),
    "expression_100": ("投降", "投降", "Surrender"),
    "expression_101": ("激动", "激動", "Excited"),
    "expression_102": ("乱舞", "亂舞", "Dance"),
    "expression_103": ("献吻", "獻吻", "BlowKiss"),
    "expression_104": ("左太极", "左太極", "TaiChiLeft"),
    "expression_105": ("右太极", "右太極", "TaiChiRight"),
    "2_02": ("奸笑", "奸笑", "Smirk"),
    "2_04": ("嘿哈", "嘿哈", "Hey"),
    "2_05": ("捂脸", "捂臉", "Facepalm"),
    "2_06": ("机智", "機智", "Smart"),
    "2_07": ("茶", "茶", "Tea"),
    "2_09": ("红包", "紅包", "RedPacket"),
    "2_10": ("蜡烛", "蠟燭", "Candle"),
    "2_11": ("耶", "耶", "Peace"),
    "2_12": ("皱眉", "皺眉", "Concerned"),
    "2_14": ("小黄鸡", "小黃雞", "Chick"),
    "2_15": ("福", "福", "Blessing"),
    "2_16": ("发", "發", "Mahjong"),
    "2_17": ("小狗", "小狗", "Puppy"),
    "smiley_17b": ("囧", "囧", "Embarrassed"),
    "smiley_39b": ("再见挥手", "再見揮手", "Wave"),
    "smiley_83b": ("抱拳致意", "抱拳致意", "Respect"),
    "Addoil": ("加油", "加油", "AddOil"),
    "Boring": ("翻白眼", "翻白眼", "Boring"),
    "Broken": ("裂开", "裂開", "Broken"),
    "Cold": ("Emm", "Emm", "Cold"),
    "Duh": ("无语", "無語", "Duh"),
    "Firecracker": ("爆竹", "爆竹", "Firecracker"),
    "Fireworks": ("烟花", "煙花", "Fireworks"),
    "Flushed": ("脸红", "臉紅", "Blush"),
    "Gift": ("礼物盒", "禮物盒", "Present"),
    "Happy": ("笑脸", "笑臉", "Happy"),
    "Hurt": ("苦涩", "苦澀", "Hurt"),
    "KeepFighting": ("加油加油", "加油加油", "KeepFighting"),
    "Let Down": ("失望", "失望", "LetDown"),
    "LetMeSee": ("让我看看", "讓我看看", "LetMeSee"),
    "Lol": ("破涕为笑", "破涕為笑", "LOL"),
    "NoProb": ("好的", "好的", "NoProblem"),
    "Party": ("庆祝", "慶祝", "Party"),
    "Shocked!": ("天啊", "天啊", "Shocked"),
    "Sick": ("生病", "生病", "Sick"),
    "Sigh": ("叹气", "嘆氣", "Sigh"),
    "Slap": ("打脸", "打臉", "Slap"),
    "Social": ("社会社会", "社會社會", "Social"),
    "Sweat": ("汗", "汗", "ColdSweat"),
    "Terror": ("恐惧", "恐懼", "Terror"),
    "Watermelon": ("吃瓜", "吃瓜", "Melon"),
    "Worship": ("合十", "合十", "Pray"),
    "Wow!": ("哇", "哇", "Wow"),
    "Yellowdog": ("旺柴", "旺柴", "Doge"),
    "666": ("666", "666", "Awesome"),
  ]
}
