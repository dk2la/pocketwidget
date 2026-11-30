import Foundation

/// One content line of an iCalendar object (RFC 5545 §3.1): name,
/// parameters, and the value as written (still escaped for TEXT values).
struct ICalProperty: Equatable, Sendable {
    var name: String
    /// Upper-cased names; values without their quotes.
    var parameters: [String: String]
    var value: String

    init(name: String, parameters: [String: String] = [:], value: String) {
        self.name = name.uppercased()
        self.parameters = parameters
        self.value = value
    }

    /// A TEXT property, escaped for writing.
    init(name: String, parameters: [String: String] = [:], text: String) {
        self.init(name: name, parameters: parameters, value: ICalendar.escape(text))
    }

    /// The value read as TEXT: `\n`, `\,`, `\;` and `\\` undone.
    var text: String { ICalendar.unescape(value) }

    /// The value read as DATE or DATE-TIME: `VALUE=DATE` (or eight digits)
    /// is that day's midnight in `zone`; a trailing `Z` is UTC; a `TZID`
    /// the system knows is that zone; anything else is floating, read in
    /// `zone`.
    func dateValue(floatingIn zone: TimeZone) -> ICalDateValue? {
        let raw = value.trimmingCharacters(in: .whitespaces)
        if parameters["VALUE"]?.uppercased() == "DATE" || raw.count == 8 {
            guard let date = ICalendar.parse(raw, format: "yyyyMMdd", in: zone) else { return nil }
            return ICalDateValue(date: date, isDate: true)
        }
        if raw.hasSuffix("Z") {
            let utc = TimeZone(identifier: "UTC")!
            return ICalendar.parse(String(raw.dropLast()), format: "yyyyMMdd'T'HHmmss", in: utc)
                .map { ICalDateValue(date: $0, isDate: false) }
        }
        let named = parameters["TZID"].flatMap { TimeZone(identifier: $0.trimmingCharacters(in: CharacterSet(charactersIn: "/"))) }
        return ICalendar.parse(raw, format: "yyyyMMdd'T'HHmmss", in: named ?? zone)
            .map { ICalDateValue(date: $0, isDate: false) }
    }
}

struct ICalDateValue: Equatable, Sendable {
    let date: Date
    /// A whole day (`VALUE=DATE`), not a moment.
    let isDate: Bool
}

/// A `BEGIN:…`/`END:…` block with its properties and nested blocks.
struct ICalComponent: Equatable, Sendable {
    var name: String
    var properties: [ICalProperty] = []
    var components: [ICalComponent] = []

    func first(_ name: String) -> ICalProperty? {
        properties.first { $0.name == name }
    }

    func all(_ name: String) -> [ICalProperty] {
        properties.filter { $0.name == name }
    }

    /// Replaces every `name` property with `property`, or drops them when
    /// it is nil. A new property goes at the end.
    mutating func set(_ name: String, _ property: ICalProperty?) {
        if let index = properties.firstIndex(where: { $0.name == name }) {
            properties.removeAll { $0.name == name }
            if let property { properties.insert(property, at: min(index, properties.count)) }
        } else if let property {
            properties.append(property)
        }
    }
}

/// Reads and writes the parts of iCalendar the calendar clients need. It is
/// deliberately small: no recurrence rule evaluation, no VTIMEZONE
/// interpretation (zones come from `TZID` names the system knows).
enum ICalendar {
    /// Every top-level component in `text`, usually one `VCALENDAR`.
    static func parse(_ text: String) -> [ICalComponent] {
        var stack: [ICalComponent] = []
        var roots: [ICalComponent] = []
        for line in unfolded(text) {
            guard let property = property(from: line) else { continue }
            switch property.name {
            case "BEGIN":
                stack.append(ICalComponent(name: property.value.uppercased()))
            case "END":
                guard let done = stack.popLast() else { continue }
                if stack.isEmpty {
                    roots.append(done)
                } else {
                    stack[stack.count - 1].components.append(done)
                }
            default:
                if !stack.isEmpty { stack[stack.count - 1].properties.append(property) }
            }
        }
        return roots
    }

    /// The component as CRLF content lines, folded at 75 octets.
    static func serialize(_ component: ICalComponent) -> String {
        var lines = ["BEGIN:\(component.name)"]
        for property in component.properties {
            var line = property.name
            for (name, value) in property.parameters.sorted(by: { $0.key < $1.key }) {
                let needsQuotes = value.contains { ":;,".contains($0) }
                line += ";\(name)=" + (needsQuotes ? "\"\(value)\"" : value)
            }
            lines.append(line + ":" + property.value)
        }
        var text = lines.map(folded).joined()
        for child in component.components {
            text += serialize(child)
        }
        return text + "END:\(component.name)\r\n"
    }

    static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: ";", with: "\\;")
            .replacingOccurrences(of: ",", with: "\\,")
            .replacingOccurrences(of: "\r\n", with: "\\n")
            .replacingOccurrences(of: "\n", with: "\\n")
    }

    static func unescape(_ value: String) -> String {
        var result = ""
        var escaping = false
        for character in value {
            if escaping {
                result.append(character == "n" || character == "N" ? "\n" : character)
                escaping = false
            } else if character == "\\" {
                escaping = true
            } else {
                result.append(character)
            }
        }
        return result
    }

    /// A positive DURATION (`P1W`, `P2D`, `PT1H30M`, `P1DT2H`) as days,
    /// hours, minutes and seconds; nil when it is not one.
    static func duration(_ text: String) -> DateComponents? {
        var rest = Substring(text.uppercased())
        if rest.first == "+" { rest = rest.dropFirst() }
        guard rest.first == "P" else { return nil }
        rest = rest.dropFirst()
        var days = 0, hours = 0, minutes = 0, seconds = 0
        var number = ""
        var inTime = false
        var sawUnit = false
        for character in rest {
            if character.isNumber {
                number.append(character)
                continue
            }
            if character == "T" {
                inTime = true
                continue
            }
            guard let amount = Int(number) else { return nil }
            number = ""
            sawUnit = true
            switch (character, inTime) {
            case ("W", false): days += amount * 7
            case ("D", false): days += amount
            case ("H", true): hours += amount
            case ("M", true): minutes += amount
            case ("S", true): seconds += amount
            default: return nil
            }
        }
        guard sawUnit, number.isEmpty else { return nil }
        return DateComponents(day: days, hour: hours, minute: minutes, second: seconds)
    }

    /// `date` in `format` (`yyyyMMdd` or `yyyyMMdd'T'HHmmss`) in `zone`.
    static func format(_ date: Date, _ format: String, in zone: TimeZone) -> String {
        formatter(format, zone).string(from: date)
    }

    static func parse(_ text: String, format: String, in zone: TimeZone) -> Date? {
        formatter(format, zone).date(from: text)
    }

    /// `date` as a UTC DATE-TIME value (`20261201T060000Z`).
    static func utcStamp(_ date: Date) -> String {
        format(date, "yyyyMMdd'T'HHmmss", in: TimeZone(identifier: "UTC")!) + "Z"
    }

    // MARK: - Lines

    private static func unfolded(_ text: String) -> [String] {
        var lines: [String] = []
        for raw in text.replacingOccurrences(of: "\r\n", with: "\n").split(separator: "\n", omittingEmptySubsequences: false) {
            if let first = raw.first, first == " " || first == "\t", !lines.isEmpty {
                lines[lines.count - 1] += raw.dropFirst()
            } else if !raw.isEmpty {
                lines.append(String(raw))
            }
        }
        return lines
    }

    /// `NAME;P1=a;P2="b:c":value`. Colons and semicolons inside quotes
    /// belong to the parameter.
    private static func property(from line: String) -> ICalProperty? {
        var parts: [String] = []
        var current = ""
        var quoted = false
        var valueStart: String.Index?
        for index in line.indices {
            let character = line[index]
            if character == "\"" {
                quoted.toggle()
            } else if !quoted, character == ";" {
                parts.append(current)
                current = ""
                continue
            } else if !quoted, character == ":" {
                parts.append(current)
                valueStart = line.index(after: index)
                break
            }
            if character != "\"" { current.append(character) }
        }
        guard let valueStart, let name = parts.first, !name.isEmpty else { return nil }
        var parameters: [String: String] = [:]
        for part in parts.dropFirst() {
            guard let equals = part.firstIndex(of: "=") else { continue }
            parameters[part[..<equals].uppercased()] = String(part[part.index(after: equals)...])
        }
        return ICalProperty(name: name, parameters: parameters, value: String(line[valueStart...]))
    }

    private static func folded(_ line: String) -> String {
        var result = ""
        var lineLength = 0
        for character in line {
            let size = String(character).utf8.count
            if lineLength + size > 75 {
                result += "\r\n "
                lineLength = 1
            }
            result.append(character)
            lineLength += size
        }
        return result + "\r\n"
    }

    private static func formatter(_ format: String, _ zone: TimeZone) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = zone
        formatter.dateFormat = format
        return formatter
    }
}
