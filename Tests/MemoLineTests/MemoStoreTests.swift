import Darwin
import Foundation
import XCTest
@testable import MemoLine

final class MemoStoreTests: XCTestCase {
    func testLegacyFileSurvivesEditAndReload() throws {
        let url = try scratchStore()
        let legacy = Data("""
            [{"id":"FF000000-0000-0000-0000-000000000001","text":"備忘 🌿","paper":"mint","createdAt":123},
             {"id":"00000000-0000-0000-0000-000000000002","text":"second","paper":"sky","createdAt":456}]
            """.utf8)
        try legacy.write(to: url)
        let expected = try JSONDecoder().decode([Memo].self, from: legacy)
        let line = Line(storeURL: url, playsSounds: false)
        XCTAssertEqual(line.storageStatus, .ready)
        XCTAssertEqual(line.memos, expected)

        line.setText(expected[0].id, "edited")
        var edited = expected
        edited[0].text = "edited"
        XCTAssertEqual(try JSONDecoder().decode([Memo].self, from: Data(contentsOf: url)), edited)
        XCTAssertEqual(Line(storeURL: url, playsSounds: false).memos, edited)
    }

    func testMalformedAndDuplicateStoresArePreserved() throws {
        let url = try scratchStore()
        let memo = Memo(text: "duplicate")
        let duplicate = try JSONEncoder().encode([memo, memo])
        for original in [Data(), Data("invalid JSON".utf8), duplicate] {
            try original.write(to: url)
            let line = Line(storeURL: url, playsSounds: false)
            XCTAssertEqual(line.storageStatus, .loadFailed)
            _ = line.add(text: "in memory")
            line.retrySave()
            XCTAssertEqual(line.storageStatus, .loadFailed)
            XCTAssertEqual(line.memos.map(\.text), ["in memory"])
            XCTAssertEqual(try Data(contentsOf: url), original)
        }
    }

    func testUnreadablePathIsProtectedEvenAfterItBecomesWritable() throws {
        let url = try scratchStore()
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        let line = Line(storeURL: url, playsSounds: false)
        XCTAssertEqual(line.storageStatus, .loadFailed)

        try FileManager.default.removeItem(at: url)
        _ = line.add(text: "local")
        line.retrySave()
        XCTAssertEqual(line.storageStatus, .loadFailed)
        XCTAssertEqual(line.memos.map(\.text), ["local"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    func testStoreAndLockSymlinksCannotChangeTheirTargets() throws {
        let url = try scratchStore()
        let target = url.deletingLastPathComponent().appendingPathComponent("other.json")
        let original = try JSONEncoder().encode([Memo(text: "separate file")])
        try original.write(to: target)
        let manager = FileManager.default
        try manager.createSymbolicLink(at: url, withDestinationURL: target)

        let unreadable = Line(storeURL: url, playsSounds: false)
        _ = unreadable.add(text: "scratch")
        XCTAssertEqual(unreadable.storageStatus, .loadFailed)
        XCTAssertEqual(try Data(contentsOf: target), original)
        XCTAssertEqual(try manager.destinationOfSymbolicLink(atPath: url.path), target.path)

        try manager.removeItem(at: url)
        let lock = url.appendingPathExtension("lock")
        try manager.createSymbolicLink(at: lock, withDestinationURL: target)
        let blocked = Line(storeURL: url, playsSounds: false)
        _ = blocked.add(text: "pending")
        XCTAssertEqual(blocked.storageStatus, .writeFailed)
        XCTAssertFalse(manager.fileExists(atPath: url.path))
        XCTAssertEqual(try Data(contentsOf: target), original)
        XCTAssertEqual(try manager.destinationOfSymbolicLink(atPath: lock.path), target.path)
    }

    func testRetryWritesLatestMemoryAfterFailure() throws {
        let url = try scratchStore()
        let line = Line(storeURL: url, playsSounds: false)
        let id = line.add(text: "saved")
        let original = try Data(contentsOf: url)
        let lock = url.appendingPathExtension("lock")
        try FileManager.default.removeItem(at: lock)
        try FileManager.default.createDirectory(at: lock, withIntermediateDirectories: false)

        line.setText(id, "unsaved")
        line.setPaper(id, .mint)
        line.retrySave()
        XCTAssertEqual(line.storageStatus, .writeFailed)
        XCTAssertEqual(line.memos.map(\.text), ["unsaved"])
        XCTAssertEqual(try Data(contentsOf: url), original)

        try FileManager.default.removeItem(at: lock)
        line.retrySave()
        XCTAssertEqual(line.storageStatus, .ready)
        XCTAssertEqual(Line(storeURL: url, playsSounds: false).memos, line.memos)
    }

    func testRetryRejectsAnInterveningWriter() throws {
        let url = try scratchStore()
        let line = Line(storeURL: url, playsSounds: false)
        let other = Line(storeURL: url, playsSounds: false)
        let lock = url.appendingPathExtension("lock")
        try FileManager.default.createDirectory(at: lock, withIntermediateDirectories: false)
        let id = line.add(text: "first")
        XCTAssertEqual(line.storageStatus, .writeFailed)

        try FileManager.default.removeItem(at: lock)
        _ = other.add(text: "second")
        line.retrySave()
        line.setText(id, "still in memory")
        XCTAssertEqual(line.storageStatus, .conflict)
        XCTAssertEqual(line.memos.map(\.text), ["still in memory"])
        XCTAssertEqual(Line(storeURL: url, playsSounds: false).memos.map(\.text), ["second"])
    }

    func testConflictBackupRetainsLocalEditsWithoutReplacingWinner() throws {
        let url = try scratchStore()
        let first = Line(storeURL: url, playsSounds: false)
        let second = Line(storeURL: url, playsSounds: false)
        first.add(text: "winner")
        second.add(text: "未保存的备忘录")
        XCTAssertEqual(second.storageStatus, .conflict)

        let backup = try second.exportRecovery(to: url.deletingLastPathComponent())
        XCTAssertNotEqual(backup, url)
        XCTAssertEqual(try MemoStore(url: backup).load().memos.map(\.text), ["未保存的备忘录"])
        XCTAssertEqual(try MemoStore(url: url).load().memos.map(\.text), ["winner"])
    }

    func testNextEditRetriesAnAtomicWriteFailure() throws {
        try XCTSkipIf(geteuid() == 0, "Root bypasses directory write permissions")
        let url = try scratchStore()
        let directory = url.deletingLastPathComponent()
        let line = Line(storeURL: url, playsSounds: false)
        let id = line.add(text: "saved")
        let original = try Data(contentsOf: url)
        XCTAssertEqual(chmod(directory.path, 0o500), 0)
        defer { chmod(directory.path, 0o700) }

        line.setText(id, "unsaved")
        XCTAssertEqual(line.storageStatus, .writeFailed)
        XCTAssertEqual(try Data(contentsOf: url), original)

        XCTAssertEqual(chmod(directory.path, 0o700), 0)
        line.setPaper(id, .sky)
        XCTAssertEqual(line.storageStatus, .ready)
        let saved = Line(storeURL: url, playsSounds: false).memos
        XCTAssertEqual(saved.map(\.text), ["unsaved"])
        XCTAssertEqual(saved.map(\.paper), [.sky])
    }

    func testCompetingProcessesUseTheSameLockAndRejectStaleSnapshots() throws {
        let environment = ProcessInfo.processInfo.environment
        if let directory = environment["MEMOLINE_TEST_RACE_DIRECTORY"],
           let writer = environment["MEMOLINE_TEST_RACE_WRITER"] {
            let directoryURL = URL(fileURLWithPath: directory, isDirectory: true)
            let line = Line(storeURL: directoryURL.appendingPathComponent("memos.json"), playsSounds: false)
            XCTAssertEqual(line.storageStatus, .ready)
            XCTAssertEqual(line.memos.map(\.text), ["original"])
            try Data().write(to: directoryURL.appendingPathComponent("ready-\(writer)"))
            _ = line.add(text: writer)
            XCTAssertEqual(line.memos.map(\.text), ["original", writer])
            XCTAssertTrue(line.storageStatus == .ready || line.storageStatus == .conflict)
            let result = line.storageStatus == .ready ? "saved" : "conflict"
            try Data(result.utf8).write(to: directoryURL.appendingPathComponent("result-\(writer)"))
            return
        }

        let url = try scratchStore()
        let directory = url.deletingLastPathComponent()
        _ = Line(storeURL: url, playsSounds: false).add(text: "original")
        let original = try Data(contentsOf: url)
        let lock = open(url.appendingPathExtension("lock").path, O_RDWR | O_CLOEXEC)
        XCTAssertGreaterThanOrEqual(lock, 0)
        guard lock >= 0 else { return }
        defer { close(lock) }
        XCTAssertEqual(flock(lock, LOCK_EX), 0)

        let writers = ["alpha", "beta"]
        var children: [Process] = []
        defer {
            for child in children where child.isRunning { child.terminate() }
        }
        for writer in writers {
            let child = Process()
            child.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
            child.arguments = ["xctest", "-XCTest",
                               "MemoLineTests.MemoStoreTests/testCompetingProcessesUseTheSameLockAndRejectStaleSnapshots",
                               Bundle(for: Self.self).bundlePath]
            child.environment = environment.merging([
                "MEMOLINE_TEST_RACE_DIRECTORY": directory.path,
                "MEMOLINE_TEST_RACE_WRITER": writer
            ]) { _, value in value }
            try child.run()
            children.append(child)
        }
        try waitUntil { writers.allSatisfy {
            FileManager.default.fileExists(atPath: directory.appendingPathComponent("ready-\($0)").path)
        } }
        // Give both child processes a chance to reach the held lock before
        // checking that neither could finish the write.
        Thread.sleep(forTimeInterval: 0.1)
        XCTAssertTrue(children.allSatisfy { $0.isRunning })
        XCTAssertEqual(try Data(contentsOf: url), original)
        XCTAssertEqual(flock(lock, LOCK_UN), 0)
        try waitUntil { children.allSatisfy { !$0.isRunning } }
        XCTAssertTrue(children.allSatisfy { $0.terminationStatus == 0 })

        let results = try writers.map {
            try String(contentsOf: directory.appendingPathComponent("result-\($0)"), encoding: .utf8)
        }
        XCTAssertEqual(results.sorted(), ["conflict", "saved"])
        let winner = try XCTUnwrap(results.firstIndex(of: "saved"))
        XCTAssertEqual(Line(storeURL: url, playsSounds: false).memos.map(\.text), ["original", writers[winner]])
    }

    private func scratchStore() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        addTeardownBlock { try FileManager.default.removeItem(at: directory) }
        return directory.appendingPathComponent("memos.json")
    }

    private func waitUntil(_ condition: () -> Bool) throws {
        let start = ProcessInfo.processInfo.systemUptime
        while !condition() {
            guard ProcessInfo.processInfo.systemUptime - start < 15 else {
                XCTFail("Timed out waiting for the competing writers")
                throw ProcessTimeout()
            }
            Thread.sleep(forTimeInterval: 0.01)
        }
    }

    private struct ProcessTimeout: Error {}
}
