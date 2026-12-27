/// Quand prévenir que la batterie est faible : une fois à 20 % (le seuil de macOS pour les accessoires), une fois à
/// 10 %, puis plus rien avant une recharge.
public struct LowBatteryWatch: Sendable {
    public static let levels = [10, 20]
    /// Plus bas seuil déjà signalé.
    private var warned: Int?

    public init() {}

    /// Vrai s'il faut prévenir maintenant. À appeler à chaque relevé, même quand l'alerte est désactivée.
    public mutating func shouldWarn(_ battery: Battery) -> Bool {
        // Marge de 5 points : la mesure peut remonter un peu toute seule.
        if battery.level > 25 || battery.charging == .charging || battery.charging == .charged { warned = nil }
        guard battery.charging == .no, let level = Self.levels.first(where: { battery.level <= $0 }), level < warned ?? .max else { return false }
        warned = level
        return true
    }
}
