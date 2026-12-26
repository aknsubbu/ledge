import Foundation

// Slice data shapes (index 3.2). Field names and optionality mirror contracts/schema/slices/*.json.
// SettingsSlice lives in Settings.swift, LayoutSlice below.

public enum PressureLevel: String, Codable, Sendable, Equatable, CaseIterable {
    case normal
    case warn
    case critical
}

public enum ServerState: String, Codable, Sendable, Equatable, CaseIterable {
    case up
    case down
}

public enum ServerSource: String, Codable, Sendable, Equatable, CaseIterable {
    case pinned
    case discovered
}

public enum SessionStatus: String, Codable, Sendable, Equatable, CaseIterable {
    case working
    case needsYou
    case done
    case idle
}

public enum AgentKind: String, Codable, Sendable, CaseIterable {
    case claude, codex, copilot, antigravity, grok
}

public enum ApprovalState: String, Codable, Sendable, Equatable, CaseIterable {
    case pending
    case allowed
    case denied
    case expired
    case resolvedElsewhere
}

public enum UsageSource: String, Codable, Sendable, Equatable, CaseIterable {
    case statusline
    case none
}

public enum PowerSource: String, Codable, Sendable, Equatable, CaseIterable {
    case ac
    case battery
}

public enum MediaState: String, Codable, Sendable, Equatable, CaseIterable {
    case playing
    case paused
    case stopped
}

public enum RepeatMode: String, Codable, Sendable, Equatable, CaseIterable {
    case off
    case all
    case one
}

public enum PermissionKind: String, Codable, Sendable, Equatable, CaseIterable {
    case calendars
    case reminders
    case accessibility
    case screenRecording
    case automationTerminal
    case microphone
    case speech
    case location
    case notifications
}

public enum PermissionState: String, Codable, Sendable, Equatable, CaseIterable {
    case granted
    case denied
    case notDetermined
    case unknown
}

public enum TimerState: String, Codable, Sendable, Equatable, CaseIterable {
    case idle
    case running
    case paused
    case done
}

public enum DeviceScope: String, Codable, Sendable, Equatable, CaseIterable {
    case control
    case view
}

public enum ClientKind: String, Codable, Sendable, Equatable, CaseIterable {
    case window
    case lan
}

public struct SystemCpu: Codable, Sendable, Equatable {
    public var pct: Double
    public var perCore: [Double]
    public init(pct: Double, perCore: [Double]) {
        self.pct = pct
        self.perCore = perCore
    }
}

public struct SystemMem: Codable, Sendable, Equatable {
    public var usedBytes: Int
    public var totalBytes: Int
    public var pressure: PressureLevel
    public init(usedBytes: Int, totalBytes: Int, pressure: PressureLevel) {
        self.usedBytes = usedBytes
        self.totalBytes = totalBytes
        self.pressure = pressure
    }
}

/// `freeBytes` is "important usage" capacity (includes purgeable space, so >= df free).
public struct SystemDisk: Codable, Sendable, Equatable {
    public var freeBytes: Int
    public var totalBytes: Int
    public init(freeBytes: Int, totalBytes: Int) {
        self.freeBytes = freeBytes
        self.totalBytes = totalBytes
    }
}

public struct SystemNet: Codable, Sendable, Equatable {
    public var downBps: Double
    public var upBps: Double
    public init(downBps: Double, upBps: Double) {
        self.downBps = downBps
        self.upBps = upBps
    }
}

public struct SystemSlice: Codable, Sendable, Equatable {
    public var cpu: SystemCpu
    public var mem: SystemMem
    public var disk: SystemDisk
    public var net: SystemNet
    public var cores: Int
    public init(cpu: SystemCpu, mem: SystemMem, disk: SystemDisk, net: SystemNet, cores: Int) {
        self.cpu = cpu
        self.mem = mem
        self.disk = disk
        self.net = net
        self.cores = cores
    }
}

public struct ProcRow: Codable, Sendable, Equatable {
    public var pid: Int
    public var startedAt: Int
    public var name: String
    public var group: String
    public var cpuPct: Double
    public var rssBytes: Int
    public var killable: Bool
    public init(pid: Int, startedAt: Int, name: String, group: String, cpuPct: Double, rssBytes: Int, killable: Bool) {
        self.pid = pid
        self.startedAt = startedAt
        self.name = name
        self.group = group
        self.cpuPct = cpuPct
        self.rssBytes = rssBytes
        self.killable = killable
    }
}

public struct ProcsSlice: Codable, Sendable, Equatable {
    public var rows: [ProcRow]
    public init(rows: [ProcRow]) {
        self.rows = rows
    }
}

public struct ServerRow: Codable, Sendable, Equatable {
    public var key: String
    public var label: String
    public var port: Int
    public var pid: Int?
    public var upSec: Int?
    public var state: ServerState
    public var source: ServerSource
    public var canOpen: Bool
    public var canStop: Bool
    public var canRestart: Bool
    public var canLogs: Bool
    public init(key: String, label: String, port: Int, pid: Int? = nil, upSec: Int? = nil, state: ServerState, source: ServerSource, canOpen: Bool, canStop: Bool, canRestart: Bool, canLogs: Bool) {
        self.key = key
        self.label = label
        self.port = port
        self.pid = pid
        self.upSec = upSec
        self.state = state
        self.source = source
        self.canOpen = canOpen
        self.canStop = canStop
        self.canRestart = canRestart
        self.canLogs = canLogs
    }
}

public struct ServersSlice: Codable, Sendable, Equatable {
    public var rows: [ServerRow]
    public init(rows: [ServerRow]) {
        self.rows = rows
    }
}

public struct RepoRow: Codable, Sendable, Equatable {
    public var path: String
    public var name: String
    public var branch: String?
    public var uncommitted: Int
    public var ahead: Int
    public var behind: Int
    public var hasUpstream: Bool
    public var atRisk: Bool
    public init(path: String, name: String, branch: String? = nil, uncommitted: Int, ahead: Int, behind: Int, hasUpstream: Bool, atRisk: Bool) {
        self.path = path
        self.name = name
        self.branch = branch
        self.uncommitted = uncommitted
        self.ahead = ahead
        self.behind = behind
        self.hasUpstream = hasUpstream
        self.atRisk = atRisk
    }
}

/// rows are sorted atRisk first.
public struct ReposSlice: Codable, Sendable, Equatable {
    public var scannedAt: Int
    public var rows: [RepoRow]
    public init(scannedAt: Int, rows: [RepoRow]) {
        self.scannedAt = scannedAt
        self.rows = rows
    }
}

public struct Session: Codable, Sendable, Equatable {
    public var id: String
    public var pid: Int?
    public var tty: String?
    public var terminal: TerminalKind
    public var canInject: Bool
    public var cwd: String
    public var project: String
    public var branch: String?
    public var startedAt: Int
    public var lastEventAt: Int
    public var status: SessionStatus
    public var activity: String
    public var contextPct: Double?
    public var tokensIn: Int?
    public var tokensOut: Int?
    public var costUsd: Double?
    public var linesAdded: Int?
    public var linesRemoved: Int?
    public var model: String?
    public var permissionMode: String?
    public var managed: Bool?
    /// An omitted agent identifies a Claude session, including legacy and managed sessions.
    public var agent: AgentKind?
    public init(id: String, pid: Int? = nil, tty: String? = nil, terminal: TerminalKind, canInject: Bool, cwd: String, project: String, branch: String? = nil, startedAt: Int, lastEventAt: Int, status: SessionStatus, activity: String, contextPct: Double? = nil, tokensIn: Int? = nil, tokensOut: Int? = nil, costUsd: Double? = nil, linesAdded: Int? = nil, linesRemoved: Int? = nil, model: String? = nil, permissionMode: String? = nil, managed: Bool? = nil, agent: AgentKind? = nil) {
        self.id = id
        self.pid = pid
        self.tty = tty
        self.terminal = terminal
        self.canInject = canInject
        self.cwd = cwd
        self.project = project
        self.branch = branch
        self.startedAt = startedAt
        self.lastEventAt = lastEventAt
        self.status = status
        self.activity = activity
        self.contextPct = contextPct
        self.tokensIn = tokensIn
        self.tokensOut = tokensOut
        self.costUsd = costUsd
        self.linesAdded = linesAdded
        self.linesRemoved = linesRemoved
        self.model = model
        self.permissionMode = permissionMode
        self.managed = managed
        self.agent = agent
    }
}

/// Resolved items linger 5 s, then drop.
public struct Approval: Codable, Sendable, Equatable {
    public var id: String
    public var sessionId: String
    public var tool: String
    public var summary: String
    public var detail: String?
    public var cwd: String
    public var createdAt: Int
    public var deadlineAt: Int
    public var state: ApprovalState
    /// Missing on Claude approvals from older hooks.
    public var agent: AgentKind?
    /// Claude's own description of a command.
    public var note: String?
    public var changes: [ApprovalChange]?
    /// What "Allow for this session" would stop asking about; nil = not offered.
    public var sessionScope: [String]?
    public init(id: String, sessionId: String, tool: String, summary: String, detail: String? = nil, cwd: String, createdAt: Int, deadlineAt: Int, state: ApprovalState, agent: AgentKind? = nil, note: String? = nil, changes: [ApprovalChange]? = nil, sessionScope: [String]? = nil) {
        self.id = id
        self.sessionId = sessionId
        self.tool = tool
        self.summary = summary
        self.detail = detail
        self.cwd = cwd
        self.createdAt = createdAt
        self.deadlineAt = deadlineAt
        self.state = state
        self.agent = agent
        self.note = note
        self.changes = changes
        self.sessionScope = sessionScope
    }
}

public struct ApprovalChange: Codable, Sendable, Equatable {
    public var before: String
    public var after: String
    public var everyMatch: Bool?
    public init(before: String, after: String, everyMatch: Bool? = nil) {
        self.before = before; self.after = after; self.everyMatch = everyMatch
    }
}

public struct ClaudeSlice: Codable, Sendable, Equatable {
    public var sessions: [Session]
    public var approvals: [Approval]
    public init(sessions: [Session], approvals: [Approval]) {
        self.sessions = sessions
        self.approvals = approvals
    }
}

public struct UsageWindow: Codable, Sendable, Equatable {
    public var usedPct: Double
    public var resetsAt: Int
    public init(usedPct: Double, resetsAt: Int) {
        self.usedPct = usedPct
        self.resetsAt = resetsAt
    }
}

public struct AgentUsageWindow: Codable, Sendable, Equatable {
    public var label: String
    public var usedPct: Double
    public var resetsAt: Int?
    public init(label: String, usedPct: Double, resetsAt: Int? = nil) {
        self.label = label
        self.usedPct = usedPct
        self.resetsAt = resetsAt
    }
}

public struct AgentUsage: Codable, Sendable, Equatable {
    public var agent: AgentKind
    public var windows: [AgentUsageWindow]
    /// Unix seconds of the last reading, or nil before the first reading.
    public var asOf: Int?
    public init(agent: AgentKind, windows: [AgentUsageWindow], asOf: Int? = nil) {
        self.agent = agent
        self.windows = windows
        self.asOf = asOf
    }
}

public struct UsageSlice: Codable, Sendable, Equatable {
    public var fiveHour: UsageWindow?
    public var sevenDay: UsageWindow?
    public var asOf: Int?
    public var source: UsageSource
    /// Usage for agents other than Claude. Claude uses fiveHour and sevenDay.
    public var agents: [AgentUsage]?
    public init(fiveHour: UsageWindow? = nil, sevenDay: UsageWindow? = nil, asOf: Int? = nil, source: UsageSource, agents: [AgentUsage]? = nil) {
        self.fiveHour = fiveHour
        self.sevenDay = sevenDay
        self.asOf = asOf
        self.source = source
        self.agents = agents
    }
}

public struct CalendarEvent: Codable, Sendable, Equatable {
    public var id: String
    public var title: String
    public var start: Int
    public var end: Int
    public var allDay: Bool
    public var joinUrl: String?
    public init(id: String, title: String, start: Int, end: Int, allDay: Bool, joinUrl: String? = nil) {
        self.id = id
        self.title = title
        self.start = start
        self.end = end
        self.allDay = allDay
        self.joinUrl = joinUrl
    }
}

public struct CalendarSlice: Codable, Sendable, Equatable {
    public var next: CalendarEvent?
    public var today: [CalendarEvent]
    public var tomorrow: [CalendarEvent]?
    public init(next: CalendarEvent? = nil, today: [CalendarEvent], tomorrow: [CalendarEvent]? = nil) {
        self.next = next
        self.today = today
        self.tomorrow = tomorrow
    }
}

public struct ReminderItem: Codable, Sendable, Equatable {
    public var id: String
    public var title: String
    public var done: Bool
    public var due: Int?
    public init(id: String, title: String, done: Bool, due: Int? = nil) {
        self.id = id
        self.title = title
        self.done = done
        self.due = due
    }
}

public struct RemindersSlice: Codable, Sendable, Equatable {
    public var openCount: Int
    public var today: [ReminderItem]
    public init(openCount: Int, today: [ReminderItem]) {
        self.openCount = openCount
        self.today = today
    }
}

public struct WeatherHour: Codable, Sendable, Equatable {
    public var time: Int
    public var tempC: Double
    public var tempF: Double
    public var code: Int
    public var isDay: Bool
    public init(time: Int, tempC: Double, tempF: Double, code: Int, isDay: Bool) {
        self.time = time
        self.tempC = tempC
        self.tempF = tempF
        self.code = code
        self.isDay = isDay
    }
}

public struct WeatherDay: Codable, Sendable, Equatable {
    public var day: Int
    public var hiC: Double
    public var hiF: Double
    public var loC: Double
    public var loF: Double
    public var code: Int
    public init(day: Int, hiC: Double, hiF: Double, loC: Double, loF: Double, code: Int) {
        self.day = day
        self.hiC = hiC
        self.hiF = hiF
        self.loC = loC
        self.loF = loF
        self.code = code
    }
}

/// The forecast fields are optional: a reading with only the current values is still a valid slice.
public struct WeatherSlice: Codable, Sendable, Equatable {
    public var tempC: Double
    public var tempF: Double
    public var condition: String
    public var code: Int
    public var city: String
    public var fetchedAt: Int
    public var hiC: Double?
    public var hiF: Double?
    public var loC: Double?
    public var loF: Double?
    public var isDay: Bool?
    public var sunrise: Int?
    public var sunset: Int?
    public var utcOffsetSec: Int?
    public var hourly: [WeatherHour]?
    public var daily: [WeatherDay]?
    public init(
        tempC: Double, tempF: Double, condition: String, code: Int, city: String, fetchedAt: Int,
        hiC: Double? = nil, hiF: Double? = nil, loC: Double? = nil, loF: Double? = nil, isDay: Bool? = nil,
        sunrise: Int? = nil, sunset: Int? = nil, utcOffsetSec: Int? = nil,
        hourly: [WeatherHour]? = nil, daily: [WeatherDay]? = nil
    ) {
        self.tempC = tempC
        self.tempF = tempF
        self.condition = condition
        self.code = code
        self.city = city
        self.fetchedAt = fetchedAt
        self.hiC = hiC
        self.hiF = hiF
        self.loC = loC
        self.loF = loF
        self.isDay = isDay
        self.sunrise = sunrise
        self.sunset = sunset
        self.utcOffsetSec = utcOffsetSec
        self.hourly = hourly
        self.daily = daily
    }
}

public struct PowerSlice: Codable, Sendable, Equatable {
    public var percent: Int?
    public var source: PowerSource
    public var charging: Bool
    public var minutesRemaining: Int?
    public init(percent: Int? = nil, source: PowerSource, charging: Bool, minutesRemaining: Int? = nil) {
        self.percent = percent
        self.source = source
        self.charging = charging
        self.minutesRemaining = minutesRemaining
    }
}

/// CHANGE-P2. `MediaSlice.can == nil` means unknown: show all buttons.
public struct MediaCan: Codable, Sendable, Equatable {
    public var next: Bool
    public var prev: Bool
    public var shuffle: Bool
    public var `repeat`: Bool
    public init(next: Bool, prev: Bool, shuffle: Bool, `repeat`: Bool) {
        self.next = next
        self.prev = prev
        self.shuffle = shuffle
        self.`repeat` = `repeat`
    }
}

/// `elapsed` is the position at `updatedAt`; the UI interpolates while playing.
public struct MediaSlice: Codable, Sendable, Equatable {
    public var state: MediaState
    public var app: String?
    public var title: String?
    public var artist: String?
    public var album: String?
    public var elapsed: Double?
    public var duration: Double?
    public var shuffle: Bool?
    public var `repeat`: RepeatMode?
    public var artworkRev: String?
    public var can: MediaCan?
    public init(state: MediaState, app: String? = nil, title: String? = nil, artist: String? = nil, album: String? = nil, elapsed: Double? = nil, duration: Double? = nil, shuffle: Bool? = nil, `repeat`: RepeatMode? = nil, artworkRev: String? = nil, can: MediaCan? = nil) {
        self.state = state
        self.app = app
        self.title = title
        self.artist = artist
        self.album = album
        self.elapsed = elapsed
        self.duration = duration
        self.shuffle = shuffle
        self.`repeat` = `repeat`
        self.artworkRev = artworkRev
        self.can = can
    }
}

public struct AudioOutput: Codable, Sendable, Equatable {
    public var id: String
    public var name: String
    public var active: Bool
    public init(id: String, name: String, active: Bool) {
        self.id = id
        self.name = name
        self.active = active
    }
}

public struct AudioSlice: Codable, Sendable, Equatable {
    public var outputVolume: Double?
    public var outputMuted: Bool?
    public var inputMuted: Bool?
    public var outputs: [AudioOutput]
    public init(outputVolume: Double? = nil, outputMuted: Bool? = nil, inputMuted: Bool? = nil, outputs: [AudioOutput]) {
        self.outputVolume = outputVolume
        self.outputMuted = outputMuted
        self.inputMuted = inputMuted
        self.outputs = outputs
    }
}

public struct DisplaySlice: Codable, Sendable, Equatable {
    public var brightness: Double?
    public var builtIn: Bool
    public var keepAwake: Bool
    public init(brightness: Double? = nil, builtIn: Bool, keepAwake: Bool) {
        self.brightness = brightness
        self.builtIn = builtIn
        self.keepAwake = keepAwake
    }
}

public struct FocusSlice: Codable, Sendable, Equatable {
    public var supported: Bool
    public var on: Bool?
    public init(supported: Bool, on: Bool? = nil) {
        self.supported = supported
        self.on = on
    }
}

public struct WindowsScreen: Codable, Sendable, Equatable {
    public var w: Double
    public var h: Double
    public init(w: Double, h: Double) {
        self.w = w
        self.h = h
    }
}

public struct WindowInfo: Codable, Sendable, Equatable {
    public var id: Int
    public var app: String
    public var title: String
    public var x: Double
    public var y: Double
    public var w: Double
    public var h: Double
    public var frontmost: Bool
    public init(id: Int, app: String, title: String, x: Double, y: Double, w: Double, h: Double, frontmost: Bool) {
        self.id = id
        self.app = app
        self.title = title
        self.x = x
        self.y = y
        self.w = w
        self.h = h
        self.frontmost = frontmost
    }
}

public struct WindowsSlice: Codable, Sendable, Equatable {
    public var screen: WindowsScreen
    public var windows: [WindowInfo]
    public init(screen: WindowsScreen, windows: [WindowInfo]) {
        self.screen = screen
        self.windows = windows
    }
}

public struct ClipboardItem: Codable, Sendable, Equatable {
    public var id: String
    public var preview: String
    public var at: Int
    public init(id: String, preview: String, at: Int) {
        self.id = id
        self.preview = preview
        self.at = at
    }
}

public struct ClipboardSlice: Codable, Sendable, Equatable {
    public var items: [ClipboardItem]
    public init(items: [ClipboardItem]) {
        self.items = items
    }
}

public struct CameraSlice: Codable, Sendable, Equatable {
    public var inUse: Bool
    public init(inUse: Bool) {
        self.inUse = inUse
    }
}

public struct PermissionItem: Codable, Sendable, Equatable {
    public var kind: PermissionKind
    public var state: PermissionState
    public init(kind: PermissionKind, state: PermissionState) {
        self.kind = kind
        self.state = state
    }
}

public struct PermissionsSlice: Codable, Sendable, Equatable {
    public var items: [PermissionItem]
    public init(items: [PermissionItem]) {
        self.items = items
    }
}

public struct ModeAction: Codable, Sendable, Equatable {
    public var action: String
    public var params: JSONValue
    public init(action: String, params: JSONValue) {
        self.action = action
        self.params = params
    }
}

public struct ModePreset: Codable, Sendable, Equatable {
    public var id: String
    public var name: String
    public var actions: [ModeAction]
    public init(id: String, name: String, actions: [ModeAction]) {
        self.id = id
        self.name = name
        self.actions = actions
    }
}

public struct ModesSlice: Codable, Sendable, Equatable {
    public var active: String?
    public var presets: [ModePreset]
    public init(active: String? = nil, presets: [ModePreset]) {
        self.active = active
        self.presets = presets
    }
}

public struct NoteSlice: Codable, Sendable, Equatable {
    public var text: String
    public init(text: String) {
        self.text = text
    }
}

public struct TimerSlice: Codable, Sendable, Equatable {
    public var durationSec: Int
    public var state: TimerState
    public var endsAt: Int?
    public var pausedRemainingSec: Int?
    public init(durationSec: Int, state: TimerState, endsAt: Int? = nil, pausedRemainingSec: Int? = nil) {
        self.durationSec = durationSec
        self.state = state
        self.endsAt = endsAt
        self.pausedRemainingSec = pausedRemainingSec
    }
}

public struct LanPairing: Codable, Sendable, Equatable {
    public var code: String
    public var expiresAt: Int
    public var scope: DeviceScope
    public var url: String
    public var qrAssetId: String
    public init(code: String, expiresAt: Int, scope: DeviceScope, url: String, qrAssetId: String) {
        self.code = code
        self.expiresAt = expiresAt
        self.scope = scope
        self.url = url
        self.qrAssetId = qrAssetId
    }
}

public struct LanDevice: Codable, Sendable, Equatable {
    public var id: String
    public var name: String
    public var scope: DeviceScope
    public var pairedAt: Int
    public var lastSeenAt: Int?
    public var lastIp: String?
    public init(id: String, name: String, scope: DeviceScope, pairedAt: Int, lastSeenAt: Int? = nil, lastIp: String? = nil) {
        self.id = id
        self.name = name
        self.scope = scope
        self.pairedAt = pairedAt
        self.lastSeenAt = lastSeenAt
        self.lastIp = lastIp
    }
}

/// Loopback clients get everything; LAN clients receive only `{enabled}`, so all other fields are optional.
public struct LanSlice: Codable, Sendable, Equatable {
    public var enabled: Bool
    public var port: Int?
    public var urls: [String]?
    public var tls: Bool?
    public var pairing: LanPairing?
    public var devices: [LanDevice]?
    /// Present only while HTTPS uses the certificate Ledge made.
    public var certificate: LanCertificate?
    public init(enabled: Bool, port: Int? = nil, urls: [String]? = nil, tls: Bool? = nil, pairing: LanPairing? = nil, devices: [LanDevice]? = nil, certificate: LanCertificate? = nil) {
        self.enabled = enabled
        self.port = port
        self.urls = urls
        self.tls = tls
        self.pairing = pairing
        self.devices = devices
        self.certificate = certificate
    }
}

public struct LanCertificate: Codable, Sendable, Equatable {
    /// The name the certificate was made for, such as `my-mac.local`.
    public var name: String
    public var expiresAt: Int   // unix seconds
    public init(name: String, expiresAt: Int) {
        self.name = name
        self.expiresAt = expiresAt
    }
}

public struct AppClient: Codable, Sendable, Equatable {
    public var kind: ClientKind
    public var scope: DeviceScope?
    public init(kind: ClientKind, scope: DeviceScope? = nil) {
        self.kind = kind
        self.scope = scope
    }
}

/// Paired devices with a live stream, each counted once. The Mac window is not a device.
public struct ConnectedDevices: Codable, Sendable, Equatable {
    public var control: Int
    public var view: Int
    public init(control: Int, view: Int) {
        self.control = control
        self.view = view
    }
}

/// `client` is injected per listener by AuthPolicy.filter, so the producer (AppInfoService) leaves it nil; it is always present on the wire.
public struct AppInfoSlice: Codable, Sendable, Equatable {
    public var version: String
    public var port: Int
    public var displayName: String
    public var connectedClients: Int
    public var agentConnections: [String: Bool]?
    public var connectedDevices: ConnectedDevices?
    public var client: AppClient?
    public init(version: String, port: Int, displayName: String, connectedClients: Int, client: AppClient? = nil) {
        self.version = version
        self.port = port
        self.displayName = displayName
        self.connectedClients = connectedClients
        self.client = client
    }
}
