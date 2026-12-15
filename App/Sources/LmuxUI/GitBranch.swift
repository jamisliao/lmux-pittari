import Foundation

/// Cheap branch lookup: walk up from `cwd` to the first `.git`, read its HEAD.
/// No `git` process, no polling; callers refresh on cwd/title changes.
enum GitBranch {
    struct RepoInfo: Equatable {
        let branch: String?
        let isDetached: Bool
        let worktreeName: String?
    }

    static func read(cwd: String) -> String? {
        readStatus(cwd: cwd)?.name
    }

    static func readWorktreeName(cwd: String) -> String? {
        readInfo(cwd: cwd).worktreeName
    }

    static func readInfo(cwd: String) -> RepoInfo {
        var dir = URL(fileURLWithPath: cwd).standardizedFileURL
        let fm = FileManager.default
        for _ in 0..<64 {
            let dotgit = dir.appendingPathComponent(".git")
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: dotgit.path, isDirectory: &isDir) {
                var gitDir = dotgit
                var worktreeName: String?
                if !isDir.boolValue {
                    // Worktree / submodule: ".git" is a file "gitdir: <path>".
                    guard let s = try? String(contentsOf: dotgit, encoding: .utf8),
                          let line = s.split(whereSeparator: \.isNewline).first,
                          line.hasPrefix("gitdir:") else {
                        return RepoInfo(branch: nil, isDetached: false, worktreeName: nil)
                    }
                    let p = line.dropFirst("gitdir:".count).trimmingCharacters(in: .whitespaces)
                    gitDir = (p.hasPrefix("/") ? URL(fileURLWithPath: p) : dir.appendingPathComponent(p)).standardizedFileURL
                    // Linked worktree gitdir lives under "<main>/.git/worktrees/<name>" (submodules use "modules").
                    if gitDir.deletingLastPathComponent().lastPathComponent == "worktrees" {
                        let folder = dir.lastPathComponent
                        worktreeName = folder.isEmpty ? gitDir.lastPathComponent : folder
                    }
                }
                let head = parseHEADStatus(try? String(contentsOf: gitDir.appendingPathComponent("HEAD"), encoding: .utf8))
                return RepoInfo(branch: head?.name, isDetached: head?.isDetached ?? false, worktreeName: worktreeName)
            }
            let parent = dir.deletingLastPathComponent()
            if parent.path == dir.path { return RepoInfo(branch: nil, isDetached: false, worktreeName: nil) }
            dir = parent
        }
        return RepoInfo(branch: nil, isDetached: false, worktreeName: nil)
    }

    static func readStatus(cwd: String) -> (name: String, isDetached: Bool)? {
        let info = readInfo(cwd: cwd)
        guard let name = info.branch else { return nil }
        return (name, info.isDetached)
    }

    static func parseHEAD(_ text: String?) -> String? {
        parseHEADStatus(text)?.name
    }

    static func parseHEADStatus(_ text: String?) -> (name: String, isDetached: Bool)? {
        guard let head = text?.trimmingCharacters(in: .whitespacesAndNewlines), !head.isEmpty else { return nil }
        if head.hasPrefix("ref:") {
            let ref = head.dropFirst(4).trimmingCharacters(in: .whitespaces)
            let name = ref.hasPrefix("refs/heads/") ? String(ref.dropFirst("refs/heads/".count)) : ref
            return (name, false)
        }
        return (String(head.prefix(7)), true)  // detached
    }
}

/// `~/x/y` for display.
func abbreviateHome(_ path: String) -> String {
    let home = NSHomeDirectory()
    if path == home { return "~" }
    if path.hasPrefix(home + "/") { return "~" + path.dropFirst(home.count) }
    return path
}

/// `~/Desktop/workspace/lmux` -> `~/…/lmux`: the first and last components of a deep path.
func compactPath(_ path: String) -> String {
    let parts = path.split(separator: "/", omittingEmptySubsequences: false)
    guard parts.count > 3 else { return path }
    return "\(parts[0])/…/\(parts[parts.count - 1])"
}
