import Diagnostics
import Foundation
import GitKit
import ReviewStore

/// A failure explained for the user (design plan §4.8, table "出错与降级处理"): what happened,
/// what to do next, and git's own words under "Details". `code` is the stable error code that
/// the log and the diagnostic report count.
public struct Problem: Hashable, Sendable, Identifiable {
    /// What the user can do about it; each becomes a button.
    public enum Action: Hashable, Sendable {
        /// Try the same thing again.
        case retry
        /// Settings > Git > git path.
        case chooseGit
        /// The guide that explains how to install git.
        case gitSetupGuide
        /// Puts `details` on the clipboard.
        case copyDetails
        /// Shows a file in the Finder, such as the index lock. It is never deleted.
        case showInFinder(URL)
        /// Choose the moved repository's new folder.
        case relocate(identity: String)
        case removeFromRecents(identity: String)
        /// System Settings > Privacy & Security > Files and Folders.
        case privacySettings
        /// Settings > Data, where backups are restored.
        case restoreBackup
    }

    public let code: String
    public var title: String
    public var message: String
    public var actions: [Action]
    /// The raw error, shown only when the user opens "Details".
    public var details: String

    public var id: String { code + "\u{1F}" + title }

    public init(code: String, title: String, message: String, actions: [Action] = [], details: String = "") {
        self.code = code; self.title = title; self.message = message; self.actions = actions; self.details = details
    }

    /// Problems shown as the git setup guide instead of an alert.
    public var isGitSetup: Bool { ["git.notFound", "git.versionTooOld", "git.launchFailed"].contains(code) }
}

/// A folder the app may not read (§4.8, "权限不足").
public struct AccessDenied: Error, Equatable, Sendable {
    public var path: String
    /// macOS privacy protection (Desktop, Documents, Downloads, removable volumes) refused it,
    /// rather than the file's own permissions.
    public var protectedByPrivacy: Bool

    /// Tries to list `url`; nil when it can be read. A folder that does not exist is not a
    /// permission problem.
    public static func check(_ url: URL) -> AccessDenied? {
        guard let dir = opendir(url.path) else {
            switch errno {
            case EPERM: return AccessDenied(path: url.path, protectedByPrivacy: true)
            case EACCES: return AccessDenied(path: url.path, protectedByPrivacy: isPrivacyProtected(url))
            default: return nil
            }
        }
        closedir(dir)
        return nil
    }

    /// Folders that macOS asks the user about before an app reads them.
    static func isPrivacyProtected(_ url: URL) -> Bool {
        let home = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.path
        let p = url.standardizedFileURL.path
        return ["Desktop", "Documents", "Downloads"].contains { p == "\(home)/\($0)" || p.hasPrefix("\(home)/\($0)/") }
            || p.hasPrefix("/Volumes/")
    }
}

/// A repository that is no longer where it was (§4.8, "仓库被移动或删除"). Its reviews are kept.
public struct RepositoryMissing: Error, Equatable, Sendable {
    public var path: String
    /// The recent-list entry, when the folder was opened before.
    public var identity: String?
}

/// Why the review database is open read-only (§4.8 "数据库损坏", §10b).
public enum DatabaseCondition: Equatable, Sendable {
    case damaged
    case newer
}

/// Turns errors into problems: the wording and actions of each row of the error table.
enum ProblemGuide {
    static func problem(for error: any Error, url: URL?, gitDir: URL? = nil) -> Problem {
        let details = String(describing: error)
        let name = url?.lastPathComponent ?? ""
        if let e = error as? AccessDenied {
            if e.protectedByPrivacy {
                return Problem(code: "fs.permissionDenied", title: L("Can't read this folder"),
                               message: L("macOS hasn't allowed ZoxDiffDesk to read %@. Allow it in System Settings > Privacy & Security > Files and Folders, then try again.", e.path),
                               actions: [.privacySettings, .retry], details: details)
            }
            return Problem(code: "fs.permissionDenied", title: L("Can't read this folder"),
                           message: L("You don't have permission to read %@.", e.path), details: details)
        }
        if let e = error as? RepositoryMissing {
            var actions: [Problem.Action] = []
            if let id = e.identity { actions = [.relocate(identity: id), .removeFromRecents(identity: id)] }
            return Problem(code: "repo.moved", title: L("The repository isn't there anymore"),
                           message: L("%@ was moved or deleted. Its reviews are kept; choose its new folder to open it again.", e.path),
                           actions: actions, details: details)
        }
        if let f = StoreFailure(error) { return problem(for: f, details: details) }
        if let s = error as? StagingError { return problem(for: s, details: details) }
        guard let g = error as? GitError else {
            return Problem(code: "app.unexpected", title: L("Something went wrong"), message: error.localizedDescription,
                           actions: [.copyDetails], details: details)
        }
        switch g {
        case .notFound:
            return Problem(code: g.code, title: L("git isn't installed"),
                           message: L("ZoxDiffDesk reads repositories with the git on your Mac. Install the Xcode command line tools or Homebrew's git, or choose a git in Settings."),
                           actions: [.gitSetupGuide, .chooseGit], details: details)
        case .versionTooOld(let found, let required):
            return Problem(code: g.code, title: L("git %@ is too old", "\(found)"),
                           message: L("ZoxDiffDesk needs git %@ or later; older versions print output it can't read reliably, so the repository was not opened.", "\(required)"),
                           actions: [.gitSetupGuide, .chooseGit], details: details)
        case .launchFailed:
            return Problem(code: g.code, title: L("Can't start git"),
                           message: L("The git that was found could not be started. Choose another one in Settings."),
                           actions: [.gitSetupGuide, .chooseGit], details: details)
        case .notARepository:
            return Problem(code: g.code, title: L("Not a git repository"),
                           message: L("“%@” is not a git repository.", name), details: details)
        case .dubiousOwnership:
            return Problem(code: g.code, title: L("This repository belongs to another user"),
                           message: L("git refuses to read %@ because another user owns it. You can trust it for this session only; nothing is written to your git configuration.", url?.path ?? ""),
                           actions: [.retry], details: details)
        case .indexLocked:
            var actions: [Problem.Action] = [.retry]
            if let gitDir { actions.append(.showInFinder(IndexLock.file(gitDir: gitDir))) }
            return Problem(code: g.code, title: L("Another git process is using this repository"),
                           message: L("Its index is locked (index.lock). Wait for the other process to finish, then try again. ZoxDiffDesk never deletes the lock file."),
                           actions: actions, details: details)
        case .missingObject:
            return Problem(code: g.code, title: L("Some objects aren't in this clone"),
                           message: L("This is probably a partial clone. Run git fetch in Terminal to download them; ZoxDiffDesk never uses the network."),
                           actions: [.copyDetails], details: details)
        case .corrupt:
            return Problem(code: g.code, title: L("The repository data is damaged"),
                           message: L("git couldn't read an object. Run git fsck in Terminal to check the repository."),
                           actions: [.copyDetails], details: details)
        case .timedOut(let seconds):
            return Problem(code: g.code, title: L("git isn't responding"),
                           message: L("git printed nothing for %d seconds and was stopped. Nothing else was affected.", seconds),
                           actions: [.retry], details: details)
        case .failed, .invalidObjectID, .badOutput:
            return Problem(code: g.code, title: L("git reported an error"), message: firstLine(g),
                           actions: [.copyDetails], details: details)
        }
    }

    static func problem(for failure: StoreFailure, details: String = "") -> Problem {
        switch failure {
        case .full:
            Problem(code: failure.code, title: L("Can't save"),
                    message: L("The disk is full. What you wrote stays here and is saved as soon as there is space again."),
                    actions: [.retry], details: details)
        case .busy:
            Problem(code: failure.code, title: L("Can't save"),
                    message: L("The review database is busy. What you wrote stays here and is saved again shortly."),
                    actions: [.retry], details: details)
        case .readOnly:
            Problem(code: failure.code, title: L("Can't save"),
                    message: L("Reviews are read-only until the review database is restored. What you wrote stays on screen but isn't saved."),
                    actions: [.restoreBackup], details: details)
        }
    }

    /// Staging refused a file (M2-05); nothing was written to the index.
    static func problem(for error: StagingError, details: String = "") -> Problem {
        switch error {
        case .changedSinceShown(let p):
            Problem(code: error.code, title: L("Nothing was changed"),
                    message: L("%@ changed after it was shown. The list was read again; look at the file, then try again.", p.description),
                    details: details)
        case .unmerged(let p):
            Problem(code: error.code, title: L("This file has a merge conflict"),
                    message: L("Resolve the conflict in %@ with your own tools first. ZoxDiffDesk doesn't stage or unstage conflicts.", p.description),
                    details: details)
        case .filterDisabled(let p, let driver):
            Problem(code: error.code, title: L("Can't stage in safe mode"),
                    message: L("%@ uses this repository's “%@” filter, which safe mode turns off, so it would be stored unfiltered. Trust the repository's filters to stage it, or use git in Terminal.", p.description, driver),
                    details: details)
        case .nestedRepository(let p):
            Problem(code: error.code, title: L("This folder is a repository of its own"),
                    message: L("Staging %@ would record it as a submodule. Use git in Terminal if that is what you want.", p.description),
                    details: details)
        case .unsupportedPath(let p):
            Problem(code: error.code, title: L("Can't stage this file"),
                    message: L("The name of %@ isn't valid UTF-8, so it can't be passed to git safely. Use git in Terminal.", p.description),
                    details: details)
        }
    }

    static func problem(for condition: DatabaseCondition, details: String = "") -> Problem {
        switch condition {
        case .damaged:
            Problem(code: "store.corrupt", title: L("The review database is damaged"),
                    message: L("Reviews are shown read-only. Restore the most recent backup in Settings > Data."),
                    actions: [.restoreBackup], details: details)
        case .newer:
            Problem(code: "store.newer", title: L("Reviews were saved by a newer version"),
                    message: L("This version shows them read-only so nothing is lost. Update ZoxDiffDesk to edit them."),
                    details: details)
        }
    }

    /// The first line of git's error output, without the "fatal: " prefix.
    static func firstLine(_ e: GitError) -> String {
        guard case .failed(_, let stderr, _) = e else { return e.description }
        var line = String(stderr.split(separator: "\n").first ?? "")
        for p in ["fatal: ", "error: "] where line.hasPrefix(p) { line.removeFirst(p.count) }
        return line.isEmpty ? e.description : line
    }
}
