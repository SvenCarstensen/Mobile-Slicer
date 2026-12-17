import Foundation

enum AppLanguage: String {
    case english = "en"
    case german = "de"
    case french = "fr"
    case spanish = "es"

    init(code: String?) {
        self = code.flatMap(AppLanguage.init(rawValue:)) ?? .english
    }

    func text(_ key: String) -> String {
        let languageBundle = resourceBundle
        let english = Self.english.resourceBundle?.localizedString(forKey: key, value: nil, table: nil)
        return languageBundle?.localizedString(forKey: key, value: english, table: nil) ?? english ?? key
    }

    private var resourceBundle: Bundle? {
        guard let url = Bundle.main.url(forResource: rawValue, withExtension: "lproj") else { return nil }
        return Bundle(url: url)
    }
}
