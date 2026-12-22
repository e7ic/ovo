import Darwin
import Foundation
import Testing
@testable import OvoLocalDNS

private func query(_ name: String, type: UInt16 = 1, recordClass: UInt16 = 1, flags: UInt8 = 0x01) -> Data {
    var bytes: [UInt8] = [0xAB, 0xCD, flags, 0, 0, 1, 0, 0, 0, 0, 0, 0]
    for label in name.split(separator: ".") { bytes += [UInt8(label.utf8.count)] + label.utf8 }
    bytes += [0, UInt8(type >> 8), UInt8(type & 0xFF), UInt8(recordClass >> 8), UInt8(recordClass & 0xFF)]
    return Data(bytes)
}

@Suite
struct LocalDNSResponderTests {
    @Test(arguments: ["studio.test", "a.b.STUDIO.Test", "test"])
    func testNamesPointAtThisMac(name: String) throws {
        let question = query(name)
        let answer = [UInt8](try #require(LocalDNSResponder.response(to: question)))
        #expect(Array(answer[0...3]) == [0xAB, 0xCD, 0x85, 0])
        #expect(Array(answer[4...11]) == [0, 1, 0, 1, 0, 0, 0, 0])
        #expect(Array(answer[12..<question.count]) == Array(question[12...]))
        #expect(Array(answer.suffix(4)) == [127, 0, 0, 1])
        #expect(answer.count == question.count + 16)
    }

    @Test(arguments: [UInt16(28), 65, 15])
    func otherRecordTypesExistButAreEmpty(type: UInt16) throws {
        let answer = [UInt8](try #require(LocalDNSResponder.response(to: query("studio.test", type: type))))
        #expect(answer[3] == 0 && answer[7] == 0)
    }

    @Test(arguments: ["example.com", "test.example.com", "mytest", "local.zjzw.cn"])
    func otherNamesAreRefused(name: String) throws {
        let answer = [UInt8](try #require(LocalDNSResponder.response(to: query(name))))
        #expect(answer[3] == 5 && answer[7] == 0)
    }

    @Test
    func malformedInputIsRejectedWithoutCrashing() throws {
        #expect(LocalDNSResponder.response(to: Data()) == nil)
        #expect(LocalDNSResponder.response(to: query("studio.test", flags: 0x81)) == nil)
        #expect(LocalDNSResponder.response(to: query("studio.test", flags: 0x28))?[3] == 4)
        let valid = query("studio.test")
        for length in 12..<valid.count {
            #expect(LocalDNSResponder.response(to: valid.prefix(length))?[3] == 1)
        }
        // A compression pointer to itself must not loop.
        #expect(LocalDNSResponder.response(to: valid.prefix(12) + Data([0xC0, 0x0C, 0, 1, 0, 1]))?[3] == 1)
        var generator = SystemRandomNumberGenerator()
        for _ in 0..<5_000 {
            let bytes = (0..<Int.random(in: 0...80, using: &generator)).map { _ in UInt8.random(in: 0...255, using: &generator) }
            _ = LocalDNSResponder.response(to: Data(bytes))
        }
    }

    @Test
    func serverAnswersOverUDPOnLoopback() throws {
        let server = try LocalDNSServer(port: 0, queue: DispatchQueue(label: "dev.ovo.tests.dns"))
        defer { server.stop() }
        let descriptor = socket(AF_INET, SOCK_DGRAM, 0)
        defer { close(descriptor) }
        var timeout = timeval(tv_sec: 2, tv_usec: 0)
        setsockopt(descriptor, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = server.port.bigEndian
        address.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
        let connected = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        #expect(connected == 0)
        for _ in 0..<100 {
            let question = [UInt8](query("anything.test"))
            #expect(send(descriptor, question, question.count, 0) == question.count)
            var buffer = [UInt8](repeating: 0, count: 512)
            let count = recv(descriptor, &buffer, buffer.count, 0)
            try #require(count > 4)
            #expect(Array(buffer[(count - 4)..<count]) == [127, 0, 0, 1])
        }
    }
}

@Suite
struct TestDomainSetupTests {
    @Test
    func stateRecognizesOwnershipOfTheResolverFile() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("ovo-resolver-\(UUID())")
        defer { try? FileManager.default.removeItem(at: file) }
        #expect(TestDomainSetup.state(path: file.path) == .missing)
        try TestDomainSetup.resolverContents.write(to: file, atomically: true, encoding: .utf8)
        #expect(TestDomainSetup.state(path: file.path) == .installed)
        try "\(TestDomainSetup.marker)\nnameserver 127.0.0.1\nport 1\n".write(to: file, atomically: true, encoding: .utf8)
        #expect(TestDomainSetup.state(path: file.path) == .outdated)
        try "nameserver 127.0.0.1\n".write(to: file, atomically: true, encoding: .utf8)
        #expect(TestDomainSetup.state(path: file.path) == .ownedByAnotherTool)
    }

    @Test
    func bundledPropertyListCarriesTheCurrentVersion() throws {
        let macOS = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let bundled = macOS.appendingPathComponent("App/dev.ovo.port-service.plist").path
        #expect(TestDomainSetup.serviceVersion(inPropertyListAt: bundled) == TestDomainSetup.serviceVersion)
        #expect(TestDomainSetup.serviceVersion(inPropertyListAt: "/nonexistent.plist") == nil)
    }

    @Test
    func onlyTestNamesAreCovered() {
        #expect(TestDomainSetup.covers("Studio.TEST"))
        #expect(!TestDomainSetup.covers("local.zjzw.cn"))
        #expect(!TestDomainSetup.covers("mytest"))
    }
}
