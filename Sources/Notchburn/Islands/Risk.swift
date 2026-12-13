import Foundation

/// How risky an agent's tool call is, with a one-line plain-English explanation.
/// Runs entirely on this Mac with fixed rules: instant, private and predictable.
/// It is advice, not a sandbox: unknown commands are rated "changes things", never "safe".
struct Risk: Equatable {
  enum Level: Int, Comparable {
    case safe, changes, danger
    static func < (a: Level, b: Level) -> Bool { a.rawValue < b.rawValue }
  }
  var level: Level
  var reason: String

  static func assess(tool: String, command: String?, file: String?, url: String?) -> Risk {
    switch tool {
    case "Bash": return shell(command ?? "")
    case "Read", "Glob", "Grep", "LS":
      if let file, let secret = secret(file) {
        return Risk(level: .danger, reason: "Reads \(secret)")
      }
      return Risk(level: .safe, reason: "Reads \(name(file) ?? "files") without changing anything")
    case "Edit", "MultiEdit", "Write", "NotebookEdit":
      if let file, let secret = secret(file) {
        return Risk(level: .danger, reason: "Changes \(secret)")
      }
      if let file, let system = systemPath(file) {
        return Risk(level: .danger, reason: "Changes \(system)")
      }
      let verb = tool == "Write" ? "Creates or overwrites" : "Edits"
      return Risk(level: .changes, reason: "\(verb) \(name(file) ?? "a file")")
    case "WebFetch":
      let host = url.flatMap { URL(string: $0)?.host } ?? "a web page"
      return Risk(level: .safe, reason: "Reads \(host) from the web")
    case "WebSearch": return Risk(level: .safe, reason: "Searches the web")
    default:
      return Risk(level: .changes, reason: "Uses \(tool)")
    }
  }

  // MARK: Shell commands

  /// Rates each step of a command line (split on ; && || | and newlines) and reports the
  /// riskiest, mentioning how many other steps there are.
  static func shell(_ line: String) -> Risk {
    let text = line.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.isEmpty else { return Risk(level: .changes, reason: "Runs a shell command") }
    // Whole-line patterns that only make sense across steps.
    if text.range(
      of: #"(curl|wget)\b[^|]*\|\s*(sudo\s+)?(sh|bash|zsh|python3?|node|ruby|perl)\b"#,
      options: .regularExpression) != nil
    {
      return Risk(level: .danger, reason: "Downloads a script from the internet and runs it")
    }
    if text.contains(":(){") || text.contains(":() {") {
      return Risk(level: .danger, reason: "Starts a fork bomb that can freeze your Mac")
    }
    let steps = split(text)
    var worst = Risk(level: .safe, reason: "")
    for step in steps {
      let risk = rate(step)
      if worst.reason.isEmpty || risk.level > worst.level { worst = risk }
    }
    if steps.count > 1 {
      worst.reason += " (and \(steps.count - 1) more step\(steps.count == 2 ? "" : "s"))"
    }
    if text.range(of: #"(^|[^<>&2])>\s*\S"#, options: .regularExpression) != nil,
      worst.level == .safe
    {
      worst = Risk(level: .changes, reason: "Writes command output to a file")
    }
    return worst
  }

  static func split(_ text: String) -> [String] {
    var parts: [String] = []
    var current = ""
    var quote: Character?
    var chars = Array(text)
    var i = 0
    func flush() {
      let t = current.trimmingCharacters(in: .whitespaces)
      if !t.isEmpty { parts.append(t) }
      current = ""
    }
    chars.append(" ")
    while i < chars.count - 1 {
      let c = chars[i]
      if let q = quote {
        current.append(c)
        if c == q { quote = nil }
      } else if c == "'" || c == "\"" {
        quote = c
        current.append(c)
      } else if c == ";" || c == "\n" || c == "|" || c == "&" {
        // && and || are one separator; a lone & runs in the background (also a separator).
        if (c == "&" || c == "|") && chars[i + 1] == c { i += 1 }
        if c == "&" && (current.hasSuffix(">") || current.hasSuffix("2")) {
          current.append(c)  // 2>&1, >&2: a redirection, not a separator
        } else {
          flush()
        }
      } else {
        current.append(c)
      }
      i += 1
    }
    flush()
    return parts
  }

  /// Splits one step into words, honouring simple quotes, and drops env assignments.
  static func words(_ step: String) -> [String] {
    var out: [String] = []
    var word = ""
    var quote: Character?
    for c in step {
      if let q = quote {
        if c == q { quote = nil } else { word.append(c) }
      } else if c == "'" || c == "\"" {
        quote = c
      } else if c == " " || c == "\t" {
        if !word.isEmpty { out.append(word) }
        word = ""
      } else {
        word.append(c)
      }
    }
    if !word.isEmpty { out.append(word) }
    while let first = out.first, first.contains("="), !first.hasPrefix("-"),
      first.range(of: #"^[A-Za-z_][A-Za-z0-9_]*="#, options: .regularExpression) != nil
    {
      out.removeFirst()
    }
    return out
  }

  static let readOnly: Set<String> = [
    "ls", "cat", "head", "tail", "less", "more", "grep", "rg", "ag", "fd", "find", "wc", "pwd",
    "echo", "printf", "which", "whereis", "type", "file", "stat", "du", "df", "tree", "date",
    "whoami", "uname", "env", "printenv", "sort", "uniq", "cut", "tr", "diff", "cmp", "jq", "yq",
    "basename", "dirname", "realpath", "true", "false", "test", "[", "sleep", "ps", "top",
    "uptime", "sw_vers", "xcodebuild", "otool", "nm", "lipo", "shasum", "md5", "sha256sum",
  ]

  // swiftlint:disable:next cyclomatic_complexity
  static func rate(_ step: String) -> Risk {
    var w = words(step)
    var elevated = false
    while let first = w.first,
      ["sudo", "doas", "time", "nice", "nohup", "exec", "command"].contains(first)
    {
      if first == "sudo" || first == "doas" { elevated = true }
      w.removeFirst()
      while let flag = w.first, flag.hasPrefix("-") { w.removeFirst() }
    }
    guard let cmd = w.first.map({ URL(fileURLWithPath: $0).lastPathComponent }) else {
      return Risk(level: .changes, reason: "Runs a shell command")
    }
    let args = Array(w.dropFirst())
    let flags = args.filter { $0.hasPrefix("-") }.joined()
    let targets = args.filter { !$0.hasPrefix("-") }
    func target() -> String { targets.first.map { "“\(short($0))”" } ?? "files" }
    if elevated {
      return Risk(level: .danger, reason: "Runs “\(cmd)” as administrator (sudo)")
    }
    switch cmd {
    case "rm", "rmdir", "trash", "unlink", "shred", "srm":
      let recursive = flags.contains("r") || flags.contains("R") || cmd == "rmdir"
      let wide = targets.contains {
        ["/", "~", "~/", "*", ".", "..", "./*", "$HOME", "/*"].contains($0)
      }
      if wide || targets.contains(where: { $0.hasPrefix("/") && !$0.hasPrefix("/tmp") }) {
        return Risk(
          level: .danger, reason: "Deletes \(target())\(recursive ? " and everything inside" : "")")
      }
      if let secretPath = targets.compactMap(secret).first {
        return Risk(level: .danger, reason: "Deletes \(secretPath)")
      }
      return Risk(
        level: recursive ? .danger : .changes,
        reason: recursive ? "Deletes \(target()) and everything inside it" : "Deletes \(target())")
    case "git":
      return git(args)
    case "chmod", "chown", "chgrp":
      if flags.contains("R") || args.contains("777") || args.contains("a+rwx") {
        return Risk(
          level: .danger, reason: "Changes who can access \(target()) (recursively or for everyone)"
        )
      }
      return Risk(level: .changes, reason: "Changes file permissions on \(target())")
    case "mkfs", "fdisk", "diskutil", "dd", "newfs_apfs", "csrutil", "nvram", "spctl",
      "systemsetup",
      "launchctl", "defaults", "pmset", "networksetup", "scutil", "tmutil", "kextload":
      return Risk(level: .danger, reason: "Changes system settings or disks with “\(cmd)”")
    case "kill", "killall", "pkill":
      return Risk(
        level: args.contains("-1") ? .danger : .changes, reason: "Stops running programs (\(cmd))")
    case "security":
      return Risk(level: .danger, reason: "Accesses your Keychain")
    case "curl", "wget", "http", "xh":
      if args.contains(where: {
        ["-d", "--data", "-F", "--form", "-T", "--upload-file", "-X"].contains($0)
      }) {
        return Risk(level: .danger, reason: "Sends data to \(host(in: args) ?? "a server")")
      }
      if args.contains(where: { ["-o", "-O", "--output"].contains($0) }) || cmd == "wget" {
        return Risk(
          level: .changes, reason: "Downloads a file from \(host(in: args) ?? "the internet")")
      }
      return Risk(level: .safe, reason: "Fetches \(host(in: args) ?? "a web page")")
    case "scp", "rsync", "sftp", "ftp", "nc", "ncat", "ssh":
      return Risk(level: .danger, reason: "Connects to or copies files to another machine (\(cmd))")
    case "npm", "pnpm", "yarn", "bun":
      return packages(cmd, args)
    case "pip", "pip3", "uv", "poetry", "gem", "cargo", "go", "brew", "port", "composer", "pod":
      return packages(cmd, args)
    case "docker", "podman", "kubectl", "terraform", "helm":
      if args.contains(where: {
        ["prune", "rm", "rmi", "delete", "destroy", "apply", "down"].contains($0)
      }) {
        return Risk(level: .danger, reason: "Removes or changes infrastructure with \(cmd)")
      }
      return Risk(
        level: .changes,
        reason: "Runs \(cmd) \(args.first ?? "")".trimmingCharacters(in: .whitespaces))
    case "mv", "cp", "ln", "mkdir", "touch", "tee", "install", "patch", "unzip", "tar", "ditto":
      if let secretPath = targets.compactMap(secret).first {
        return Risk(level: .danger, reason: "Changes \(secretPath)")
      }
      if let system = targets.compactMap(systemPath).first {
        return Risk(level: .danger, reason: "Changes \(system)")
      }
      let verbs = [
        "mv": "Moves or renames", "cp": "Copies", "ln": "Links", "mkdir": "Creates folder",
        "touch": "Creates or updates", "tee": "Writes to", "install": "Installs",
        "patch": "Patches",
        "unzip": "Unpacks", "tar": "Packs or unpacks", "ditto": "Copies",
      ]
      return Risk(level: .changes, reason: "\(verbs[cmd] ?? "Changes") \(target())")
    case "sed", "perl", "awk":
      if flags.contains("i") || args.contains("-pi") {
        return Risk(
          level: .changes,
          reason: "Edits \(targets.last.map { "“\(short($0))”" } ?? "files") in place")
      }
      return Risk(level: .safe, reason: "Transforms text with \(cmd)")
    case "swift", "xcodebuild", "make", "cmake", "ninja", "gradle", "mvn", "dotnet", "deno",
      "node", "python", "python3", "ruby", "tsc", "vite", "next", "jest", "vitest", "pytest",
      "mocha", "go-test", "bundle", "rake":
      let sub = args.first ?? ""
      if ["test", "build", "check", "lint", "--version", "-v", "typecheck"].contains(sub)
        || ["jest", "vitest", "pytest", "mocha", "tsc"].contains(cmd)
      {
        return Risk(
          level: .safe, reason: sub == "build" ? "Builds your project" : "Runs your checks or tests"
        )
      }
      if ["node", "python", "python3", "ruby", "deno"].contains(cmd) {
        if args.contains("-c") || args.contains("-e") {
          return Risk(level: .changes, reason: "Runs inline \(cmd) code")
        }
        return Risk(level: .changes, reason: "Runs the \(cmd) script \(target())")
      }
      return Risk(
        level: .changes, reason: "Runs \(cmd) \(sub)".trimmingCharacters(in: .whitespaces))
    case "open":
      return Risk(level: .changes, reason: "Opens \(target()) on your Mac")
    case "osascript", "shortcuts", "automator":
      return Risk(level: .danger, reason: "Controls other apps on your Mac (\(cmd))")
    case "eval", "source", ".", "sh", "bash", "zsh", "fish", "xargs", "exec":
      return Risk(level: .danger, reason: "Runs other commands indirectly (\(cmd))")
    case "crontab", "at":
      return Risk(level: .danger, reason: "Schedules commands to run later")
    default:
      if readOnly.contains(cmd) {
        if cmd == "find",
          args.contains(where: { ["-delete", "-exec", "-execdir", "-ok"].contains($0) })
        {
          return Risk(level: .danger, reason: "Finds files and deletes or runs commands on them")
        }
        if let secretPath = targets.compactMap(secret).first,
          ["cat", "head", "tail", "less", "more", "grep", "rg"].contains(cmd)
        {
          return Risk(level: .danger, reason: "Reads \(secretPath)")
        }
        return Risk(level: .safe, reason: readOnlyReason(cmd, target()))
      }
      if cmd.hasPrefix("./") || cmd.hasSuffix(".sh") {
        return Risk(level: .changes, reason: "Runs the script “\(short(cmd))”")
      }
      return Risk(level: .changes, reason: "Runs “\(short(cmd))”")
    }
  }

  static func readOnlyReason(_ cmd: String, _ target: String) -> String {
    switch cmd {
    case "ls", "tree", "find", "fd": return "Lists files"
    case "cat", "head", "tail", "less", "more": return "Shows \(target)"
    case "grep", "rg", "ag": return "Searches inside files"
    case "echo", "printf": return "Prints text"
    case "diff", "cmp": return "Compares files"
    default: return "Looks something up with \(cmd), changing nothing"
    }
  }

  static func git(_ args: [String]) -> Risk {
    let sub = args.first ?? ""
    let rest = Array(args.dropFirst())
    switch sub {
    case "status", "diff", "log", "show", "blame",
      "branch" where rest.allSatisfy({ !$0.hasPrefix("-D") && $0 != "-d" }),
      "remote" where rest.isEmpty || rest == ["-v"], "fetch", "ls-files", "rev-parse", "describe",
      "shortlog", "grep":
      return Risk(level: .safe, reason: "Reads your git history, changing nothing")
    case "push":
      if rest.contains(where: {
        ["--force", "-f", "--force-with-lease", "--mirror", "--delete", "-d"].contains($0)
          || $0.hasPrefix("+") || $0.hasPrefix(":")
      }) {
        return Risk(
          level: .danger, reason: "Force-pushes or deletes on the remote, rewriting shared history")
      }
      return Risk(
        level: .danger, reason: "Pushes commits to \(rest.first ?? "the remote") for others to see")
    case "reset":
      if rest.contains("--hard") {
        return Risk(
          level: .danger, reason: "Throws away all uncommitted changes (git reset --hard)")
      }
      return Risk(level: .changes, reason: "Moves the current branch (git reset)")
    case "clean":
      return Risk(level: .danger, reason: "Permanently deletes untracked files (git clean)")
    case "checkout", "restore", "switch":
      if rest.contains(".") || rest.contains("--") || rest.contains("-f")
        || rest.contains("--force")
      {
        return Risk(level: .danger, reason: "Discards uncommitted changes to files")
      }
      return Risk(level: .changes, reason: "Switches branch or restores files")
    case "branch":
      return Risk(level: .danger, reason: "Deletes a branch")
    case "rebase", "filter-branch", "filter-repo", "reflog", "gc", "prune", "update-ref":
      return Risk(level: .danger, reason: "Rewrites git history (\(sub))")
    case "stash":
      return Risk(
        level: rest.first == "drop" || rest.first == "clear" ? .danger : .changes,
        reason: rest.first == "drop" || rest.first == "clear"
          ? "Deletes stashed work" : "Stashes your uncommitted changes")
    case "commit": return Risk(level: .changes, reason: "Commits staged changes")
    case "add": return Risk(level: .changes, reason: "Stages files for commit")
    case "merge", "cherry-pick", "revert", "pull", "am", "apply":
      return Risk(level: .changes, reason: "Changes your working tree (git \(sub))")
    case "config":
      return Risk(
        level: rest.contains("--global") || rest.contains("--system") ? .danger : .changes,
        reason: "Changes git settings")
    default:
      return Risk(level: .changes, reason: "Runs git \(sub)".trimmingCharacters(in: .whitespaces))
    }
  }

  static func packages(_ cmd: String, _ args: [String]) -> Risk {
    let sub = args.first ?? ""
    let names = args.dropFirst().filter { !$0.hasPrefix("-") }
    let list = names.prefix(3).joined(separator: ", ") + (names.count > 3 ? "…" : "")
    switch sub {
    case "test", "t", "run", "lint", "build", "check", "fmt", "format", "list", "ls", "outdated",
      "info", "show", "view", "search", "why", "audit", "--version", "-v", "doctor", "tree":
      if sub == "run" {
        let script = names.first ?? ""
        let safe = ["test", "lint", "build", "typecheck", "check", "format", "fmt"].contains {
          script.contains($0)
        }
        return Risk(level: safe ? .safe : .changes, reason: "Runs the “\(script)” script")
      }
      return Risk(
        level: .safe, reason: sub == "build" ? "Builds your project" : "Runs \(cmd) \(sub)")
    case "install", "i", "add", "get", "update", "upgrade", "up":
      if args.contains(where: { $0 == "-g" || $0 == "--global" }) || cmd == "brew" {
        return Risk(
          level: .danger,
          reason: list.isEmpty
            ? "Installs software on your whole Mac" : "Installs \(list) on your whole Mac")
      }
      return Risk(
        level: .changes,
        reason: list.isEmpty
          ? "Installs your project’s dependencies" : "Adds \(list) to your project")
    case "uninstall", "remove", "rm", "un":
      return Risk(level: .changes, reason: list.isEmpty ? "Removes packages" : "Removes \(list)")
    case "publish", "push", "login", "adduser", "token", "owner", "deprecate", "unpublish", "yank":
      return Risk(
        level: .danger, reason: "Publishes or changes packages on the internet (\(cmd) \(sub))")
    case "exec", "x", "dlx", "npx":
      return Risk(level: .changes, reason: "Downloads and runs a package (\(names.first ?? cmd))")
    default:
      return Risk(
        level: .changes, reason: "Runs \(cmd) \(sub)".trimmingCharacters(in: .whitespaces))
    }
  }

  // MARK: Paths

  /// Names a secrets file in plain English, if the path is one.
  static func secret(_ path: String) -> String? {
    let p = path.lowercased()
    let name = URL(fileURLWithPath: p).lastPathComponent
    if p.contains("/.ssh/") || p.hasPrefix("~/.ssh") || p.hasPrefix(".ssh/") {
      return "your SSH keys"
    }
    if name == ".env"
      || name.hasPrefix(".env.") && !name.hasSuffix(".example") && !name.hasSuffix(".sample")
    {
      return "your secrets file (\(name))"
    }
    if p.contains("/.aws/") || p.contains("/.gnupg/") || p.contains("/.kube/config")
      || p.contains("/.docker/config")
      || name == ".netrc" || name == ".npmrc" || name == ".pypirc" || name.hasSuffix(".pem")
      || name.hasSuffix(".p12") || name.hasSuffix(".key") || name == "id_rsa"
      || name == "id_ed25519"
      || p.contains("keychain") || name == "credentials" || name == "credentials.json"
    {
      return "a credentials file (\(name))"
    }
    return nil
  }
  /// Names a system or shell-startup location, if the path is one.
  static func systemPath(_ path: String) -> String? {
    let p = path.lowercased()
    let name = URL(fileURLWithPath: p).lastPathComponent
    if [".zshrc", ".bashrc", ".bash_profile", ".profile", ".zprofile", ".zshenv", "config.fish"]
      .contains(name)
    {
      return "your shell startup file (\(name))"
    }
    if p.contains("/launchagents/") || p.contains("/launchdaemons/") {
      return "a program that starts at login"
    }
    if p.hasPrefix("/etc/") || p.hasPrefix("/system/") || p.hasPrefix("/usr/")
      || p.hasPrefix("/library/")
      || p.hasPrefix("/private/") || p.hasPrefix("/bin/") || p.hasPrefix("/sbin/")
    {
      return "a system file (\(short(path)))"
    }
    if p.contains("/.git/") { return "git’s internal files" }
    if p.contains("/.claude/") { return "Claude Code’s own settings" }
    return nil
  }
  static func host(in args: [String]) -> String? {
    args.lazy.compactMap { URL(string: $0)?.host }.first
  }
  static func name(_ path: String?) -> String? {
    path.map { "“\(URL(fileURLWithPath: $0).lastPathComponent)”" }
  }
  static func short(_ s: String) -> String { s.count > 40 ? String(s.prefix(37)) + "…" : s }
}
