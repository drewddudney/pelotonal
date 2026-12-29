import Foundation

/// Which of the app's own pictures stands for a bike ride. The pictures are drawn for this app; a class or a game never
/// gets the maker's. `own` is a game's picture that a household's own build brings along (`HouseholdSeed`).
public enum RideScene: String, CaseIterable, Sendable {
    case ride, coast, forest, mountain, city, night, studio, room, race, own

    public init(title: String, mode: String) {
        // Whole words, so "Velocity" is no city and "Compass" no mountain.
        let words = Set(title.lowercased().split { !$0.isLetter }.map(String.init))
        func has(_ names: String...) -> Bool {
            names.contains { words.contains($0) || words.contains($0 + "s") || words.contains($0 + "es") }
        }
        // As on the bike (`HistoryScreen.scene`): a class, a show and a game by what they are, a ride on a road by its name.
        switch mode {
        case "class", "well": self = .studio
        case "watch": self = .room
        case "game": self = HouseholdSeed.current?.picturedGame.map { has($0) } == true ? .own : .race
        default:
            // The bike's own two rides by night name only the place.
            if has("night", "neon", "evening") || ["Tokyo Station to Shinjuku", "New York, Upper West Side"].contains(where: title.hasSuffix) { self = .night }
            else if has("mountain", "alp", "alpine", "pass", "passo", "dolomite", "summit", "peak", "canyon") || mode == "scenic" && has("climb", "hill") { self = .mountain }
            else if has("forest", "redwood", "park", "wood", "woodland", "trail", "gravel", "jungle") { self = .forest }
            else if has("city", "cities", "town", "downtown", "street", "paris", "amsterdam", "london", "rome", "tokyo", "york") { self = .city }
            else if mode == "scenic" || has("coast", "coastal", "ocean", "beach", "island") { self = .coast }
            else { self = .ride }
        }
    }
}

extension HouseholdRide {
    public var scene: RideScene { RideScene(title: title, mode: mode) }
}
