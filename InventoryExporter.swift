import Foundation
import UIKit

enum InventoryExporter {
    static func makeJSON(_ assets: [InventoryAsset]) throws -> URL {
        let data = try JSONEncoder.pretty.encode(assets)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("AssetEye-inventory-\(Int(Date().timeIntervalSince1970)).json")
        try data.write(to: url)
        return url
    }
}

private extension JSONEncoder {
    static var pretty: JSONEncoder {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return e
    }
}
