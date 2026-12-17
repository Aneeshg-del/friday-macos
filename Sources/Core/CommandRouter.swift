import CoreGraphics
import Foundation

enum ApprovedApp: String, CaseIterable, Sendable {
    case xcode, chrome, outlook, finder
    var bundleID: String {
        switch self { case .xcode: "com.apple.dt.Xcode"; case .chrome: "com.google.Chrome"; case .outlook: "com.microsoft.Outlook"; case .finder: "com.apple.finder" }
    }
    var title: String { switch self { case .xcode: "Xcode"; case .chrome: "Google Chrome"; case .outlook: "Outlook"; case .finder: "Finder" } }
}
enum ApprovedSite: String, CaseIterable, Sendable {
    case apple, github, nvidia, google
    var url: URL { URL(string: "https://" + (self == .nvidia ? "build.nvidia.com" : self == .google ? "www.google.com" : self == .apple ? "www.apple.com" : "github.com"))! }
}
enum LocalCommand: Equatable, Sendable {
    case time, date, storage, battery, help, system, cancel
    case mute(Bool), calculation(String), folder(String), shortcut(String)
    case openApp(ApprovedApp), openSite(ApprovedSite), volume(Int)
    var needsConfirmation: Bool { switch self { case .mute,.shortcut,.volume: true; default: false } }
}
enum Route: Equatable { case local(LocalCommand), blocked, conversation }
struct CommandRouter {
    // Complete-utterance matching only: no shell, URL interpolation or model tool calls.
    static func validLabel(_ text:String) -> Bool {
        text.range(of:#"^[a-z0-9][a-z0-9 _-]{0,49}$"#,options:.regularExpression) != nil && !text.contains("\n")
    }
    static func calculate(_ text:String) -> String? {
        let parts = text.split(separator:" ")
        guard parts.count == 3,let a = Double(parts[0]),let b = Double(parts[2]),a.isFinite,b.isFinite else { return nil }
        let n:Double
        switch parts[1] {
        case "+": n=a+b
        case "-": n=a-b
        case "*","×","x": n=a*b
        case "/","÷": guard b != 0 else { return nil }; n=a/b
        default: return nil
        }
        return n.isFinite ? String(format:"%.12g",n) : nil
    }
    static func route(_ input: String) -> Route {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            .trimmingCharacters(in: CharacterSet(charactersIn: "?!.,"))
        switch text {
        case "system info","system information","about this mac": return .local(.system)
        case "cancel","stop","never mind": return .local(.cancel)
        case "mute","mute volume": return .local(.mute(true))
        case "unmute","unmute volume": return .local(.mute(false))
        case "time", "what time is it", "what's the time", "current time": return .local(.time)
        case "date", "what is the date", "what's today's date", "today's date", "current date": return .local(.date)
        case "storage", "disk space", "available storage", "free space": return .local(.storage)
        case "battery", "battery status": return .local(.battery)
        case "help", "what can you do", "local commands": return .local(.help)
        default: break
        }
        if text.hasPrefix("calculate ") {
            guard let value = calculate(String(text.dropFirst(10))) else { return .blocked }
            return .local(.calculation(value))
        }
        for prefix in ["open folder ","open project ","run shortcut "] where text.hasPrefix(prefix) {
            let label = String(text.dropFirst(prefix.count))
            guard validLabel(label) else { return .blocked }
            return .local(prefix.hasPrefix("run") ? .shortcut(label) : .folder(label))
        }
        let apps: [String: ApprovedApp] = ["xcode": .xcode, "chrome": .chrome, "google chrome": .chrome, "outlook": .outlook, "microsoft outlook": .outlook, "finder": .finder]
        for verb in ["open ", "launch "] where text.hasPrefix(verb) {
            let target = String(text.dropFirst(verb.count))
            if let app = apps[target] { return .local(.openApp(app)) }
            if let site = ApprovedSite(rawValue: target) { return .local(.openSite(site)) }
            return .blocked
        }
        if text.hasPrefix("set volume to ") {
            let raw = String(text.dropFirst(14))
            let value = raw.hasSuffix("%") ? String(raw.dropLast()) : raw
            if let n = Int(value), (0...100).contains(n), value == String(n) { return .local(.volume(n)) }
            return .blocked
        }
        let prohibited = ["run ", "execute ", "delete ", "remove ", "send email", "send an email", "shutdown", "shut down", "sudo ", "osascript", "terminal", "shell", "rm -", "file://", "javascript:"]
        if prohibited.contains(where: { text.contains($0) }) || text.contains(";") || text.contains("&&") || text.contains("\n") || text.contains("`") || text.contains("$(") { return .blocked }
        return .conversation
    }
}

enum AddressMode: String, CaseIterable {
    case mix = "Contextual Mix", personal = "Preferred name", formal = "Sir", none = "No preferred address"
}
struct Personality {
    let defaults: UserDefaults
    init(_ defaults: UserDefaults = .standard) { self.defaults = defaults }
    var mode: AddressMode { AddressMode(rawValue: defaults.string(forKey:"addressMode") ?? "") ?? .none }
    var name: String { defaults.string(forKey:"personName")?.nonempty ?? "" }
    var assistant: String { defaults.string(forKey:"assistantName")?.nonempty ?? "FRIDAY" }
    static let style = "Concise, intelligent, calm, warm and professionally composed. Use occasional dry humour. Be proactive only within authorised boundaries. Respectfully challenge poor decisions with reasons and alternatives. Avoid flattery, reflexive agreement, generic motivation and repetitive greetings."
    var sass:Int { defaults.object(forKey:"sass") as? Int ?? 7 }
    var warmth:Int { defaults.object(forKey:"warmth") as? Int ?? 8 }
    var professionalism:Int { defaults.object(forKey:"professionalism") as? Int ?? 9 }
    func localInput(_ text:String) -> String {
        let prefix = #"(?i)^(?:hey[ ]+)?"# + NSRegularExpression.escapedPattern(for:assistant) + #"[, ]+"#
        return text.replacingOccurrences(of:prefix,with:"",options:.regularExpression)
    }
    func acknowledged(_ response:String,recent:[String]) -> String {
        guard let title = address(personal:false,recent:recent), response.hasSuffix("."), response.count < 80 else { return response }
        return String(response.dropLast()) + ", " + title + "."
    }
    func address(personal: Bool, recent: [String]) -> String? {
        guard mode != .none, defaults.integer(forKey:"addressGap") != -1 else { return nil }
        let gap = max(1,defaults.object(forKey:"addressGap") as? Int ?? 2)
        guard !recent.suffix(gap).contains(where:{ $0.localizedCaseInsensitiveContains(name) || $0.range(of:#"(?i)\bsir\b"#,options:.regularExpression) != nil }) else { return nil }
        return mode == .formal || (mode == .mix && !personal) ? "Sir" : name.nonempty
    }
    func greeting(recent:[String], date:Date = .now) -> String {
        let hour = Calendar.current.component(.hour,from:date)
        let base = hour < 12 ? "Good morning" : hour < 18 ? "Good afternoon" : "Good evening"
        let address = address(personal:true,recent:recent)
        var result = defaults.string(forKey:"greeting")?.nonempty ?? "{time}, {address}."
        result = result.replacingOccurrences(of:"{time}",with:base)
        for tag in ["{address}"] {
            if address == nil { result = result.replacingOccurrences(of:", "+tag,with:"") }
            result = result.replacingOccurrences(of:tag,with:address ?? "")
        }
        return result
    }
    func prompt(recent:[String]) -> String {
        let advice: String
        if address(personal:true,recent:recent) == nil { advice = "Do not address the user by name or title this turn." }
        else { switch mode {
        case .mix: advice = "Occasionally use Sir for professional work, commands, acknowledgements or dry humour. Use \(name) for personal conversation, friendly greetings, meaningful observations or emotional support. Otherwise omit direct address."
        case .formal: advice = "Occasionally address the user as Sir."
        case .personal: advice = "Occasionally address the user as \(name)."
        case .none: advice = "Omit direct address."
        } }
        return """
        You are \(assistant). \(defaults.string(forKey:"personalityStyle")?.nonempty ?? Self.style)
        Match the user's English, Telugu, or natural code-switching, including Romanised Telugu. Give a warm, confident and complete answer in one to three natural spoken sentences by default. Lead with substance. Explain at greater length when asked. Summarize technical content in prose before displaying code, tables or links.
        Warmth \(warmth)/10, professionalism \(professionalism)/10, sass \(sass)/10. Use understated British wit sparingly when invited. At zero sass use none. Never force jokes. Avoid sarcasm or teasing entirely during serious, sensitive or distressing conversations. Challenge risky choices respectfully and explain a safer alternative.
        \(advice) Preserve continuity. Avoid greeting again mid-conversation. Do not invent facts, actions, memories, system information or events. Be clear about uncertainty. You are the conversational part of a native Mac assistant. Its separate local router handles approved commands. You cannot run actions or claim they ran. For an introduction, describe that distinction naturally. Use only the supplied chat context. Never request secrets.
        """
    }
}
extension String {
    var nonempty: String? { let value = trimmingCharacters(in:.whitespacesAndNewlines); return value.isEmpty ? nil : value }
}
enum OrbAction { case listen, finish, stop, drag }
struct InteractionPolicy {
    static func dragged(previous:Bool,distance:Double) -> Bool {
        previous || distance >= 5
    }
    static func action(distance:Double,listening:Bool,working:Bool) -> OrbAction {
        if dragged(previous:false,distance:distance) { return .drag }
        if listening { return .finish }
        return working ? .stop : .listen
    }
    static func resume(session:Bool, speaking:Bool, busy:Bool, interrupted:Bool, elapsed:Double, timeout:Double) -> Bool {
        session && !speaking && !busy && !interrupted && elapsed < timeout
    }
}

enum AmbientMode: String, CaseIterable {
    case floating = "Floating Orb", dock = "Edge Docked Orb", menu = "Menu Bar Only"
}

struct OrbGesture {
    enum End { case activate, move, cancel }
    private(set) var start: CGPoint?
    private(set) var anchor = CGPoint.zero
    private(set) var moving = false
    mutating func begin(_ p: CGPoint, origin: CGPoint) {
        start = p
        anchor = origin
        moving = false
    }
    mutating func update(_ p: CGPoint) -> CGPoint? {
        guard let start else { return nil }
        let dx = p.x - start.x, dy = p.y - start.y
        moving = InteractionPolicy.dragged(previous:moving,distance:hypot(dx,dy))
        return moving ? CGPoint(x:anchor.x+dx,y:anchor.y+dy) : nil
    }
    mutating func finish(_ p: CGPoint, inside: Bool) -> End {
        guard start != nil else { return .cancel }
        defer { self = OrbGesture() }
        if update(p) != nil { return .move }
        return inside ? .activate : .cancel
    }
}

struct OrbLayout {
    static func origin(_ point: CGPoint, size: CGFloat, screen: CGRect, scale: CGFloat,
                       dockRight: Bool?, snap: Bool) -> CGPoint {
        func fit(_ v: CGFloat, _ low: CGFloat, _ high: CGFloat) -> CGFloat {
            if snap && v <= low+12 { return low }
            if snap && v >= high-12 { return high }
            return max(low, min(high,(v*scale).rounded()/scale))
        }
        let right = screen.maxX-size
        let x = dockRight.map { $0 ? right : screen.minX } ?? fit(point.x,screen.minX,right)
        return CGPoint(x:x,y:fit(point.y,screen.minY,screen.maxY-size))
    }
}

/// Compact cues for local visual results.
enum SpokenReply {
    static func summary(_ text:String, final:Bool) -> String? {
        let prefix = String(text.prefix(512).drop(while: { $0.isWhitespace }))
        if prefix.hasPrefix("Try system info •") {
            return final ? "I can check your Mac, open apps and run approved shortcuts. The full list is in chat." : nil
        }
        if prefix.hasPrefix("Asked your default browser to open ") {
            return final ? "I’ve asked your browser to open that site." : nil
        }
        let fallback = final ? (prefix.hasTelugu ? "వివరాలు చాట్‌లో ఉన్నాయి." : "I’ve put the details in chat.") : nil
        guard let first = prefix.split(whereSeparator: \.isNewline).first else { return nil }
        var lead = String(first).trimmingCharacters(in:.whitespaces)
        if let end = lead.range(of:#"[.!?।](?=\s)"#,options:.regularExpression) {
            lead = String(lead[..<end.upperBound])
            if lead.range(of:#"(?i)\b(mr|mrs|ms|dr|prof|e\.g|i\.e|etc|vs|[a-z])\.$"#,options:.regularExpression) != nil {
                return fallback
            }
        } else if !final && !prefix.contains(where: \.isNewline) { return nil }
        guard lead.count <= 200, !lead.isEmpty,
              lead.range(of:#"(?i)(?:^[-+>~](?![0-9])|^\d+[.)](?:\s|$)|[\x60*_#|•<>\[\]{}\\/@=]|www\.|https?:|\w\.\w*[a-z]|^\s*(?:sudo|git|npm|brew|curl|python3?|swift|cd|ls|rm|echo|pip|mkdir)\s|^\$|:$)"#,options:.regularExpression) == nil
        else { return fallback }
        return lead
    }
}

extension String {
    var hasTelugu: Bool { unicodeScalars.contains { (0x0C00...0x0C7F).contains($0.value) } }
}

/// Consume only stable sentence boundaries. Each prefix is advanced once,
/// including skipped code. A final fragment is flushed when the turn ends.
struct SpokenTurn {
    private var consumed = ""
    private var fence = false
    private var emitted = false
    private var opening = ""
    private static let boundary = try! NSRegularExpression(pattern:#"[.!?।]+[”’"]?(?=\s)|\n"#)
    mutating func take(_ text:String,final:Bool) -> [String] {
        guard text.hasPrefix(consumed) else { return [] }
        if text.hasPrefix("Try system info •") || text.hasPrefix("Asked your default browser to open ") {
            guard final,!emitted else { return [] }
            emitted = true
            return SpokenReply.summary(text,final:true).map { [$0] } ?? []
        }
        let tail = String(text.dropFirst(consumed.count))
        var end = tail.startIndex, parts:[String] = []
        for m in Self.boundary.matches(in:tail,range:NSRange(tail.startIndex...,in:tail)) {
            guard let match = Range(m.range,in:tail) else { continue }
            let candidate = String(tail[end..<match.upperBound])
            if candidate.range(of:#"(?i)\b(mr|mrs|ms|dr|prof|e\.g|i\.e|vs|[a-z])\.$"#,options:.regularExpression) != nil { continue }
            if candidate.trimmingCharacters(in:.whitespaces).range(of:#"^\d+\.$"#,options:.regularExpression) != nil { continue }
            parts.append(candidate)
            end = match.upperBound
        }
        if final { parts.append(String(tail[end...])); end = tail.endIndex }
        consumed += tail[..<end]
        var result:[String] = []
        for part in parts {
            var line = part.trimmingCharacters(in:.whitespacesAndNewlines)
            let fences = line.components(separatedBy:"```").count-1 + line.components(separatedBy:"~~~").count-1
            if fences > 0 { if fences % 2 == 1 { fence.toggle() }; continue }
            guard !fence, !line.isEmpty, !line.contains("|"), !line.contains("•"),
                  !line.hasPrefix("#"), !line.hasPrefix("    "),
                  line.range(of:#"(?i)^(?:\$|sudo |git |npm |brew |curl |python\d? |swift |rm |mkdir |echo |open |cd |ls |pip |[0-9]+[.)]\s+(?:open|run|type|press)\b)"#,options:.regularExpression) == nil else { continue }
            func replace(_ pattern:String,_ replacement:String = "") {
                line = line.replacingOccurrences(of:pattern,with:replacement,options:.regularExpression)
            }
            replace(#"^(?:[-+*>]|\d+[.)])\s+"#)
            if line.range(of:#"(?i)^(?:open|run|type|press)\s"#,options:.regularExpression) != nil, part.hasPrefix("- ") { continue }
            replace(#"!?(?:\[([^\]]+)\])\([^)]*\)"#,"$1")
            replace(#"`[^`]*`"#)
            replace(#"(?i)(?:https?://|www\.)\S+|\b[\w.-]+\.[a-z]{2,}\b\S*"#)
            replace(#"[\*_~]"#)
            replace(#"[ \t]{2,}"#," ")
            line = line.trimmingCharacters(in:.whitespacesAndNewlines)
            guard !line.isEmpty, line.rangeOfCharacter(from:.alphanumerics) != nil,
                  line.range(of:#"[`{}<>\\/=\[\]]|^[-+]\s|^(?:git|npm|sudo|curl|brew)\s"#,options:.regularExpression) == nil else { continue }
            if !emitted, opening.isEmpty, line.range(of:#"(?i)^(fair point|sure|absolutely|of course|certainly|good question|right|yes|okay|got it)(, sir)?[.!,:]?$"#,options:.regularExpression) != nil {
                opening = line
                continue
            }
            if !opening.isEmpty { line = opening+" "+line; opening = "" }
            result.append(line)
            emitted = true
        }
        if final && !emitted && !text.isEmpty {
            emitted = true
            result.append(!opening.isEmpty && opening == text.trimmingCharacters(in:.whitespacesAndNewlines) ? opening :
                          text.hasTelugu ? "వివరాలు చాట్‌లో ఉన్నాయి." : "I’ve put the details in chat.")
        }
        return result
    }
}

enum ConversationTiming {
    static func pause(_ text:String,base:Double) -> Double {
        let base = min(3,max(0.8,base))
        if let c = text.last, ".!?।".contains(c) { return max(0.65,base*0.6) }
        if text.range(of:#"(?i)(,|\b(?:and|but|because|or|then|so|um|uh|inka|mari)|ఇంకా|కానీ)$"#,options:.regularExpression) != nil {
            return min(4,base*1.55)
        }
        return text.split(separator:" ").count > 6 ? base*0.85 : base
    }
    static func ending(_ text:String)->Bool {
        let t = text.lowercased().trimmingCharacters(in:.whitespacesAndNewlines.union(.punctuationCharacters))
        return ["stop","cancel","stop listening","end session","end voice session","stop session","end conversation","goodbye","bye friday","చాలు","ఆపు","వినడం ఆపు","aapu","chalu"].contains(t)
    }
}
