import Foundation

/// `GET /version` 的子集字段。
public struct DockerEngineVersion: Decodable, Sendable, Equatable {
    public let version: String
    public let apiVersion: String
    public let os: String
    public let arch: String

    enum CodingKeys: String, CodingKey {
        case version = "Version"
        case apiVersion = "ApiVersion"
        case os = "Os"
        case arch = "Arch"
    }

    public init(version: String, apiVersion: String, os: String, arch: String) {
        self.version = version
        self.apiVersion = apiVersion
        self.os = os
        self.arch = arch
    }
}

/// `GET /containers/json` 的条目。
public struct DockerContainerSummary: Decodable, Identifiable, Sendable, Equatable {
    public let id: String
    public let names: [String]
    public let image: String
    public let state: String
    public let status: String
    public let created: Int64
    public let ports: [DockerPort]
    public let labels: [String: String]

    enum CodingKeys: String, CodingKey {
        case id = "Id"
        case names = "Names"
        case image = "Image"
        case state = "State"
        case status = "Status"
        case created = "Created"
        case ports = "Ports"
        case labels = "Labels"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        names = try container.decodeIfPresent([String].self, forKey: .names) ?? []
        image = try container.decodeIfPresent(String.self, forKey: .image) ?? ""
        state = try container.decodeIfPresent(String.self, forKey: .state) ?? "unknown"
        status = try container.decodeIfPresent(String.self, forKey: .status) ?? ""
        created = try container.decodeIfPresent(Int64.self, forKey: .created) ?? 0
        ports = try container.decodeIfPresent([DockerPort].self, forKey: .ports) ?? []
        labels = try container.decodeIfPresent([String: String].self, forKey: .labels) ?? [:]
    }

    public init(
        id: String,
        names: [String],
        image: String,
        state: String,
        status: String,
        created: Int64 = 0,
        ports: [DockerPort] = [],
        labels: [String: String] = [:]
    ) {
        self.id = id
        self.names = names
        self.image = image
        self.state = state
        self.status = status
        self.created = created
        self.ports = ports
        self.labels = labels
    }

    /// 容器名（去掉 Docker 默认的前导 `/`）。
    public var displayName: String {
        let raw = names.first ?? String(id.prefix(12))
        return raw.hasPrefix("/") ? String(raw.dropFirst()) : raw
    }

    public var shortID: String {
        String(id.prefix(12))
    }

    /// `0.0.0.0:8080->80/tcp` 形式，仅列出对外映射的端口。
    public var portsSummary: String {
        let exposed = ports.compactMap { port -> String? in
            guard let publicPort = port.publicPort else { return nil }
            return "\(publicPort)->\(port.privatePort)/\(port.type)"
        }
        return exposed.joined(separator: ", ")
    }

    public var createdAt: Date {
        Date(timeIntervalSince1970: TimeInterval(created))
    }

    public var isRunning: Bool {
        state == "running"
    }
}

public struct DockerPort: Decodable, Sendable, Equatable {
    public let ip: String?
    public let privatePort: Int
    public let publicPort: Int?
    public let type: String

    enum CodingKeys: String, CodingKey {
        case ip = "IP"
        case privatePort = "PrivatePort"
        case publicPort = "PublicPort"
        case type = "Type"
    }

    public init(ip: String? = nil, privatePort: Int, publicPort: Int? = nil, type: String) {
        self.ip = ip
        self.privatePort = privatePort
        self.publicPort = publicPort
        self.type = type
    }
}
