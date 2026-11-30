import Foundation

/// A namespaced XML element name, as WebDAV compares them.
struct DAVName: Hashable, Sendable {
    let namespace: String
    let name: String

    static func dav(_ name: String) -> DAVName { DAVName(namespace: "DAV:", name: name) }
    static func caldav(_ name: String) -> DAVName { DAVName(namespace: "urn:ietf:params:xml:ns:caldav", name: name) }
    static func apple(_ name: String) -> DAVName { DAVName(namespace: "http://apple.com/ns/ical/", name: name) }
}

/// One property found in a `200` propstat of a multistatus response.
struct DAVProperty: Equatable, Sendable {
    /// Its text content, trimmed (CDATA included).
    var text = ""
    /// `<D:href>` values inside it, in order.
    var hrefs: [String] = []
    /// Names of every element nested in it (`resourcetype`, privileges).
    var children: Set<DAVName> = []
    /// `name` attributes of nested `<C:comp>` elements.
    var componentNames: [String] = []
}

/// One `<D:response>` of a multistatus body.
struct DAVResponse: Equatable, Sendable {
    var href: String
    var properties: [DAVName: DAVProperty] = [:]

    subscript(_ name: DAVName) -> DAVProperty? { properties[name] }
}

/// Request bodies and the multistatus reader for CalDAV (RFC 4918, 4791).
enum CalDAVXML {
    static let principalQuery = propfind("<D:current-user-principal/>")
    static let homeSetQuery = propfind("<C:calendar-home-set/>")
    static let calendarsQuery = propfind("""
    <D:displayname/><D:resourcetype/><D:current-user-privilege-set/>\
    <C:supported-calendar-component-set/><A:calendar-color/>
    """)

    /// A calendar-query for VEVENTs overlapping `range`, asking the server
    /// to expand recurring ones into occurrences.
    static func eventsQuery(in range: DateInterval) -> String {
        let start = ICalendar.utcStamp(range.start)
        let end = ICalendar.utcStamp(range.end)
        return """
        <?xml version="1.0" encoding="utf-8"?>
        <C:calendar-query xmlns:D="DAV:" xmlns:C="urn:ietf:params:xml:ns:caldav">
        <D:prop><D:getetag/><C:calendar-data><C:expand start="\(start)" end="\(end)"/></C:calendar-data></D:prop>
        <C:filter><C:comp-filter name="VCALENDAR"><C:comp-filter name="VEVENT">\
        <C:time-range start="\(start)" end="\(end)"/>\
        </C:comp-filter></C:comp-filter></C:filter>
        </C:calendar-query>
        """
    }

    /// The responses of a multistatus body, nil when it is not one.
    static func responses(in data: Data) -> [DAVResponse]? {
        let reader = MultistatusReader()
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = true
        parser.delegate = reader
        guard parser.parse(), reader.sawMultistatus else { return nil }
        return reader.responses
    }

    private static func propfind(_ properties: String) -> String {
        """
        <?xml version="1.0" encoding="utf-8"?>
        <D:propfind xmlns:D="DAV:" xmlns:C="urn:ietf:params:xml:ns:caldav" xmlns:A="http://apple.com/ns/ical/">
        <D:prop>\(properties)</D:prop>
        </D:propfind>
        """
    }
}

/// Collects responses; properties count only from propstats whose status is
/// 200.
private final class MultistatusReader: NSObject, XMLParserDelegate {
    private(set) var responses: [DAVResponse] = []
    private(set) var sawMultistatus = false

    private var stack: [DAVName] = []
    private var response: DAVResponse?
    private var propstat: [DAVName: DAVProperty] = [:]
    private var propstatStatus = ""
    private var currentProperty: DAVName?
    private var text = ""

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        let name = DAVName(namespace: namespaceURI ?? "", name: elementName)
        let parent = stack.last
        stack.append(name)
        text = ""
        switch name {
        case .dav("multistatus"):
            sawMultistatus = true
        case .dav("response"):
            response = DAVResponse(href: "")
        case .dav("propstat"):
            propstat = [:]
            propstatStatus = ""
        default:
            if parent == .dav("prop"), currentProperty == nil {
                currentProperty = name
                propstat[name] = DAVProperty()
            } else if let currentProperty {
                propstat[currentProperty]?.children.insert(name)
                if name == .caldav("comp"), let comp = attributeDict["name"] {
                    propstat[currentProperty]?.componentNames.append(comp.uppercased())
                }
            }
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        text += string
    }

    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
        text += (String(bytes: CDATABlock, encoding: .utf8) ?? "")
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        let name = stack.popLast()
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        switch name {
        case .dav("href"):
            if let currentProperty {
                propstat[currentProperty]?.hrefs.append(value)
            } else if stack.last == .dav("response") {
                response?.href = value
            }
        case .dav("status") where currentProperty == nil:
            propstatStatus = value
        case .dav("propstat"):
            if propstatStatus.split(separator: " ").dropFirst().first == "200" {
                response?.properties.merge(propstat) { $1 }
            }
        case .dav("response"):
            if let response { responses.append(response) }
            response = nil
        case let ended where ended == currentProperty:
            if let currentProperty, propstat[currentProperty]?.children.isEmpty == true {
                propstat[currentProperty]?.text = value
            }
            currentProperty = nil
        default:
            break
        }
        text = ""
    }
}
