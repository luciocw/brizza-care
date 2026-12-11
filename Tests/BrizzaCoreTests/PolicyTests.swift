import XCTest
@testable import BrizzaCore

final class PrivilegedPathPolicyTests: XCTestCase {
    func allowed(_ path: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(PrivilegedPathPolicy.validate(path), .allowed, path, file: file, line: line)
    }

    func denied(_ path: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertNotEqual(PrivilegedPathPolicy.validate(path), .allowed, path, file: file, line: line)
    }

    func testAllowsThirdPartySystemItems() {
        allowed("/Library/Caches/com.microsoft.autoupdate2")
        allowed("/Library/Logs/DiagnosticReports/app.crash")
        allowed("/Library/Application Support/Adobe")
        allowed("/Applications/Zoom.app")
        allowed("/Library/LaunchDaemons/com.docker.vmnetd.plist")
        allowed("/Library/PrivilegedHelperTools/com.docker.vmnetd")
    }

    func testDeniesSystemAndApple() {
        denied("/")
        denied("/System/Library/Caches/x")
        denied("/usr/bin/ls")
        denied("/bin")
        denied("/Library/Caches")
        denied("/Library/Caches/")
        denied("/Library/Caches/com.apple.iconservices")
        denied("/Library/LaunchDaemons/com.apple.foo.plist")
        denied("/Applications/Utilities/Terminal.app")
        denied("/Library/Apple/System")
        denied("/Users/teste/Documents")
        denied("relative/path")
        denied("/Library/Caches/../../System")
        denied("/Library/Application Support/BrizzaCare/settings.json")
        denied("/Library/Application Support/BrizzaCare/Desativados/x.plist")
    }

    func testAllowsOwnQuarantineCleanup() {
        allowed("/Library/Application Support/BrizzaCare/Quarentena/lote")
    }

    func testDeniesOwnFoldersInAnyCase() {
        denied("/Library/Application Support/brizzacare/settings.json")
        denied("/Library/Application Support/BRIZZACARE/settings.json")
        denied("/Library/Application Support/brizzacare")
        denied("/library/application support/BrizzaCare/Quarentena")
        denied("/Library/Application Support/brizzacare/desativados/x.plist")
        denied("/Library/Application Support/BRIZZACARE/DESATIVADOS/x.plist")
        allowed("/Library/Application Support/brizzacare/quarentena/x")
        allowed("/LIBRARY/APPLICATION SUPPORT/BRIZZACARE/QUARENTENA/x")
    }

    func testForbiddenPrefixesIgnoreCase() {
        denied("/library/apple/System")
        denied("/LIBRARY/APPLE/System")
        denied("/system/Library/Caches/x")
        denied("/SYSTEM/Library/Caches/x")
        denied("/USR/BIN/ls")
        denied("/Private/Var/DB/x")
        denied("/Library/Caches/COM.APPLE.iconservices")
        denied("/applications/UTILITIES/Terminal.app")
        denied("/Applications/UTILITÁRIOS/Terminal.app")
        denied("/library/caches")
        allowed("/library/caches/com.microsoft.autoupdate2")
    }

    func testLaunchItemPolicyIgnoresCase() {
        XCTAssertNotEqual(PrivilegedPathPolicy.validateLaunchItem("/Library/LaunchDaemons/COM.APPLE.x.plist"), .allowed)
        XCTAssertNotEqual(PrivilegedPathPolicy.validateLaunchItem("/Library/LaunchDaemons/com.luciocw.BrizzaCare.helper.plist"), .allowed)
    }

    func testLaunchItemPolicy() {
        XCTAssertEqual(PrivilegedPathPolicy.validateLaunchItem("/Library/LaunchAgents/com.adobe.agent.plist"), .allowed)
        XCTAssertEqual(PrivilegedPathPolicy.validateLaunchItem("/Library/LaunchDaemons/com.docker.vmnetd.plist"), .allowed)
        XCTAssertNotEqual(PrivilegedPathPolicy.validateLaunchItem("/Library/LaunchDaemons/com.apple.x.plist"), .allowed)
        XCTAssertNotEqual(PrivilegedPathPolicy.validateLaunchItem("/Library/LaunchDaemons/com.luciocw.brizzacare.helper.plist"), .allowed)
        XCTAssertNotEqual(PrivilegedPathPolicy.validateLaunchItem("/Library/LaunchDaemons/../x.plist"), .allowed)
        XCTAssertNotEqual(PrivilegedPathPolicy.validateLaunchItem("/etc/x.plist"), .allowed)
        XCTAssertNotEqual(PrivilegedPathPolicy.validateLaunchItem("/Library/LaunchAgents/x.txt"), .allowed)
    }

    func testDisabledLaunchItemNames() {
        let stored = DisabledLaunchItemName.storedName(forOriginalPath: "/Library/LaunchDaemons/com.docker.vmnetd.plist")
        XCTAssertEqual(stored, "LaunchDaemons__com.docker.vmnetd.plist")
        XCTAssertEqual(DisabledLaunchItemName.originalPath(forStoredName: stored), "/Library/LaunchDaemons/com.docker.vmnetd.plist")
        XCTAssertNil(DisabledLaunchItemName.originalPath(forStoredName: "System__x.plist"))
        XCTAssertNil(DisabledLaunchItemName.originalPath(forStoredName: "semseparador.plist"))
    }
}

/// Atalhos (symlinks) de verdade no disco. Precisa de /Users/Shared (só existe no Mac).
final class PrivilegedPathSymlinkTests: XCTestCase {
    private let manager = FileManager.default
    private var sandbox: URL?
    private var outside: URL?

    override func setUpWithError() throws {
        let shared = URL(fileURLWithPath: "/Users/Shared", isDirectory: true)
        guard manager.isWritableFile(atPath: shared.path) else {
            throw XCTSkip("/Users/Shared não existe ou não aceita escrita nesta máquina")
        }
        let sandbox = shared.appendingPathComponent("brizza-teste-\(UUID().uuidString)", isDirectory: true)
        let outside = manager.temporaryDirectory.appendingPathComponent("brizza-fora-\(UUID().uuidString)", isDirectory: true)
        try manager.createDirectory(at: sandbox, withIntermediateDirectories: true)
        try manager.createDirectory(at: outside, withIntermediateDirectories: true)
        try Data("segredo".utf8).write(to: outside.appendingPathComponent("arquivo.txt"))
        self.sandbox = sandbox
        self.outside = outside
    }

    override func tearDownWithError() throws {
        if let sandbox { try? manager.removeItem(at: sandbox) }
        if let outside { try? manager.removeItem(at: outside) }
    }

    func testRealItemInsideSharedIsAllowed() throws {
        let sandbox = try XCTUnwrap(sandbox)
        let file = sandbox.appendingPathComponent("real.txt")
        try Data().write(to: file)
        XCTAssertEqual(PrivilegedPathPolicy.validate(file.path), .allowed)
    }

    func testDeniesSymlinkPointingOutside() throws {
        let sandbox = try XCTUnwrap(sandbox)
        let outside = try XCTUnwrap(outside)
        let link = sandbox.appendingPathComponent("atalho")
        try manager.createSymbolicLink(at: link, withDestinationURL: outside.appendingPathComponent("arquivo.txt"))
        XCTAssertNotEqual(PrivilegedPathPolicy.validate(link.path), .allowed)
    }

    func testDeniesSymlinkInIntermediateFolder() throws {
        let sandbox = try XCTUnwrap(sandbox)
        let outside = try XCTUnwrap(outside)
        let link = sandbox.appendingPathComponent("pasta")
        try manager.createSymbolicLink(at: link, withDestinationURL: outside)
        XCTAssertNotEqual(PrivilegedPathPolicy.validate(link.appendingPathComponent("arquivo.txt").path), .allowed)
        XCTAssertNotEqual(PrivilegedPathPolicy.validate(link.appendingPathComponent("nao-existe/x").path), .allowed)
    }

    func testDeniesBrokenSymlink() throws {
        let sandbox = try XCTUnwrap(sandbox)
        let link = sandbox.appendingPathComponent("quebrado")
        try manager.createSymbolicLink(atPath: link.path, withDestinationPath: "/nao/existe/\(UUID().uuidString)")
        XCTAssertNotEqual(PrivilegedPathPolicy.validate(link.path), .allowed)
    }

    func testSymlinkInsideAllowedRemovesOnlyTheLink() throws {
        let sandbox = try XCTUnwrap(sandbox)
        let target = sandbox.appendingPathComponent("alvo.txt")
        try Data("fica".utf8).write(to: target)
        let link = sandbox.appendingPathComponent("atalho-interno")
        try manager.createSymbolicLink(at: link, withDestinationURL: target)

        guard case .allowed(let item) = PrivilegedPathPolicy.authorize(link.path) else {
            return XCTFail("atalho para dentro de /Users/Shared deveria ser aceito")
        }
        XCTAssertEqual(item.name, "atalho-interno")
        try SafeItemRemover.remove(item)
        XCTAssertNil(try? manager.destinationOfSymbolicLink(atPath: link.path))
        XCTAssertTrue(manager.fileExists(atPath: target.path), "o destino do atalho não pode ser apagado")
    }
}

/// Remoção sem seguir atalhos. Roda em qualquer pasta temporária.
final class SafeItemRemoverTests: XCTestCase {
    private let manager = FileManager.default

    private func makeTemporaryFolder() throws -> URL {
        let folder = manager.temporaryDirectory.appendingPathComponent("brizza-remocao-\(UUID().uuidString)", isDirectory: true)
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        let real = try XCTUnwrap(realpath(folder.path, nil))
        defer { free(real) }
        return URL(fileURLWithPath: String(cString: real), isDirectory: true)
    }

    func testRemovesFolderWithoutFollowingLinksInside() throws {
        let base = try makeTemporaryFolder()
        defer { try? manager.removeItem(at: base) }
        let victim = base.appendingPathComponent("vitima", isDirectory: true)
        try manager.createDirectory(at: victim, withIntermediateDirectories: true)
        try Data("segredo".utf8).write(to: victim.appendingPathComponent("arquivo.txt"))

        let folder = base.appendingPathComponent("lixo", isDirectory: true)
        try manager.createDirectory(at: folder.appendingPathComponent("sub"), withIntermediateDirectories: true)
        try Data().write(to: folder.appendingPathComponent("sub/a.txt"))
        try manager.createSymbolicLink(at: folder.appendingPathComponent("sub/atalho"), withDestinationURL: victim)

        try SafeItemRemover.remove(PrivilegedPathPolicy.ResolvedItem(parentPath: base.path, name: "lixo"))
        XCTAssertFalse(manager.fileExists(atPath: folder.path))
        XCTAssertTrue(manager.fileExists(atPath: victim.appendingPathComponent("arquivo.txt").path))
    }

    func testRefusesParentThatIsASymlink() throws {
        let base = try makeTemporaryFolder()
        defer { try? manager.removeItem(at: base) }
        let victim = base.appendingPathComponent("vitima", isDirectory: true)
        try manager.createDirectory(at: victim, withIntermediateDirectories: true)
        try Data().write(to: victim.appendingPathComponent("arquivo.txt"))
        let link = base.appendingPathComponent("trocada")
        try manager.createSymbolicLink(at: link, withDestinationURL: victim)

        // Pasta pai trocada por um atalho depois da checagem: a remoção precisa falhar.
        let item = PrivilegedPathPolicy.ResolvedItem(parentPath: link.path, name: "arquivo.txt")
        XCTAssertThrowsError(try SafeItemRemover.remove(item))
        XCTAssertTrue(manager.fileExists(atPath: victim.appendingPathComponent("arquivo.txt").path))
    }

    func testMovesLinkItselfIntoQuarantine() throws {
        let base = try makeTemporaryFolder()
        defer { try? manager.removeItem(at: base) }
        let target = base.appendingPathComponent("alvo.txt")
        try Data("fica".utf8).write(to: target)
        try manager.createSymbolicLink(at: base.appendingPathComponent("atalho"), withDestinationURL: target)
        let batch = base.appendingPathComponent("lote", isDirectory: true)
        try manager.createDirectory(at: batch, withIntermediateDirectories: true)

        try SafeItemRemover.move(PrivilegedPathPolicy.ResolvedItem(parentPath: base.path, name: "atalho"), intoDirectory: batch.path, as: "atalho")
        XCTAssertNotNil(try? manager.destinationOfSymbolicLink(atPath: batch.appendingPathComponent("atalho").path))
        XCTAssertTrue(manager.fileExists(atPath: target.path))
    }
}

final class LeftoverMatcherTests: XCTestCase {
    let spotify = InstalledApp(
        url: URL(fileURLWithPath: "/Applications/Spotify.app"),
        name: "Spotify",
        bundleIdentifier: "com.spotify.client",
        size: 1,
        isAppleApp: false
    )

    func testMatchesByBundleIdentifierAndName() {
        XCTAssertTrue(LeftoverMatcher.matches(itemName: "com.spotify.client", app: spotify))
        XCTAssertTrue(LeftoverMatcher.matches(itemName: "com.spotify.client.plist", app: spotify))
        XCTAssertTrue(LeftoverMatcher.matches(itemName: "com.spotify.client.savedState", app: spotify))
        XCTAssertTrue(LeftoverMatcher.matches(itemName: "com.spotify.client.helper", app: spotify))
        XCTAssertTrue(LeftoverMatcher.matches(itemName: "Spotify", app: spotify))
        XCTAssertTrue(LeftoverMatcher.matches(itemName: "ABCDE12345.com.spotify.client", app: spotify))
    }

    func testDoesNotMatchSimilarNames() {
        XCTAssertFalse(LeftoverMatcher.matches(itemName: "com.spotify.clientx", app: spotify))
        XCTAssertFalse(LeftoverMatcher.matches(itemName: "SpotifyHelperOutro", app: spotify))
        let notes = InstalledApp(url: URL(fileURLWithPath: "/Applications/Bear.app"), name: "Bear", bundleIdentifier: "net.shinyfrog.bear", size: 1, isAppleApp: false)
        XCTAssertFalse(LeftoverMatcher.matches(itemName: "Bear", app: notes), "nome curto demais só vale pelo bundle ID")
    }

    func testOrphans() {
        let installed: Set<String> = ["com.spotify.client"]
        XCTAssertTrue(LeftoverMatcher.isOrphan(itemName: "com.zoom.xos", installedBundleIDs: installed))
        XCTAssertFalse(LeftoverMatcher.isOrphan(itemName: "com.spotify.client", installedBundleIDs: installed))
        XCTAssertFalse(LeftoverMatcher.isOrphan(itemName: "com.spotify.client.helper", installedBundleIDs: installed))
        XCTAssertFalse(LeftoverMatcher.isOrphan(itemName: "com.apple.Safari", installedBundleIDs: installed))
        XCTAssertFalse(LeftoverMatcher.isOrphan(itemName: "Google", installedBundleIDs: installed))
        XCTAssertFalse(LeftoverMatcher.isOrphan(itemName: "something.weird.name", installedBundleIDs: installed))
    }
}
