import Foundation

/// Packaged food by barcode, from Open Food Facts. This file only builds the request and reads the answer. Nothing is
/// requested until the person allows it, and only the barcode number is sent.
public enum FoodSourceError: Error, Equatable, Sendable { case notApproved, badQuery, unreadable, notFound }

public enum FoodSources {
    public static let attribution = "© Open Food Facts contributors, available under the Open Database License (ODbL)."
    static let userAgent = "Avenure/1.0 (iOS and macOS app)"

    /// Open Food Facts product by barcode (EAN-13, EAN-8, UPC-A/E): digits only, 8 to 14 of them.
    public static func offProduct(_ barcode: String, allowed: Bool) throws(FoodSourceError) -> URLRequest {
        guard allowed else { throw .notApproved }
        guard (8...14).contains(barcode.count), barcode.allSatisfy(\.isASCII), barcode.allSatisfy(\.isNumber) else { throw .badQuery }
        var c = URLComponents(string: "https://world.openfoodfacts.org/api/v2/product/\(barcode).json")!
        c.queryItems = [URLQueryItem(name: "fields", value: "code,product_name,brands,nutriments,serving_quantity,serving_size")]
        var r = URLRequest(url: c.url!, timeoutInterval: 10)
        r.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        return r
    }

    public static func parseOFFProduct(_ data: Data) throws(FoodSourceError) -> Food {
        struct P: Decodable {
            var code: String?; var product_name: String?; var brands: String?
            var nutriments: [String: Flexible]?; var serving_quantity: Flexible?
        }
        struct R: Decodable { var status: Int?; var product: P? }
        guard let r = try? JSONDecoder().decode(R.self, from: data) else { throw .unreadable }
        guard r.status == 1, let p = r.product, let n = p.nutriments else { throw .notFound }
        var a = NutrientAmounts()
        let map: [(Nutrient, String, Double)] = [(.energy, "energy-kcal_100g", 1), (.protein, "proteins_100g", 1),
                                                 (.carbohydrate, "carbohydrates_100g", 1), (.fat, "fat_100g", 1),
                                                 (.sugar, "sugars_100g", 1), (.fibre, "fiber_100g", 1),
                                                 (.sodium, "sodium_100g", 1000)]   // OFF reports sodium in g
        for (nutrient, key, factor) in map {
            if let v = n[key]?.value, v.isFinite, v >= 0 { a[nutrient] = v * factor }
        }
        guard a[.energy] != nil else { throw .notFound }   // no energy per 100 g: ask the user to scan the label
        var portions: [Portion] = []
        if let s = p.serving_quantity?.value, s > 0, s <= FoodValidator.maxGramsPerItem { portions.append(Portion(name: "serving", grams: s)) }
        let name = [p.brands?.split(separator: ",").first.map(String.init), p.product_name].compactMap { $0?.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }.joined(separator: " – ")
        let code = p.code ?? ""
        let food = Food(id: "off:\(code)", name: String((name.isEmpty ? "Product \(code)" : name).prefix(80)), per100g: a,
                        portions: portions, source: .database(name: "Open Food Facts", id: code), barcode: code)
        do { try FoodValidator.check(food) } catch { throw .unreadable }
        return food
    }
}

/// Open Food Facts sends numbers either as numbers or as strings.
struct Flexible: Decodable {
    let value: Double?
    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let d = try? c.decode(Double.self) { value = d }
        else if let s = try? c.decode(String.self) { value = Double(s.replacingOccurrences(of: ",", with: ".")) }
        else { value = nil }
    }
}
