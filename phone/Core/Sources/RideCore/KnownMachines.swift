import Foundation

extension MyGym {
    /// A gym whose server doesn't keep its machines, as far as the phone knows it by itself: the two it hears from. Each has
    /// a line about its last use ("Alex lifted today"); nil leaves out one the phone has never heard from. There are no
    /// drawings then, only the marks, and nothing to add or change.
    public static func known(tonal: String?, bike: String?) -> MyGym {
        let both = [(Kind(key: "tonal", name: "Tonal", mark: "lift", glow: "#FFC83D", connect: ["backend"]), tonal),
                    (Kind(key: "peloton-bike", name: "Peloton Bike+", mark: "ride", glow: "#50A5FF", connect: ["code"]), bike)]
        return MyGym(machines: both.compactMap { kind, line in
            line.map { Machine(id: kind.key, kind: kind.key, name: kind.name, state: .other, line: $0) }
        }, kinds: both.map(\.0))
    }

    /// "Alex lifted today", in the words the server has for it ("yesterday", "on Tuesday", "on Dec 3").
    public static func lastUse(_ name: String, _ did: String, at date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0
        var style = Date.FormatStyle(locale: Locale(identifier: "en_US"), calendar: calendar, timeZone: calendar.timeZone)
        style = days < 7 ? style.weekday(.wide) : days > 300 ? style.month(.abbreviated).day().year() : style.month(.abbreviated).day()
        return "\(name) \(did) " + (days < 1 ? "today" : days == 1 ? "yesterday" : "on " + date.formatted(style))
    }

    private init(machines: [Machine], kinds: [Kind]) {
        version = 1
        canChange = false
        people = []
        palette = []
        self.machines = machines
        self.kinds = kinds
        gym = []
    }
}

extension MyGym.Kind {
    /// The Apple Watch stands beside the gym's machines, but the server doesn't know it. So its drawing is here, in the same
    /// hand as the server's: a box of 200 by 150, those grays, that floor.
    public static let watch: MyGym.Kind = {
        let light = "#5A5A64", body = "#3B3B43", dark = "#26262B", shine = "#8B8B95"
        func part(_ d: String, _ fill: String) -> MyGym.Stroke { .init(d: d, w: 1.1, q: 1, fill: fill) }
        func flat(_ d: String, _ fill: String) -> MyGym.Stroke { .init(d: d, w: 0, fill: fill) }
        return MyGym.Kind(key: "apple-watch", name: "Apple Watch", mark: "watch", glow: "#FE8498", connect: [], art: [
            .init(d: "M22 138H178", w: 1, q: 1),
            part("M79 42C79 28 82 18 83.4 8.6C83.8 5.6 85.6 4 88.6 4H111.4C114.4 4 116.2 5.6 116.6 8.6C118 18 121 28 121 42Z", dark),
            flat("M81.6 38C81.8 27 84.4 18 85.8 9.2L87.4 9.4C86.2 18.4 83.6 27.4 83.2 38Z", shine),
            part("M79 100C79 114 82 124 83.4 133.4C83.8 136.4 85.6 138 88.6 138H111.4C114.4 138 116.2 136.4 116.6 133.4C118 124 121 114 121 100Z", dark),
            flat("M81.6 104C81.8 115 84.4 124 85.8 132.8L87.4 132.6C86.2 123.6 83.6 114.6 83.2 104Z", shine),
            // The crown and the button, the case, its glass and what is on it.
            part(box(130.6, 50, 6.4, 14, 2.6), light), part(box(130.6, 74, 3.6, 17, 1.6), light),
            part(box(67, 32, 66, 78, 18), body), flat(box(69.4, 50, 1.6, 42, 0.8), shine),
            flat(box(72, 37, 56, 68, 13.4), "#0B0B0D"), flat(box(75.6, 40.6, 48.8, 60.8, 10), "#8A3A50"),
            .init(d: "M79.6 72H88.4L92.4 63.4L98.6 84.6L104.4 58L108.8 72H120.4", w: 2.6),
            flat(box(92, 47, 16, 2.4, 1.2), "#FFFFFF"), flat(box(95, 92.4, 10, 2.2, 1.1), "#F3B8C6"),
        ])
    }()

    /// A rectangle with round corners as path data.
    private static func box(_ x: Double, _ y: Double, _ width: Double, _ height: Double, _ r: Double) -> String {
        let right = x + width, low = y + height, turn = "A\(r) \(r) 0 0 1"
        return "M\(x + r) \(y)H\(right - r)\(turn) \(right) \(y + r)V\(low - r)\(turn) \(right - r) \(low)H\(x + r)\(turn) \(x) \(low - r)V\(y + r)\(turn) \(x + r) \(y)Z"
    }

    fileprivate init(key: String, name: String, mark: String, glow: String, connect: [String], art: [MyGym.Stroke] = []) {
        self.key = key
        self.name = name
        self.mark = mark
        self.glow = glow
        self.connect = connect
        self.art = art
        steps = []
    }
}
