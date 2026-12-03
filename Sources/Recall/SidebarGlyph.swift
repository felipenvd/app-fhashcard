import SwiftUI

enum SidebarGlyph: String {
    case today = "ph-sun-horizon"
    case library = "ph-books"
    case languages = "ph-translate"
    case programming = "ph-code"
    case cards = "ph-stack"

    static func deck(named name: String) -> SidebarGlyph {
        switch name {
        case "4000 Essential English Words", "Everyday English", "Inglês do dia a dia": return .languages
        case "Python e Backend": return .programming
        default: return .cards
        }
    }

    var image: Image {
        Image(rawValue, bundle: Self.assets).renderingMode(.template)
    }

    private static let assets: Bundle = {
        if let path = Bundle.main.url(forResource: "Recall_Recall", withExtension: "bundle"),
           let bundledAssets = Bundle(url: path) {
            return bundledAssets
        }
        return .module
    }()
}
