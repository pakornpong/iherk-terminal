import Foundation

enum ConnectionKind: String, Codable, CaseIterable, Identifiable {
    case ssh
    case local

    var id: String { rawValue }
    var label: String {
        switch self {
        case .ssh:   return "SSH"
        case .local: return "Local Shell"
        }
    }
}

struct Connection: Identifiable, Codable, Hashable {
    var id: UUID
    var name: String
    var host: String
    var port: Int
    var username: String
    /// Optional identity file (private key) passed to ssh as `-i`. Empty means
    /// ssh uses its normal lookup: `~/.ssh/config`, ssh-agent, and default keys.
    var identityFile: String
    /// Optional extra args, whitespace-separated. For SSH: `-A -L 8080:localhost:80`.
    /// For local shell: alternate shell args (defaults to `-il` if empty).
    var extraArgs: String
    /// Command(s) sent to the shell after connect. Newline-separated,
    /// each line is sent as if typed by the user.
    var startupCommand: String
    /// Whether this connection opens SSH or a local shell.
    var kind: ConnectionKind

    init(
        id: UUID = UUID(),
        name: String,
        host: String = "",
        port: Int = 22,
        username: String = "",
        identityFile: String = "",
        extraArgs: String = "",
        startupCommand: String = "",
        kind: ConnectionKind = .ssh
    ) {
        self.id = id
        self.name = name
        self.host = host
        self.port = port
        self.username = username
        self.identityFile = identityFile
        self.extraArgs = extraArgs
        self.startupCommand = startupCommand
        self.kind = kind
    }

    // Custom decoder so old `connections.json` files without `kind` still
    // load — they fall back to `.ssh`.
    private enum CodingKeys: String, CodingKey {
        case id, name, host, port, username, identityFile, extraArgs, startupCommand, kind
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        host = try c.decodeIfPresent(String.self, forKey: .host) ?? ""
        port = try c.decodeIfPresent(Int.self, forKey: .port) ?? 22
        username = try c.decodeIfPresent(String.self, forKey: .username) ?? ""
        identityFile = try c.decodeIfPresent(String.self, forKey: .identityFile) ?? ""
        extraArgs = try c.decodeIfPresent(String.self, forKey: .extraArgs) ?? ""
        startupCommand = try c.decodeIfPresent(String.self, forKey: .startupCommand) ?? ""
        kind = try c.decodeIfPresent(ConnectionKind.self, forKey: .kind) ?? .ssh
    }
}
