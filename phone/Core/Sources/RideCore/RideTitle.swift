import Foundation

/// A ride's name as the bike shows it (`Ui.cleanTitle` there). A class is saved under the name of its video, "45 Min -
/// Hill Ride w/ Weights [LIVE CLASS] - STRONGER | 5.29": without tags, date and theme "45 Min Hill Ride with Weights".
public enum RideTitle {
    /// The two names the bike gives a ride itself. It saves them, and rides are compared by them, in small letters.
    private static let own = ["Free ride": "Free Ride", "Scenic ride": "Scenic Ride"]

    public static func shown(_ saved: String) -> String {
        if let own = own[saved] { return own }
        guard saved.contains(where: { "[|-/".contains($0) }) || saved.contains("  ") || saved.localizedCaseInsensitiveContains("weights with")
        else {
            let name = saved.trimmingCharacters(in: .whitespacesAndNewlines)
            return name.isEmpty ? saved : name
        }
        var name = saved
        func change(_ pattern: String, to words: String) {
            name = name.replacingOccurrences(of: pattern, with: words, options: [.regularExpression, .caseInsensitive])
        }
        change(#"\s*\|\s*\d{1,2}\.\d{1,2}\s*$"#, to: "")
        change(#"\s*\[[^\]]*\]\s*"#, to: " ")
        change(#"\s+-\s+-\s+"#, to: " - ")
        change(#"\s+-\s*$"#, to: "")
        change(#"\s{2,}"#, to: " ")
        name = name.trimmingCharacters(in: .whitespaces)
        if name.isEmpty { return saved }
        let tidy = name
        if let dash = name.range(of: " - ", options: .backwards), dash.lowerBound > name.startIndex {
            // In capitals at the end it is the ride's theme, unless only its length stands before it.
            let theme = name[dash.upperBound...].trimmingCharacters(in: .whitespaces), before = String(name[..<dash.lowerBound])
            let length = before.range(of: #"^\s*\d+\s*min(ute)?s?\s*$"#, options: [.regularExpression, .caseInsensitive]) != nil
            if theme.count > 2, theme == theme.uppercased(), theme.range(of: "[A-Z]", options: .regularExpression) != nil, !length { name = before }
        }
        change(#"\s+-\s+"#, to: " ")
        change(#"\bw/\s*"#, to: "with ")
        change(#"\s{2,}"#, to: " ")
        name = name.trimmingCharacters(in: .whitespaces)
        change(#"^(.*\bwith weights\b.*?)\s+with weights!?$"#, to: "$1")
        return name.isEmpty ? tidy : name
    }
}

extension HouseholdRide {
    /// What pages, widgets and Screen Time call it. `title` stays what the bike saved: rides are compared by it.
    public var shownTitle: String { RideTitle.shown(title) }
}
