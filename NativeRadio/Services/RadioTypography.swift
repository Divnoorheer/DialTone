import CoreText
import SwiftUI

enum RadioTypography {
    static let pricedownFontName = "PricedownBl-Regular"

    static func register() {
        guard let fontURL = Bundle.main.url(forResource: "pricedown bl", withExtension: "ttf") else { return }
        CTFontManagerRegisterFontsForURL(fontURL as CFURL, .process, nil)
    }

    static func pricedown(size: CGFloat) -> Font {
        .custom(pricedownFontName, size: size)
    }
}
