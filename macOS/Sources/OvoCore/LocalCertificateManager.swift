import Foundation
import Security

public enum CertificateManagerError: LocalizedError, Sendable {
    case opensslUnavailable
    case commandFailed(String)
    case keychain(OSStatus)
    case missingRootCertificate
    case missingRootPrivateKey
    case noHTTPSDomains
    case invalidDomain(String)
    case invalidIdentity

    public var errorDescription: String? {
        switch self {
        case .opensslUnavailable:
            "系统未提供 /usr/bin/openssl"
        case let .commandFailed(message):
            message
        case let .keychain(status):
            "Keychain 操作失败（\(status)）"
        case .missingRootCertificate:
            "尚未生成 OVO Root CA"
        case .missingRootPrivateKey:
            "Keychain 中缺少 OVO Root CA 私钥"
        case .noHTTPSDomains:
            "没有已启用的 HTTPS 域名"
        case let .invalidDomain(domain):
            "无效 HTTPS 域名：\(domain)"
        case .invalidIdentity:
            "无法加载 HTTPS 服务证书"
        }
    }
}

public struct LocalCertificateState: Equatable, Sendable {
    public var isGenerated: Bool
    public var isTrusted: Bool

    public init(isGenerated: Bool, isTrusted: Bool) {
        self.isGenerated = isGenerated
        self.isTrusted = isTrusted
    }
}

public final class LocalCertificateManager: @unchecked Sendable {
    private static let commonName = "OVO Root CA"

    public let rootCertificateURL: URL
    private let rootDirectory: URL
    private let keychainService: String
    private let keychainAccount: String
    private let lock = NSLock()

    public init(
        rootDirectory: URL? = nil,
        keychainService: String = "dev.ovo.desktop.ca",
        keychainAccount: String = "root-private-key"
    ) {
        let support = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first ?? FileManager.default.homeDirectoryForCurrentUser
        self.rootDirectory = rootDirectory
            ?? support.appendingPathComponent("dev.ovo.desktop/Certificates", isDirectory: true)
        self.rootCertificateURL = self.rootDirectory.appendingPathComponent("ovo-root-ca.crt")
        self.keychainService = keychainService
        self.keychainAccount = keychainAccount
    }

    public func currentState() -> LocalCertificateState {
        lock.withLock {
            let generated = FileManager.default.fileExists(atPath: rootCertificateURL.path)
                && (try? loadRootPrivateKey()) != nil
            return LocalCertificateState(
                isGenerated: generated,
                isTrusted: generated && evaluateRootTrust()
            )
        }
    }

    public func createRootIfNeeded() throws {
        try lock.withLock {
            guard !currentStateWithoutLock().isGenerated else { return }
            guard FileManager.default.isExecutableFile(atPath: "/usr/bin/openssl") else {
                throw CertificateManagerError.opensslUnavailable
            }

            try FileManager.default.createDirectory(
                at: rootDirectory,
                withIntermediateDirectories: true
            )
            let temporary = try makeTemporaryDirectory()
            defer { try? FileManager.default.removeItem(at: temporary) }

            let keyURL = temporary.appendingPathComponent("root.key")
            let configURL = temporary.appendingPathComponent("root.cnf")
            let certificateURL = temporary.appendingPathComponent("root.crt")
            try Self.rootConfiguration.write(to: configURL, atomically: true, encoding: .utf8)

            try runOpenSSL(["genrsa", "-out", keyURL.path, "3072"])
            try runOpenSSL([
                "req", "-x509", "-new", "-sha256",
                "-key", keyURL.path,
                "-days", "3650",
                "-config", configURL.path,
                "-out", certificateURL.path,
            ])

            let privateKey = try Data(contentsOf: keyURL)
            try storeRootPrivateKey(privateKey)
            if FileManager.default.fileExists(atPath: rootCertificateURL.path) {
                try FileManager.default.removeItem(at: rootCertificateURL)
            }
            try FileManager.default.copyItem(at: certificateURL, to: rootCertificateURL)
            try FileManager.default.setAttributes(
                [.posixPermissions: 0o644],
                ofItemAtPath: rootCertificateURL.path
            )
        }
    }

    public func makeServerIdentity(domains rawDomains: [String]) throws -> GatewayTLSIdentity {
        try lock.withLock {
            let domains = try normalizedDomains(rawDomains)
            guard !domains.isEmpty else { throw CertificateManagerError.noHTTPSDomains }
            guard FileManager.default.fileExists(atPath: rootCertificateURL.path) else {
                throw CertificateManagerError.missingRootCertificate
            }

            let temporary = try makeTemporaryDirectory()
            defer { try? FileManager.default.removeItem(at: temporary) }

            let rootKeyURL = temporary.appendingPathComponent("root.key")
            let leafKeyURL = temporary.appendingPathComponent("leaf.key")
            let requestURL = temporary.appendingPathComponent("leaf.csr")
            let leafCertificateURL = temporary.appendingPathComponent("leaf.crt")
            let configURL = temporary.appendingPathComponent("leaf.cnf")
            let bundleURL = temporary.appendingPathComponent("leaf.p12")
            let password = UUID().uuidString

            try loadRootPrivateKey().write(to: rootKeyURL, options: .atomic)
            try FileManager.default.setAttributes(
                [.posixPermissions: 0o600],
                ofItemAtPath: rootKeyURL.path
            )
            try leafConfiguration(domains: domains).write(
                to: configURL,
                atomically: true,
                encoding: .utf8
            )

            try runOpenSSL(["genrsa", "-out", leafKeyURL.path, "2048"])
            try runOpenSSL([
                "req", "-new",
                "-key", leafKeyURL.path,
                "-config", configURL.path,
                "-out", requestURL.path,
            ])
            try runOpenSSL([
                "x509", "-req", "-sha256",
                "-in", requestURL.path,
                "-CA", rootCertificateURL.path,
                "-CAkey", rootKeyURL.path,
                "-CAcreateserial",
                "-days", "825",
                "-extfile", configURL.path,
                "-extensions", "v3_server",
                "-out", leafCertificateURL.path,
            ])
            try runOpenSSL([
                "pkcs12", "-export",
                "-inkey", leafKeyURL.path,
                "-in", leafCertificateURL.path,
                "-certfile", rootCertificateURL.path,
                "-name", "OVO Local HTTPS",
                "-passout", "pass:\(password)",
                "-out", bundleURL.path,
            ])

            let identity = try importIdentity(from: bundleURL, password: password)
            return try GatewayTLSIdentity(identity: identity)
        }
    }

    public func deleteLocalMaterial() throws {
        try lock.withLock {
            let query: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: keychainService,
                kSecAttrAccount as String: keychainAccount,
            ]
            let status = SecItemDelete(query as CFDictionary)
            if status != errSecSuccess, status != errSecItemNotFound {
                throw CertificateManagerError.keychain(status)
            }
            if FileManager.default.fileExists(atPath: rootDirectory.path) {
                try FileManager.default.removeItem(at: rootDirectory)
            }
        }
    }

    private func currentStateWithoutLock() -> LocalCertificateState {
        let generated = FileManager.default.fileExists(atPath: rootCertificateURL.path)
            && (try? loadRootPrivateKey()) != nil
        return LocalCertificateState(
            isGenerated: generated,
            isTrusted: generated && evaluateRootTrust()
        )
    }

    static func rootTrustPolicy() -> SecPolicy {
        SecPolicyCreateSSL(true, nil)
    }

    private func evaluateRootTrust() -> Bool {
        guard let fileData = try? Data(contentsOf: rootCertificateURL),
              let data = certificateDERData(from: fileData),
              let certificate = SecCertificateCreateWithData(nil, data as CFData)
        else {
            return false
        }
        var trust: SecTrust?
        guard SecTrustCreateWithCertificates(certificate, Self.rootTrustPolicy(), &trust) == errSecSuccess,
              let trust
        else {
            return false
        }
        return SecTrustEvaluateWithError(trust, nil)
    }

    private func storeRootPrivateKey(_ data: Data) throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: keychainAccount,
        ]
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            kSecAttrLabel as String: "OVO Root CA Private Key",
        ]

        let updateStatus = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if updateStatus == errSecSuccess { return }
        guard updateStatus == errSecItemNotFound else {
            throw CertificateManagerError.keychain(updateStatus)
        }

        var item = query
        attributes.forEach { item[$0.key] = $0.value }
        let addStatus = SecItemAdd(item as CFDictionary, nil)
        guard addStatus == errSecSuccess else {
            throw CertificateManagerError.keychain(addStatus)
        }
    }

    private func loadRootPrivateKey() throws -> Data {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: keychainAccount,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess else {
            if status == errSecItemNotFound {
                throw CertificateManagerError.missingRootPrivateKey
            }
            throw CertificateManagerError.keychain(status)
        }
        guard let data = result as? Data else {
            throw CertificateManagerError.missingRootPrivateKey
        }
        return data
    }

    private func importIdentity(from url: URL, password: String) throws -> SecIdentity {
        let data = try Data(contentsOf: url)
        let options = [kSecImportExportPassphrase as String: password] as CFDictionary
        var imported: CFArray?
        let status = SecPKCS12Import(data as CFData, options, &imported)
        guard status == errSecSuccess,
              let items = imported as? [[String: Any]],
              let value = items.first?[kSecImportItemIdentity as String]
        else {
            throw CertificateManagerError.invalidIdentity
        }
        return value as! SecIdentity
    }

    private func certificateDERData(from data: Data) -> Data? {
        guard let pem = String(data: data, encoding: .utf8),
              pem.contains("BEGIN CERTIFICATE")
        else {
            return data
        }
        let base64 = pem
            .components(separatedBy: .newlines)
            .filter { !$0.hasPrefix("-----") }
            .joined()
        return Data(base64Encoded: base64)
    }

    private func normalizedDomains(_ values: [String]) throws -> [String] {
        let domains = Array(Set(values.map(GatewayRule.normalized))).filter { !$0.isEmpty }.sorted()
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789-.")
        for domain in domains where domain.rangeOfCharacter(from: allowed.inverted) != nil
            || domain.contains("..")
            || domain.hasPrefix("-")
            || domain.hasSuffix("-")
        {
            throw CertificateManagerError.invalidDomain(domain)
        }
        return domains
    }

    private func leafConfiguration(domains: [String]) -> String {
        let alternatives = domains.enumerated()
            .map { "DNS.\($0.offset + 1) = \($0.element)" }
            .joined(separator: "\n")
        return """
        [req]
        prompt = no
        distinguished_name = dn
        req_extensions = req_ext

        [dn]
        CN = \(domains[0])
        O = OVO Local Development

        [req_ext]
        subjectAltName = @alt_names

        [v3_server]
        basicConstraints = critical,CA:FALSE
        keyUsage = critical,digitalSignature,keyEncipherment
        extendedKeyUsage = serverAuth
        subjectAltName = @alt_names
        authorityKeyIdentifier = keyid,issuer

        [alt_names]
        \(alternatives)
        """
    }

    private func makeTemporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("ovo-cert-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(
            at: url,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        return url
    }

    private func runOpenSSL(_ arguments: [String]) throws {
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/openssl")
        process.arguments = arguments
        process.standardOutput = output
        process.standardError = output
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            let data = output.fileHandleForReading.readDataToEndOfFile()
            let message = String(data: data, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            throw CertificateManagerError.commandFailed(
                message?.isEmpty == false ? message! : "openssl 执行失败"
            )
        }
    }

    private static let rootConfiguration = """
    [req]
    prompt = no
    distinguished_name = dn
    x509_extensions = v3_ca

    [dn]
    CN = \(commonName)
    O = OVO Local Development

    [v3_ca]
    basicConstraints = critical,CA:TRUE,pathlen:0
    keyUsage = critical,keyCertSign,cRLSign
    subjectKeyIdentifier = hash
    authorityKeyIdentifier = keyid:always,issuer
    """
}

private extension NSLock {
    func withLock<T>(_ body: () throws -> T) rethrows -> T {
        lock()
        defer { unlock() }
        return try body()
    }
}
