import Foundation

public enum TemperatureUnits: String, Codable, Sendable, Equatable, CaseIterable {
    case f = "F", c = "C"
}
public enum ApprovalTimeoutAction: String, Codable, Sendable, Equatable, CaseIterable {
    case `fallthrough`, deny
}
public enum UIMode: String, Codable, Sendable, Equatable, CaseIterable {
    case window, network, both
}

public struct SettingsCity: Codable, Sendable, Equatable {
    public var label: String; public var lat: Double; public var lon: Double
    public init(label: String, lat: Double, lon: Double) { self.label = label; self.lat = lat; self.lon = lon }

    /// The weather city when none is saved. The UI's city list carries the same entry.
    public static let newYork = SettingsCity(label: "New York", lat: 40.7128, lon: -74.006)
}
public struct PinnedServer: Codable, Sendable, Equatable {
    public var key: String; public var label: String; public var port: Int
    public var cwd: String?; public var startCommand: String?; public var logPath: String?
    public init(key: String, label: String, port: Int, cwd: String? = nil, startCommand: String? = nil, logPath: String? = nil) {
        self.key = key; self.label = label; self.port = port; self.cwd = cwd; self.startCommand = startCommand; self.logPath = logPath
    }
}
public struct SettingsFocus: Codable, Sendable, Equatable {
    public var onShortcut: String?; public var offShortcut: String?
    public init(onShortcut: String? = nil, offShortcut: String? = nil) { self.onShortcut = onShortcut; self.offShortcut = offShortcut }
}
public struct SettingsDisplay: Codable, Sendable, Equatable {
    public var target: String?; public var windowsTarget: String?
    public init(target: String? = nil, windowsTarget: String? = nil) { self.target = target; self.windowsTarget = windowsTarget }
}
public struct PromptTemplate: Codable, Sendable, Equatable {
    public var id: String; public var label: String; public var text: String
    public init(id: String, label: String, text: String) { self.id = id; self.label = label; self.text = text }
}
public struct SettingsCountdown: Codable, Sendable, Equatable {
    public var label: String; public var date: String   // ISO-8601 date
    public init(label: String, date: String) { self.label = label; self.date = date }
}
public struct SettingsUI: Codable, Sendable, Equatable {
    public var mode: UIMode
    public init(mode: UIMode = .window) { self.mode = mode }
}
public struct LanTLS: Codable, Sendable, Equatable {
    public var certPath: String; public var keyPath: String
    public init(certPath: String, keyPath: String) { self.certPath = certPath; self.keyPath = keyPath }
}
public struct SettingsLan: Codable, Sendable, Equatable {
    public var port: Int
    public var hostnames: [String]
    public var tls: LanTLS?
    /// Actions a paired `control` device may NOT call. Editable on the Mac only.
    public var blockedActions: [String]
    public init(port: Int = 47822, hostnames: [String] = [], tls: LanTLS? = nil, blockedActions: [String] = []) {
        self.port = port; self.hostnames = hostnames; self.tls = tls; self.blockedActions = blockedActions
    }
}

/// `settings` slice data and the on-disk settings file (index 3.7), `version: 1`.
///
/// `scanRoots`, `repoOpener` and `lan` are hidden from LAN clients (index 3.8), so decoding is
/// lenient for exactly those keys: missing values fall back to `defaults`.
public struct SettingsSlice: Codable, Sendable, Equatable {
    public var version: Int
    public var approvalTimeoutSec: Int
    public var onApprovalTimeout: ApprovalTimeoutAction
    public var units: TemperatureUnits
    public var city: SettingsCity?
    public var scanRoots: [String]
    public var repoOpener: [String]
    public var pinnedServers: [PinnedServer]
    public var focus: SettingsFocus
    public var dock: [String]
    public var display: SettingsDisplay
    public var hotkey: String
    public var promptTemplates: [PromptTemplate]
    public var countdown: SettingsCountdown?
    public var hideDockIcon: Bool
    public var launchAtLogin: Bool
    public var notifications: Bool
    public var ui: SettingsUI
    public var lan: SettingsLan

    public init(
        version: Int = 1, approvalTimeoutSec: Int = 50, onApprovalTimeout: ApprovalTimeoutAction = .fallthrough,
        units: TemperatureUnits = .f, city: SettingsCity? = nil, scanRoots: [String] = ["~/Dev"],
        repoOpener: [String] = ["code", "{path}"], pinnedServers: [PinnedServer] = [], focus: SettingsFocus = .init(),
        dock: [String] = [], display: SettingsDisplay = .init(), hotkey: String = "alt+space",
        promptTemplates: [PromptTemplate] = [], countdown: SettingsCountdown? = nil, hideDockIcon: Bool = false,
        launchAtLogin: Bool = false, notifications: Bool = false, ui: SettingsUI = .init(), lan: SettingsLan = .init()
    ) {
        self.version = version; self.approvalTimeoutSec = approvalTimeoutSec; self.onApprovalTimeout = onApprovalTimeout
        self.units = units; self.city = city; self.scanRoots = scanRoots; self.repoOpener = repoOpener
        self.pinnedServers = pinnedServers; self.focus = focus; self.dock = dock; self.display = display
        self.hotkey = hotkey; self.promptTemplates = promptTemplates; self.countdown = countdown
        self.hideDockIcon = hideDockIcon; self.launchAtLogin = launchAtLogin; self.notifications = notifications
        self.ui = ui; self.lan = lan
    }

    /// Defaults of index 3.7 (what `Hub.settings()` returns until B7 loads the file).
    public static let defaults = SettingsSlice()

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = SettingsSlice.defaults
        version = try c.decode(Int.self, forKey: .version)
        approvalTimeoutSec = try c.decode(Int.self, forKey: .approvalTimeoutSec)
        onApprovalTimeout = try c.decode(ApprovalTimeoutAction.self, forKey: .onApprovalTimeout)
        units = try c.decode(TemperatureUnits.self, forKey: .units)
        city = try c.decodeIfPresent(SettingsCity.self, forKey: .city)
        scanRoots = try c.decodeIfPresent([String].self, forKey: .scanRoots) ?? d.scanRoots
        repoOpener = try c.decodeIfPresent([String].self, forKey: .repoOpener) ?? d.repoOpener
        pinnedServers = try c.decode([PinnedServer].self, forKey: .pinnedServers)
        focus = try c.decode(SettingsFocus.self, forKey: .focus)
        dock = try c.decode([String].self, forKey: .dock)
        display = try c.decode(SettingsDisplay.self, forKey: .display)
        hotkey = try c.decode(String.self, forKey: .hotkey)
        promptTemplates = try c.decode([PromptTemplate].self, forKey: .promptTemplates)
        countdown = try c.decodeIfPresent(SettingsCountdown.self, forKey: .countdown)
        hideDockIcon = try c.decode(Bool.self, forKey: .hideDockIcon)
        launchAtLogin = try c.decode(Bool.self, forKey: .launchAtLogin)
        notifications = try c.decode(Bool.self, forKey: .notifications)
        ui = try c.decode(SettingsUI.self, forKey: .ui)
        lan = try c.decodeIfPresent(SettingsLan.self, forKey: .lan) ?? d.lan
    }
}

/// `settings.set` request: the full settings value. Unlike the slice, `scanRoots`, `repoOpener` and
/// `lan` are REQUIRED, so a LAN-redacted view echoed back can never wipe `lan.blockedActions`.
/// Decoding throws `keyNotFound` when any of the three is absent (B7 maps that to `badRequest`).
public struct SettingsSetParams: Codable, Sendable, Equatable {
    public var settings: SettingsSlice
    public init(_ settings: SettingsSlice) { self.settings = settings }

    private enum RequiredKeys: String, CodingKey { case scanRoots, repoOpener, lan }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: RequiredKeys.self)
        for key in [RequiredKeys.scanRoots, .repoOpener, .lan] where !c.contains(key) {
            throw DecodingError.keyNotFound(key, .init(codingPath: decoder.codingPath, debugDescription: "settings.set requires \(key.stringValue)"))
        }
        settings = try SettingsSlice(from: decoder)
    }
    public func encode(to encoder: Encoder) throws { try settings.encode(to: encoder) }
}
