import CoreGraphics
import Foundation
import UniformTypeIdentifiers

@objc(STKSticker)
public class Sticker: NSObject {
  public enum StickerType: Int { case recent, userContent }
  public struct FetchRequest {
    public enum RepresentationSpecifier {
      case `where`(NSPredicate)
      case preferred, all, none
    }
  }
  @objc(STKStickerRepresentation)
  public class Representation: NSObject {
    public init(data: Data, uti: UTType, size: CGSize, role: String, isPreferred: Bool) {
      fatalError()
    }
  }
  public init(
    type: StickerType, representations: [Representation], name: String, metadata: Data?,
    externalURI: String?
  ) { fatalError() }
}
public class StickerStore {
  public enum PersistenceType {
    case customFile(URL)
    case inMemory
  }
  public init(persistence: PersistenceType) { fatalError() }
  public func count(type: Sticker.StickerType) throws -> Int { fatalError() }
  public func addSticker(_ sticker: Sticker) throws -> Sticker { fatalError() }
  public func sticker(
    identifier: UUID, representationSpecifier: Sticker.FetchRequest.RepresentationSpecifier
  ) throws -> Sticker? { fatalError() }
}
