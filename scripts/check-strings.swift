import Foundation

/// Checks that every string the app asks for is translated everywhere, and
/// that no translation is left over from a string that no longer exists.
///
///     swift scripts/check-strings.swift
///
/// Exits non-zero when something is missing, so CI can run it.
let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let sources = root.appendingPathComponent("Sources/MemoLine")
let resources = sources.appendingPathComponent("Resources")

/// Every L("...") in the code: the key is the English text itself.
func keysInCode() throws -> Set<String> {
    var keys: Set<String> = []
    let files = try FileManager.default.contentsOfDirectory(at: sources, includingPropertiesForKeys: nil)
    for file in files where file.pathExtension == "swift" {
        let text = try String(contentsOf: file, encoding: .utf8)
        var rest = Substring(text)
        while let start = rest.range(of: "L(\"") {
            rest = rest[start.upperBound...]
            guard let end = rest.firstIndex(of: "\"") else { break }
            keys.insert(String(rest[..<end]))
            rest = rest[end...]
        }
    }
    return keys
}

/// The keys on the left of a Localizable.strings file.
func keysInStrings(at url: URL) throws -> Set<String> {
    let data = try Data(contentsOf: url)
    let plist = try PropertyListSerialization.propertyList(from: data, format: nil)
    guard let strings = plist as? [String: String] else {
        throw CocoaError(.propertyListReadCorrupt)
    }
    return Set(strings.keys)
}

let wanted: Set<String>
do {
    wanted = try keysInCode()
} catch {
    print("Could not read localization keys in \(sources.path): \(error.localizedDescription)")
    exit(1)
}
guard !wanted.isEmpty else {
    print("No localization keys found in \(sources.path)")
    exit(1)
}

let languages = ((try? FileManager.default.contentsOfDirectory(at: resources, includingPropertiesForKeys: nil)) ?? [])
    .filter { $0.pathExtension == "lproj" }
    .sorted { $0.lastPathComponent < $1.lastPathComponent }

guard !languages.isEmpty else {
    print("No .lproj folders in \(resources.path)")
    exit(1)
}

var failed = false
for language in languages {
    let file = language.appendingPathComponent("Localizable.strings")
    let have: Set<String>
    do {
        have = try keysInStrings(at: file)
    } catch {
        print("Could not read \(file.path): \(error.localizedDescription)")
        failed = true
        continue
    }
    let missing = wanted.subtracting(have).sorted()
    let extra = have.subtracting(wanted).sorted()
    let name = language.deletingPathExtension().lastPathComponent
    if missing.isEmpty && extra.isEmpty {
        print("\(name): \(have.count) strings, all good")
    } else {
        failed = true
        print("\(name):")
        for key in missing { print("  missing: \(key)") }
        for key in extra { print("  no longer used: \(key)") }
    }
}

exit(failed ? 1 : 0)
