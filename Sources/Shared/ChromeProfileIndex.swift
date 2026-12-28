import Foundation
import Darwin

public enum ChromeProfileIndexError: LocalizedError {
    case blocked
    case missing
    case unreadable
    case invalid
    case noProfiles

    public var errorDescription: String? {
        switch self {
        case .blocked: return "macOS blocked access to Chrome’s profile list."
        case .missing: return "Chrome’s Local State file is missing. Open your Chrome profile, then click Refresh."
        case .unreadable: return "Chrome’s Local State file couldn’t be read."
        case .invalid: return "This file doesn’t contain a Chrome profile list. Choose Chrome’s Local State file."
        case .noProfiles: return "Chrome’s profile list contains no regular profiles."
        }
    }
}

public enum ChromeProfileIndex {
    public static func read(from url: URL) throws -> [Profile] {
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw classify(error as NSError)
        }
        let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        let profile = root?["profile"] as? [String: Any]
        guard let cache = profile?["info_cache"] as? [String: Any] else {
            throw ChromeProfileIndexError.invalid
        }
        let profiles: [Profile] = cache.compactMap { directory, entry in
            guard Profile.isDirectoryID(directory),
                  let metadata = entry as? [String: Any],
                  metadata["is_omitted_from_profile_list"] as? Bool != true else { return nil }
            let name = (metadata["name"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return Profile(directory: directory, name: name.isEmpty ? directory : name)
        }.sorted { $0.directory.localizedStandardCompare($1.directory) == .orderedAscending }
        guard !profiles.isEmpty else { throw ChromeProfileIndexError.noProfiles }
        return profiles
    }

    private static func classify(_ error: NSError) -> ChromeProfileIndexError {
        if let underlying = error.userInfo[NSUnderlyingErrorKey] as? NSError {
            let result = classify(underlying)
            if result != .unreadable { return result }
        }
        if error.domain == NSPOSIXErrorDomain {
            if error.code == Int(EPERM) || error.code == Int(EACCES) { return .blocked }
            if error.code == Int(ENOENT) { return .missing }
        }
        if error.domain == NSCocoaErrorDomain {
            if error.code == NSFileReadNoPermissionError { return .blocked }
            if error.code == NSFileReadNoSuchFileError { return .missing }
        }
        return .unreadable
    }
}
