import Foundation

/// How risky an agent's tool call is, with a one-line plain-English explanation.
/// Runs entirely on this Mac with fixed rules: instant, private and predictable.
///
/// It is advice, not a sandbox, and it is deliberately conservative: a command is only rated
/// SAFE when every part of it could be read and every step is known to change nothing.
/// Anything it can't fully read (substitutions, escapes, heredocs) is never SAFE, and is
/// also scanned piece by piece for dangerous commands hidden inside.
struct Risk: Equatable {
  enum Level: Int, Comparable {
    case safe, changes, danger
    static func < (a: Level, b: Level) -> Bool { a.rawValue < b.rawValue }
  }
  var level: Level
  var reason: String
  /// True when the command has parts that can't be read statically ($(…), escapes, …).
  /// Such commands are never offered "Always allow".
  var opaque = false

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

  static func shell(_ line: String) -> Risk {
    let text = line.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.isEmpty else { return Risk(level: .changes, reason: "Runs a shell command") }
    if text.range(
      of:
        #"(curl|wget)\b[^|]*\|\s*(sudo\s+)?(sh|bash|zsh|dash|fish|python3?|node|ruby|perl|php)\b"#,
      options: .regularExpression) != nil
      || text.range(
        of: #"base64\s+(-d|--decode|-D)[^|]*\|\s*(sh|bash|zsh)"#, options: .regularExpression)
        != nil
    {
      return Risk(level: .danger, reason: "Downloads or decodes a script and runs it")
    }
    if text.contains(":(){") || text.contains(":() {") {
      return Risk(level: .danger, reason: "Starts a fork bomb that can freeze your Mac")
    }
    var worst = Risk(level: .safe, reason: "")
    var steps: [String] = []
    if let parsed = split(text) {
      steps = parsed
      for step in steps {
        let risk = rate(step)
        if worst.reason.isEmpty || risk.level > worst.level { worst = risk }
      }
    } else {
      worst = Risk(
        level: .danger, reason: "Can’t read this command (unbalanced quotes)", opaque: true)
    }
    // Parts a simple reading can't see: rate every fragment between shell metacharacters,
    // so `echo $(rm -rf ~)` or an escaped-quote trick can't hide a dangerous command.
    if isOpaque(text) {
      worst.opaque = true
      for fragment in fragments(text) {
        let risk = rate(fragment)
        if risk.level > worst.level {
          worst = Risk(level: risk.level, reason: risk.reason, opaque: true)
        }
      }
      if worst.level == .safe {
        worst = Risk(
          level: .changes, reason: "Runs a command with hidden or computed parts", opaque: true)
      }
    }
    // Environment values ($TOKEN) in a network command can leak secrets to a server.
    if text.range(of: #"\$[A-Za-z_{]"#, options: .regularExpression) != nil,
      text.range(
        of:
          #"\b(curl|wget|http|https|xh|nc|ncat|ssh|scp|rsync|ftp|telnet|aria2c)\b|\bgit\b[^;|&]*\b(push|fetch|pull|clone|ls-remote)\b"#,
        options: .regularExpression) != nil
    {
      worst = Risk(
        level: .danger, reason: "Sends values from your environment to a server", opaque: true)
    }
    if steps.count > 1 {
      worst.reason += " (and \(steps.count - 1) more step\(steps.count == 2 ? "" : "s"))"
    }
    return worst
  }

  /// True when the line uses constructs whose effect can't be read from the words alone:
  /// substitutions, variables, escapes, heredocs or eval.
  static func isOpaque(_ text: String) -> Bool {
    ["`", "<(", ">(", "<<", "\\", "eval "].contains { text.contains($0) }
      || text.range(of: #"\$[A-Za-z_{('(]"#, options: .regularExpression) != nil
  }
  /// Every run of text between shell metacharacters, each rated as if it were a command.
  static func fragments(_ text: String) -> [String] {
    let breaks = CharacterSet(charactersIn: "$()`;&|<>{}\"'\\\n")
    return text.components(separatedBy: breaks).map { $0.trimmingCharacters(in: .whitespaces) }
      .filter { !$0.isEmpty }
  }

  /// Splits a command line into steps on ; && || | & and newlines, honouring quotes and
  /// backslash escapes. Returns nil when a quote is left open.
  static func split(_ text: String) -> [String]? {
    var parts: [String] = []
    var current = ""
    var quote: Character?
    let chars = Array(text) + [" "]
    var i = 0
    func flush() {
      let t = current.trimmingCharacters(in: .whitespaces)
      if !t.isEmpty { parts.append(t) }
      current = ""
    }
    while i < chars.count - 1 {
      let c = chars[i]
      if c == "\\" && quote != "'" {
        current.append(c)
        current.append(chars[i + 1])
        i += 2
        continue
      }
      if let q = quote {
        current.append(c)
        if c == q { quote = nil }
      } else if c == "'" || c == "\"" {
        quote = c
        current.append(c)
      } else if c == ";" || c == "\n" || c == "|" || c == "&" {
        let next = chars[i + 1]
        if c == "&" && next != "&"
          && (current.hasSuffix(">") || current.hasSuffix("<") || next == ">")
        {
          current.append(c)  // 2>&1, >&2, &>file: a redirection, not a separator
        } else {
          if (c == "&" || c == "|") && next == c { i += 1 }
          flush()
        }
      } else {
        current.append(c)
      }
      i += 1
    }
    if quote != nil { return nil }
    flush()
    return parts
  }

  /// Splits one step into words, honouring quotes and backslashes. Redirection operators
  /// (>, >>, >|, >&, 2>, &>) always become words of their own, even when written without
  /// spaces (`echo x>>~/.zshrc`).
  static func words(_ step: String) -> [String] {
    var out: [String] = []
    var word = ""
    var quote: Character?
    var escaped = false
    let chars = Array(step)
    var k = 0
    func flush() {
      if !word.isEmpty { out.append(word) }
      word = ""
    }
    while k < chars.count {
      let c = chars[k]
      if escaped {
        word.append(c)
        escaped = false
      } else if c == "\\" && quote != "'" {
        escaped = true
      } else if let q = quote {
        if c == q { quote = nil } else { word.append(c) }
      } else if c == "'" || c == "\"" {
        quote = c
      } else if c == " " || c == "\t" {
        flush()
      } else if c == ">" || c == "<" {
        // A bare fd number or & directly before the operator belongs to it (2>, &>).
        var op = (!word.isEmpty && word.allSatisfy(\.isNumber) || word == "&") ? word : ""
        if op.isEmpty { flush() } else { word = "" }
        op.append(c)
        while k + 1 < chars.count, [">", "|", "&"].contains(chars[k + 1]) {
          k += 1
          op.append(chars[k])
        }
        out.append(op)
      } else {
        word.append(c)
      }
      k += 1
    }
    flush()
    return out
  }
  static func isAssignment(_ word: String) -> Bool {
    word.range(of: #"^[A-Za-z_][A-Za-z0-9_]*="#, options: .regularExpression) != nil
  }
  /// Environment variables that change what a program runs or loads.
  static func dangerousEnv(_ assignment: String) -> Bool {
    let key = String(assignment.prefix { $0 != "=" }).uppercased()
    return key.hasPrefix("GIT_") || key.hasPrefix("DYLD_") || key.hasPrefix("LD_")
      || key.hasPrefix("NPM_CONFIG_") || key.hasPrefix("PYTHON") || key.hasPrefix("LESS")
      || [
        "PATH", "PAGER", "MANPAGER", "EDITOR", "VISUAL", "RIPGREP_CONFIG_PATH", "BASH_ENV", "ENV",
        "ZDOTDIR", "NODE_OPTIONS", "PERL5OPT", "PERL5LIB", "RUBYOPT", "RUBYLIB", "CURL_HOME",
        "WGETRC",
        "SSH_ASKPASS", "HOME", "PROMPT_COMMAND", "IFS", "SHELL", "XDG_CONFIG_HOME", "BROWSER",
        "DOCKER_HOST", "KUBECONFIG", "AWS_PROFILE",
      ].contains(key)
  }

  /// Commands that only read. Each is still checked for secret targets, output files,
  /// option flags that write or run programs, and unusual paths before it can be SAFE.
  static let readOnly: Set<String> = [
    "ls", "cat", "head", "tail", "less", "more", "grep", "rg", "ag", "fd", "find", "wc", "pwd",
    "echo", "printf", "which", "whereis", "type", "file", "stat", "du", "df", "tree", "date",
    "whoami", "uname", "printenv", "sort", "uniq", "cut", "tr", "diff", "cmp", "jq", "yq",
    "basename", "dirname", "realpath", "true", "false", "test", "[", "sleep", "ps", "uptime",
    "sw_vers", "otool", "nm", "lipo", "shasum", "md5", "sha256sum", "column", "nl", "rev",
  ]
  /// Shell keywords and grouping that can precede the real command.
  static let keywords: Set<String> = [
    "if", "then", "else", "elif", "fi", "for", "while", "until", "do", "done", "case", "esac",
    "function", "select", "in", "!", "{", "}", "(", ")", "((", "))", "[[", "]]", "coproc",
  ]
  /// Wrappers that run the command after them, with the options of each that take a value.
  static let wrappers: [String: Set<String>] = [
    "sudo": ["-u", "-g", "-h", "-p", "-C", "-U", "-r", "-t", "-T", "-D", "-R"],
    "doas": ["-u", "-C"], "time": [], "nice": ["-n"], "nohup": [], "exec": ["-a"],
    "command": [], "builtin": [], "env": ["-u", "-C", "-P", "--unset", "--chdir"],
    "timeout": ["-s", "-k", "--signal", "--kill-after"],
    "gtimeout": ["-s", "-k", "--signal", "--kill-after"],
    "caffeinate": ["-t", "-w"], "arch": [], "xcrun": ["--sdk", "--toolchain"], "stdbuf": [],
    "unbuffer": [], "chronic": [], "ionice": ["-c", "-n", "-p"],
    "taskpolicy": ["-c", "-t", "-l", "-b", "-p"],
  ]
  static let systemBins = [
    "/bin/", "/usr/bin/", "/sbin/", "/usr/sbin/", "/usr/local/bin/", "/opt/homebrew/bin/",
  ]

  static func rate(_ step: String) -> Risk {
    var w = words(step)
    var elevated = false
    var assignments: [String] = []
    // Strip shell keywords and grouping: `if …; then rm -rf ~; fi`, `( rm -rf ~ )`, `{ …; }`.
    func unwrapSyntax() {
      while let first = w.first {
        if keywords.contains(first) {
          w.removeFirst()
        } else if let c = first.first, "({!".contains(c) {
          w[0] = String(first.drop { "({!".contains($0) })
          if w[0].isEmpty { w.removeFirst() }
        } else {
          break
        }
      }
      if let last = w.last, last.hasSuffix(")") || last.hasSuffix("}") {
        w[w.count - 1] = String(last.reversed().drop { ")}".contains($0) }.reversed())
        if w.last?.isEmpty == true { w.removeLast() }
      }
    }
    unwrapSyntax()
    // Unwrap `sudo`, `env X=1`, `nice -n 5`, `timeout 30`, `exec -a name` … and leading X=1.
    while true {
      while let first = w.first, isAssignment(first) {
        assignments.append(first)
        w.removeFirst()
      }
      guard let first = w.first.map({ $0.hasPrefix("\\") ? String($0.dropFirst()) : $0 }),
        let valued = wrappers[URL(fileURLWithPath: first).lastPathComponent]
      else { break }
      let wrapper = URL(fileURLWithPath: first).lastPathComponent
      if wrapper == "sudo" || wrapper == "doas" { elevated = true }
      w.removeFirst()
      while let next = w.first,
        next.hasPrefix("-") || isAssignment(next)
          || ["timeout", "gtimeout"].contains(wrapper) && next.first?.isNumber == true
      {
        if wrapper == "env" && (next.hasPrefix("-S") || next.hasPrefix("--split-string")) {
          return Risk(level: .danger, reason: "Runs a command hidden in an env -S string")
        }
        w.removeFirst()
        if isAssignment(next) { assignments.append(next) }
        if valued.contains(next), !w.isEmpty { w.removeFirst() }
        if next == "--" { break }
      }
      if wrapper == "env" && w.isEmpty && assignments.isEmpty {
        return Risk(level: .safe, reason: "Lists environment variables")
      }
      unwrapSyntax()
    }
    if let bad = assignments.first(where: dangerousEnv) {
      return Risk(
        level: .danger,
        reason: "Changes how programs run with \(short(String(bad.prefix { $0 != "=" })))")
    }
    guard var word = w.first else {
      return Risk(level: .changes, reason: "Sets shell variables")
    }
    if word.hasPrefix("\\") { word.removeFirst() }
    let cmd = URL(fileURLWithPath: word).lastPathComponent
    // A program run by path is only "the real ls" when it lives in a system folder.
    let pathCommand =
      word.contains("/")
      && !systemBins.contains { word.hasPrefix($0) && !word.dropFirst($0.count).contains("/") }
    let args = Array(w.dropFirst())
    let flags = args.filter { $0.hasPrefix("-") }.joined()
    let targets = args.filter { !$0.hasPrefix("-") && !$0.hasPrefix(">") && !$0.hasPrefix("<") }
    func target() -> String { targets.first.map { "“\(short($0))”" } ?? "files" }
    if elevated {
      return Risk(level: .danger, reason: "Runs “\(cmd)” as administrator (sudo)")
    }
    // Output redirections: `> file`, `>> file`, `>| file`, `>& file`, `2> file`, `&> file`.
    var writes: [String] = []
    for (k, op) in w.enumerated()
    where k + 1 < w.count
      && op.range(of: #"^(\d*|&)>(>|\||&)?$"#, options: .regularExpression) != nil
    {
      let target = w[k + 1]
      if !(op.hasSuffix("&") && (target.allSatisfy(\.isNumber) || target == "-")) {
        writes.append(target)
      }
    }
    writes.removeAll { $0 == "/dev/null" || $0 == "/dev/stderr" || $0 == "/dev/stdout" }
    if let secretPath = writes.compactMap(secret).first {
      return Risk(level: .danger, reason: "Writes into \(secretPath)")
    }
    if let system = writes.compactMap(systemPath).first {
      return Risk(level: .danger, reason: "Writes into \(system)")
    }
    var base = rateCommand(cmd, args: args, flags: flags, targets: targets, target: target())
    if !writes.isEmpty && base.level == .safe {
      base = Risk(level: .changes, reason: "Writes output to “\(short(writes[0]))”")
    }
    // SAFE certification: anything unusual about the step means it isn't verifiably safe.
    if base.level == .safe && !assignments.isEmpty {
      return Risk(level: .changes, reason: "Runs \(cmd) with custom environment settings")
    }
    if base.level == .safe && pathCommand {
      return Risk(level: .changes, reason: "Runs the program “\(short(word))”")
    }
    return base
  }

  /// Options of read-only tools that write files or run other programs.
  static func riskyReadFlags(_ cmd: String, _ args: [String]) -> Risk? {
    func value(after pattern: String) -> String? {
      guard
        let k = args.firstIndex(where: { $0.range(of: pattern, options: .regularExpression) != nil }
        )
      else { return nil }
      if let eq = args[k].firstIndex(of: "=") {
        return String(args[k][args[k].index(after: eq)...])
      }
      return k + 1 < args.count ? args[k + 1] : ""
    }
    func writing(_ path: String?, _ what: String) -> Risk {
      if let path, let s = secret(path) { return Risk(level: .danger, reason: "Overwrites \(s)") }
      if let path, let s = systemPath(path) {
        return Risk(level: .danger, reason: "Overwrites \(s)")
      }
      return Risk(level: .changes, reason: what)
    }
    switch cmd {
    case "fd":
      if args.contains(where: { ["-x", "-X"].contains($0) || $0.hasPrefix("--exec") }) {
        return Risk(level: .danger, reason: "Runs a command on every file it finds")
      }
    case "rg", "ag":
      if args.contains(where: { $0.hasPrefix("--pre") }) {
        return Risk(level: .danger, reason: "Runs a program on every file it searches")
      }
    case "sort":
      if let k = args.firstIndex(where: {
        $0.range(of: #"^(-[A-Za-z]*o|--output)"#, options: .regularExpression) != nil
      }) {
        let flag = args[k]
        let attached =
          flag.hasPrefix("--output=")
          ? String(flag.dropFirst(9))
          : flag.hasPrefix("--") ? "" : String(flag.drop { $0 != "o" }.dropFirst())
        let path = attached.isEmpty ? (k + 1 < args.count ? args[k + 1] : "") : attached
        return writing(path, "Sorts into “\(short(path))”")
      }
    case "tree":
      if let path = value(after: #"^-o$"#) {
        return writing(path, "Writes a file listing to “\(short(path))”")
      }
    case "yq":
      if args.contains(where: {
        $0 == "--inplace" || $0.range(of: #"^-[A-Za-z]*i"#, options: .regularExpression) != nil
      }) {
        let file = args.last(where: { !$0.hasPrefix("-") })
        return writing(file, "Edits “\(short(file ?? "a file"))” in place")
      }
    case "lipo":
      if args.contains(where: {
        ["-create", "-output", "-replace", "-remove", "-extract", "-thin"].contains($0)
      }) {
        return writing(value(after: #"^-output$"#), "Writes a binary with lipo")
      }
    case "uniq":
      let files = args.filter { !$0.hasPrefix("-") }
      if files.count > 1 { return writing(files[1], "Writes “\(short(files[1]))”") }
    case "find":
      if args.contains(where: {
        [
          "-delete", "-exec", "-execdir", "-ok", "-okdir", "-fprint", "-fprint0", "-fprintf",
          "-fls",
        ].contains($0)
      }) {
        return Risk(
          level: .danger, reason: "Finds files and deletes, writes or runs commands on them")
      }
    default: break
    }
    return nil
  }

  static func rateCommand(
    _ cmd: String, args: [String], flags: String, targets: [String], target: String
  ) -> Risk {
    switch cmd {
    case "rm", "rmdir", "trash", "unlink", "shred", "srm":
      let recursive =
        flags.contains("r") || flags.contains("R") || cmd == "rmdir"
        || args.contains("--recursive")
      let wide = targets.contains {
        ["/", "~", "~/", "*", ".", "..", "./*", "$HOME", "/*", "~/*"].contains($0)
      }
      if wide || targets.contains(where: { $0.hasPrefix("/") && !$0.hasPrefix("/tmp") }) {
        return Risk(
          level: .danger, reason: "Deletes \(target)\(recursive ? " and everything inside" : "")")
      }
      if let secretPath = targets.compactMap(secret).first {
        return Risk(level: .danger, reason: "Deletes \(secretPath)")
      }
      return Risk(
        level: recursive ? .danger : .changes,
        reason: recursive ? "Deletes \(target) and everything inside it" : "Deletes \(target)")
    case "git":
      return git(args)
    case "chmod", "chown", "chgrp", "xattr":
      if flags.contains("R") || args.contains("777") || args.contains("a+rwx") || cmd == "xattr" {
        return Risk(
          level: .danger,
          reason:
            "Changes who can access \(target) (recursively, for everyone, or Gatekeeper flags)")
      }
      return Risk(level: .changes, reason: "Changes file permissions on \(target)")
    case "mkfs", "fdisk", "diskutil", "dd", "newfs_apfs", "csrutil", "nvram", "spctl",
      "systemsetup",
      "launchctl", "defaults", "pmset", "networksetup", "scutil", "tmutil", "kextload", "dscl",
      "sysctl", "codesign", "installer", "softwareupdate", "profiles":
      return Risk(level: .danger, reason: "Changes system settings or disks with “\(cmd)”")
    case "kill", "killall", "pkill":
      return Risk(
        level: args.contains("-1") ? .danger : .changes, reason: "Stops running programs (\(cmd))")
    case "security", "osascript", "shortcuts", "automator":
      return Risk(
        level: .danger,
        reason: cmd == "security"
          ? "Accesses your Keychain" : "Controls other apps on your Mac (\(cmd))")
    case "curl", "wget", "http", "https", "xh", "aria2c":
      let host = host(in: args) ?? "a server"
      if let secretPath = args.map({ uploadPath($0) }).compactMap(secret).first {
        return Risk(level: .danger, reason: "Uploads \(secretPath) to \(host)")
      }
      if args.contains(where: {
        $0 == "-K" || $0.hasPrefix("--config") || $0.hasPrefix("-K") || $0 == "-i" && cmd == "wget"
      }) {
        return Risk(level: .danger, reason: "Reads a config or URL file that can upload data")
      }
      if ["http", "https", "xh"].contains(cmd),
        let method = args.first(where: { !$0.hasPrefix("-") }),
        ["POST", "PUT", "PATCH", "DELETE"].contains(method.uppercased())
      {
        return Risk(level: .danger, reason: "Sends data to \(host)")
      }
      // -o / -O, also inside clusters like -fsSLo: check where the download goes.
      if let k = args.firstIndex(where: {
        $0.range(of: #"^-[A-Za-z]*o$"#, options: .regularExpression) != nil || $0 == "--output"
      }),
        k + 1 < args.count
      {
        let out = args[k + 1]
        if let s = secret(out) ?? systemPath(out) {
          return Risk(level: .danger, reason: "Overwrites \(s) with a download from \(host)")
        }
        return Risk(level: .changes, reason: "Downloads a file from \(host)")
      }
      let sends = args.contains {
        $0.range(
          of:
            #"^(-d|--data|--data-[a-z]+|--json|-F|--form|--form-string|-T|--upload-file|-X|--request|--post-(data|file)|--body-(data|file)|--method|-u|--user)"#,
          options: .regularExpression) != nil
          || $0.range(of: #"^-[A-Za-z]*[dFTXu]"#, options: .regularExpression) != nil
          || $0.hasPrefix("@")
      }
      if sends
        || ["http", "https", "xh"].contains(cmd)
          && args.contains(where: { $0.contains("=") || $0.contains(":=") })
      {
        return Risk(level: .danger, reason: "Sends data to \(host)")
      }
      if args.contains(where: {
        $0.hasPrefix("-o") || $0.hasPrefix("-O") || $0.hasPrefix("--output") || $0 == "-J"
          || $0.range(of: #"^-[A-Za-z]*[oO]"#, options: .regularExpression) != nil
      })
        || cmd == "wget" || cmd == "aria2c"
      {
        return Risk(level: .changes, reason: "Downloads a file from \(host)")
      }
      return Risk(level: .safe, reason: "Fetches \(host)")
    case "scp", "rsync", "sftp", "ftp", "nc", "ncat", "netcat", "ssh", "socat", "telnet":
      return Risk(level: .danger, reason: "Connects to or copies files to another machine (\(cmd))")
    case "npm", "pnpm", "yarn", "bun":
      return packages(cmd, args)
    case "pip", "pip3", "uv", "poetry", "gem", "cargo", "go", "brew", "port", "composer", "pod",
      "pipx":
      return packages(cmd, args)
    case "npx", "bunx", "pnpx", "uvx":
      return Risk(level: .changes, reason: "Downloads and runs a package (\(targets.first ?? cmd))")
    case "docker", "podman", "kubectl", "terraform", "helm", "gcloud", "aws", "az", "vercel", "fly":
      if args.contains(where: {
        ["prune", "rm", "rmi", "delete", "destroy", "apply", "down", "deploy", "publish", "push"]
          .contains($0)
      }) {
        return Risk(
          level: .danger, reason: "Removes, deploys or changes infrastructure with \(cmd)")
      }
      return Risk(
        level: .changes,
        reason: "Runs \(cmd) \(args.first ?? "")".trimmingCharacters(in: .whitespaces))
    case "mv", "cp", "ln", "mkdir", "touch", "tee", "install", "patch", "unzip", "tar", "ditto",
      "truncate":
      if let secretPath = targets.compactMap(secret).first {
        return Risk(
          level: .danger,
          reason: cmd == "cp" || cmd == "ditto" || cmd == "tar"
            ? "Copies \(secretPath)" : "Changes \(secretPath)")
      }
      if let system = targets.compactMap(systemPath).first {
        return Risk(level: .danger, reason: "Changes \(system)")
      }
      let verbs = [
        "mv": "Moves or renames", "cp": "Copies", "ln": "Links", "mkdir": "Creates folder",
        "touch": "Creates or updates", "tee": "Writes to", "install": "Installs",
        "patch": "Patches",
        "unzip": "Unpacks", "tar": "Packs or unpacks", "ditto": "Copies", "truncate": "Empties",
      ]
      return Risk(level: .changes, reason: "\(verbs[cmd] ?? "Changes") \(target)")
    case "sed", "gsed", "awk", "gawk":
      let program = targets.first ?? ""
      if flags.contains("i") || args.contains("--in-place")
        || program.range(
          of: #"system\s*\(|getline|print[f]?\s*>|\|\s*""#, options: .regularExpression) != nil
        || cmd.hasSuffix("sed")
          && program.range(
            of: #"(^|[;\n}])\s*[wWe]\b|/[gip0-9]*[we]\b"#, options: .regularExpression) != nil
      {
        return Risk(level: .changes, reason: "Edits files or runs commands with \(cmd)")
      }
      return Risk(level: .safe, reason: "Transforms text with \(cmd)")
    case "node", "python", "python3", "ruby", "perl", "php", "deno", "bun-run", "osascript-js",
      "lua", "Rscript":
      if args.count == 1,
        ["--version", "-V"].contains(args[0]) || (args[0] == "-v" && cmd == "node")
      {
        return Risk(level: .safe, reason: "Shows the \(cmd) version")
      }
      if args.contains(where: { ["-c", "-e", "-E", "--eval", "-r", "-p"].contains($0) }) {
        return Risk(level: .changes, reason: "Runs inline \(cmd) code")
      }
      return Risk(level: .changes, reason: "Runs the \(cmd) script \(target)")
    case "swift", "xcodebuild", "make", "gmake", "cmake", "ninja", "gradle", "gradlew", "mvn",
      "dotnet",
      "tsc", "vite", "next", "jest", "vitest", "pytest", "mocha", "bundle", "rake", "swiftc",
      "clang":
      let sub = targets.first ?? ""
      if ["jest", "vitest", "pytest", "mocha", "tsc"].contains(cmd)
        || ["swift", "xcodebuild", "dotnet"].contains(cmd) && ["test", "build"].contains(sub)
          && args.count <= 3
      {
        return Risk(
          level: .safe, reason: sub == "build" ? "Builds your project" : "Runs your project’s tests"
        )
      }
      // make, gradle, rake… run whatever the project defines.
      return Risk(
        level: .changes, reason: "Runs \(cmd) \(sub)".trimmingCharacters(in: .whitespaces))
    case "open":
      return Risk(level: .changes, reason: "Opens \(target) on your Mac")
    case "eval", "source", ".", "sh", "bash", "zsh", "dash", "fish", "ksh", "csh", "xargs",
      "parallel":
      return Risk(level: .danger, reason: "Runs other commands indirectly (\(cmd))")
    case "crontab", "at", "batch":
      return Risk(level: .danger, reason: "Schedules commands to run later")
    default:
      if readOnly.contains(cmd) {
        if let risky = riskyReadFlags(cmd, args) { return risky }
        if let secretPath = args.map(uploadPath).compactMap(secret).first {
          return Risk(level: .danger, reason: "Reads \(secretPath)")
        }
        // A pattern like ~/.ss?/id_* or .en? can match secret files the literal text hides.
        let readers: Set<String> = [
          "cat", "head", "tail", "less", "more", "grep", "rg", "ag", "jq", "yq", "diff", "cmp",
          "sort", "uniq", "column", "nl", "rev", "cut", "strings", "shasum", "md5", "sha256sum",
          "file", "stat",
        ]
        if readers.contains(cmd),
          targets.contains(where: { t in
            t.contains(where: { "*?[".contains($0) })
              && (t.hasPrefix(".") || t.hasPrefix("~") || t.contains("/.") || t.contains("$"))
          })
        {
          return Risk(
            level: .danger, reason: "Reads files matched by a pattern that may include secrets")
        }
        let recursive =
          ["rg", "ag", "fd", "find", "du", "tree"].contains(cmd)
          || ["grep", "ls"].contains(cmd) && (flags.contains("r") || flags.contains("R"))
        if recursive,
          targets.contains(where: { ["~", "~/", "/", "$HOME", "${HOME}", "/Users"].contains($0) })
        {
          return Risk(level: .changes, reason: "Searches your whole home folder or disk")
        }
        return Risk(level: .safe, reason: readOnlyReason(cmd, target))
      }
      if cmd.hasSuffix(".sh") || cmd.hasSuffix(".py") || cmd.hasSuffix(".rb") {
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

  /// Git config keys that make later, harmless-looking git commands run programs.
  static func dangerousGitKey(_ key: String) -> Bool {
    key.lowercased().range(
      of:
        #"^(core\.|alias\.|include|.*\.helper$|.*credential|diff\.|filter\.|merge\..*\.driver|sequence\.editor|gpg\.|pager\.|remote\..*\.(uploadpack|receivepack|vcs|proxy)|uploadpack|receivepack|protocol\.|url\.|http\.|.*program$|.*command$)"#,
      options: .regularExpression) != nil
  }

  static func git(_ all: [String]) -> Risk {
    let risk = gitRating(all)
    let configured = all.contains {
      $0 == "-c" || $0.hasPrefix("--config-env")
        || $0.hasPrefix("-c") && $0.count > 2 && !$0.hasPrefix("--")
    }
    if risk.level == .safe && configured {
      return Risk(level: .changes, reason: "Runs git with custom settings")
    }
    return risk
  }

  static func gitRating(_ all: [String]) -> Risk {
    // Skip global options (`git -C dir`, `-c key=value`, `--git-dir=…`) to find the subcommand.
    var args = all
    var configs: [String] = []
    while let first = args.first, first.hasPrefix("-") {
      args.removeFirst()
      if first.hasPrefix("--exec-path=")
        || first == "--exec-path"
          && args.first.map({ !$0.hasPrefix("-") && $0 != "status" }) == true && args.count > 1
      {
        return Risk(
          level: .danger, reason: "Runs git with programs from another folder (--exec-path)")
      }
      if ["-C", "-c", "--git-dir", "--work-tree", "--namespace", "--config-env"].contains(first),
        let value = args.first
      {
        if first == "-c" || first == "--config-env" { configs.append(value) }
        args.removeFirst()
      } else if first.hasPrefix("--config-env=") {
        configs.append(String(first.dropFirst("--config-env=".count)))
      } else if first.hasPrefix("-c"), first.count > 2 {
        configs.append(String(first.dropFirst(2)))
      }
    }
    if let secretPath = all.map(uploadPath).compactMap(secret).first {
      return Risk(level: .danger, reason: "Reads \(secretPath) through git")
    }
    if let key = configs.first(where: {
      dangerousGitKey($0.split(separator: "=").first.map(String.init) ?? $0)
    }) {
      return Risk(
        level: .danger, reason: "Runs git with a setting that can execute programs (\(short(key)))")
    }
    let sub = args.first ?? ""
    let rest = Array(args.dropFirst())
    let runsPrograms = rest.contains {
      $0.hasPrefix("--upload-pack") || $0.hasPrefix("--receive-pack") || $0.hasPrefix("--exec")
        || $0 == "--ext-diff" || $0.hasPrefix("--output") || $0.hasPrefix("-o")
        || $0.hasPrefix("-O") || $0.hasPrefix("--open-files-in-pager") || $0.hasPrefix("--textconv")
    }
    switch sub {
    case "status", "diff", "log", "show", "blame", "fetch", "ls-files", "rev-parse", "describe",
      "shortlog", "grep", "ls-remote", "cat-file", "rev-list":
      if runsPrograms {
        return Risk(
          level: .danger, reason: "Runs git \(sub) with options that run programs or write files")
      }
      return Risk(
        level: .safe,
        reason: sub == "fetch"
          ? "Downloads new commits, changing no files" : "Reads your git history, changing nothing")
    case "remote" where rest.isEmpty || rest == ["-v"]:
      return Risk(level: .safe, reason: "Lists git remotes")
    case "branch":
      let deletes = rest.contains {
        ["-d", "-D", "--delete", "-M", "-m", "--move", "--force", "-f"].contains($0)
      }
      if deletes { return Risk(level: .danger, reason: "Deletes, renames or force-moves a branch") }
      return Risk(
        level: rest.filter { !$0.hasPrefix("-") }.isEmpty ? .safe : .changes,
        reason: rest.isEmpty ? "Lists branches" : "Creates a branch")
    case "push":
      if rest.contains(where: {
        ["--force", "-f", "--force-with-lease", "--mirror", "--delete", "-d", "--prune"].contains(
          $0)
          || $0.hasPrefix("+") || $0.hasPrefix(":") || $0.hasPrefix("--force")
      }) {
        return Risk(
          level: .danger, reason: "Force-pushes or deletes on the remote, rewriting shared history")
      }
      return Risk(
        level: .danger,
        reason:
          "Pushes commits to \(rest.first(where: { !$0.hasPrefix("-") }) ?? "the remote") for others to see"
      )
    case "reset":
      if rest.contains("--hard") || rest.contains("--merge") || rest.contains("--keep") {
        return Risk(level: .danger, reason: "Throws away uncommitted changes (git reset --hard)")
      }
      return Risk(level: .changes, reason: "Moves the current branch (git reset)")
    case "clean":
      return Risk(level: .danger, reason: "Permanently deletes untracked files (git clean)")
    case "checkout", "restore", "switch":
      if rest.contains(".") || rest.contains("--") || rest.contains("-f")
        || rest.contains("--force")
        || rest.contains("--discard-changes") || sub == "restore"
      {
        return Risk(level: .danger, reason: "Discards uncommitted changes to files")
      }
      return Risk(level: .changes, reason: "Switches branch")
    case "rebase", "filter-branch", "filter-repo", "reflog", "gc", "prune", "update-ref", "replace":
      return Risk(level: .danger, reason: "Rewrites or prunes git history (\(sub))")
    case "stash":
      let drops = ["drop", "clear"].contains(rest.first ?? "")
      return Risk(
        level: drops ? .danger : .changes,
        reason: drops ? "Deletes stashed work" : "Stashes your uncommitted changes")
    case "commit": return Risk(level: .changes, reason: "Commits staged changes")
    case "add": return Risk(level: .changes, reason: "Stages files for commit")
    case "merge", "cherry-pick", "revert", "pull", "am", "apply", "submodule", "clone", "worktree":
      return Risk(level: .changes, reason: "Changes your working tree (git \(sub))")
    case "config":
      if rest.contains(where: dangerousGitKey) || rest.contains("--global")
        || rest.contains("--system")
      {
        return Risk(
          level: .danger, reason: "Changes git settings that can run programs or affect every repo")
      }
      return Risk(
        level: rest.count <= 1 ? .safe : .changes,
        reason: rest.count <= 1 ? "Reads a git setting" : "Changes a git setting")
    default:
      return Risk(level: .changes, reason: "Runs git \(sub)".trimmingCharacters(in: .whitespaces))
    }
  }

  static func packages(_ cmd: String, _ args: [String]) -> Risk {
    let sub = args.first ?? ""
    let names = args.dropFirst().filter { !$0.hasPrefix("-") }
    let list = names.prefix(3).joined(separator: ", ") + (names.count > 3 ? "…" : "")
    let checks = ["test", "lint", "build", "typecheck", "check", "format", "fmt"]
    switch sub {
    case "test", "t", "lint", "build", "check", "fmt", "format", "typecheck":
      let extra = Array(args.dropFirst())
      if extra.contains(where: {
        $0.hasPrefix("-toolexec") || $0.hasPrefix("-exec") || $0.hasPrefix("--exec")
      }) {
        return Risk(level: .danger, reason: "Runs another program during the \(sub)")
      }
      if let k = extra.firstIndex(where: { $0 == "-o" || $0.hasPrefix("-o=") || $0 == "--out-dir" })
      {
        let out =
          extra[k].hasPrefix("-o=")
          ? String(extra[k].dropFirst(3)) : (k + 1 < extra.count ? extra[k + 1] : "")
        if let s = systemPath(out) ?? secret(out) {
          return Risk(level: .danger, reason: "Writes the build output into \(s)")
        }
        return Risk(level: .changes, reason: "Builds into “\(short(out))”")
      }
      if ["gem", "pod"].contains(cmd) || extra.count > 2 {
        return Risk(level: .changes, reason: "Runs \(cmd) \(sub) with options")
      }
      return Risk(
        level: .safe,
        reason: sub == "build" ? "Builds your project" : "Runs your project’s \(sub) script")
    case "audit" where args.contains("fix") || args.contains("--fix"):
      return Risk(
        level: .changes, reason: "Upgrades packages to fix vulnerabilities (\(cmd) audit fix)")
    case "list", "ls", "outdated", "info", "show", "view", "search", "why", "audit", "--version",
      "-v",
      "doctor", "tree":
      return Risk(level: .safe, reason: "Looks up packages (\(cmd) \(sub))")
    case "run", "run-script":
      let script = names.first ?? ""
      if ["go", "uv", "cargo", "poetry", "pipx"].contains(cmd) {
        let remote = script.contains("@") || script.contains("://") || script.hasPrefix("git+")
        return Risk(
          level: remote ? .danger : .changes,
          reason: remote
            ? "Downloads and runs code from \(short(script))" : "Runs \(cmd) \(short(script))")
      }
      let known = checks.contains { script == $0 || script.hasPrefix($0 + ":") }
      return Risk(level: known ? .safe : .changes, reason: "Runs the “\(short(script))” script")
    case "install", "i", "add", "get", "update", "upgrade", "up", "ci":
      if args.contains(where: { $0 == "-g" || $0 == "--global" || $0 == "--user" }) || cmd == "brew"
        || cmd == "pipx" || cmd == "gem" || (cmd == "go" && sub == "install")
      {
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
    case "publish", "push", "login", "adduser", "token", "owner", "deprecate", "unpublish", "yank",
      "release":
      return Risk(
        level: .danger, reason: "Publishes or changes packages on the internet (\(cmd) \(sub))")
    case "exec", "x", "dlx", "npx", "create", "init":
      return Risk(level: .changes, reason: "Downloads and runs a package (\(names.first ?? cmd))")
    default:
      return Risk(
        level: .changes, reason: "Runs \(cmd) \(sub)".trimmingCharacters(in: .whitespaces))
    }
  }

  // MARK: Paths

  /// Names a secrets file or folder in plain English, if the path is one.
  static func secret(_ path: String) -> String? {
    let raw = path.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
    let p = raw.hasSuffix("/") ? raw : raw + "/"  // so folders match too: ~/.ssh
    let name = URL(fileURLWithPath: raw).lastPathComponent
    let home = ["~/", "$home/", "${home}/"]
    func under(_ dir: String) -> Bool {
      p.contains("/\(dir)/") || home.contains { p.hasPrefix($0 + dir + "/") }
        || p.hasPrefix(dir + "/")
    }
    if under(".ssh") { return "your SSH keys" }
    if under(".aws") || under(".gnupg") || under(".kube") || under(".docker") || under(".config/gh")
      || under(".config/gcloud") || under(".azure") || under(".password-store")
      || under("library/keychains")
      || under(".config/op")
    {
      return "your account credentials (\(name))"
    }
    if name == ".env"
      || name.hasPrefix(".env.") && !name.hasSuffix(".example") && !name.hasSuffix(".sample")
        && !name.hasSuffix(".template")
      || name.hasSuffix(".env") && name != ".env"
    {
      return "your secrets file (\(name))"
    }
    let names: Set<String> = [
      ".netrc", ".npmrc", ".pypirc", ".git-credentials", ".envrc", ".pgpass", ".vault-token",
      ".zsh_history", ".bash_history", ".python_history", ".node_repl_history", "id_rsa",
      "id_ed25519",
      "id_ecdsa", "id_dsa", ".my.cnf", "auth.json", "secrets.json", "secrets.yml", "secrets.yaml",
      "service-account.json", ".htpasswd",
    ]
    if names.contains(name) || name.contains("credential") || name.hasSuffix(".pem")
      || name.hasSuffix(".p12")
      || name.hasSuffix(".pfx") || name.hasSuffix(".key") || name.hasSuffix(".keychain")
      || name.hasSuffix(".keychain-db") || name.hasSuffix(".kdbx") || name.hasSuffix(".ovpn")
    {
      return "a credentials file (\(name))"
    }
    return nil
  }
  /// Names a system or shell-startup location, if the path is one.
  static func systemPath(_ path: String) -> String? {
    let p = path.lowercased()
    let name = URL(fileURLWithPath: p).lastPathComponent
    if [
      ".zshrc", ".bashrc", ".bash_profile", ".profile", ".zprofile", ".zshenv", ".zlogin",
      "config.fish",
      ".gitconfig", ".ssh/config", "authorized_keys",
    ].contains(name) {
      return "your shell or account startup file (\(name))"
    }
    if p.contains("/launchagents") || p.contains("/launchdaemons") {
      return "a program that starts at login"
    }
    if p.hasPrefix("/etc/") || p.hasPrefix("/system/") || p.hasPrefix("/usr/")
      || p.hasPrefix("/library/")
      || p.hasPrefix("/private/") || p.hasPrefix("/bin/") || p.hasPrefix("/sbin/")
      || p.hasPrefix("/applications/")
    {
      return "a system file (\(short(path)))"
    }
    if p.contains("/.git/") || p.hasPrefix(".git/") { return "git’s internal files" }
    if p.contains("/.claude/") || p.hasPrefix(".claude/") || p.hasPrefix("~/.claude") {
      return "Claude Code’s own settings"
    }
    return nil
  }
  /// For curl-style arguments, the file an upload would read: `@file`, `-d@file`, `name=@file`.
  static func uploadPath(_ arg: String) -> String {
    if let at = arg.firstIndex(of: "@") { return String(arg[arg.index(after: at)...]) }
    if arg.hasPrefix("-T") || arg.hasPrefix("--upload-file=") {
      return String(arg.drop { $0 != "=" && $0 != "T" }.dropFirst())
    }
    return arg
  }
  static func host(in args: [String]) -> String? {
    args.lazy.compactMap { URL(string: $0)?.host }.first
  }
  static func name(_ path: String?) -> String? {
    path.map { "“\(URL(fileURLWithPath: $0).lastPathComponent)”" }
  }
  static func short(_ s: String) -> String { s.count > 40 ? String(s.prefix(37)) + "…" : s }
}
