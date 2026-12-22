import Foundation

// Secret guard: stops a commit that adds an API key, a password, a private
// key or an .env file.
//
// The check is one shell script around macOS's own awk, so the pre-commit
// hook that carries it (see GitHook) works with this app closed or deleted.
// It reads only what the commit adds, sends nothing anywhere, and says where
// a secret is without repeating it. Keys with a known shape are always
// caught; other values only when they're assigned to something named like a
// secret and look random.
//
// False alarms: `secret-ok` on the line, or the file listed under
// claude-profiles.allow in that repository's own Git config.

enum SecretGuard {
    static let allowKey = "claude-profiles.allow"

    enum Scope {
        /// What the next commit adds.
        case staged
        /// Every file Git has there, as if it were all being added.
        case everything
    }

    // MARK: Checking from here

    /// What the check says about `repo`, or nil when it found nothing.
    static func check(_ repo: String, _ scope: Scope) throws -> String? {
        guard let git = GitTool.binary else { throw AppError("Git isn't installed.") }
        var range = "--cached"
        if scope == .everything {
            guard let empty = GitTool.line(repo, ["hash-object", "-t", "tree", "/dev/null"]) else { throw AppError("Git couldn't read \(repo).") }
            range += " " + empty
        }
        let title = scope == .staged ? "This looks like a secret, about to be committed:" : "These look like secrets, already in Git:"
        let script = "cd \(ClaudeCLI.quote(repo)) || exit 2\n" + function(range: range, title: title, limit: scope == .staged ? 10 : 100) + "\nfind_secrets"
        let path = (git as NSString).deletingLastPathComponent + ":/usr/bin:/bin"
        let r = try shell("/bin/sh", ["-c", script], env: ["PATH": path, "GIT_OPTIONAL_LOCKS": "0"])
        switch r.status {
        case 0: return nil
        case 3: return r.out.trimmingCharacters(in: .newlines)
        default: throw AppError("Couldn't check \((repo as NSString).lastPathComponent) for secrets. \(r.err.trimmingCharacters(in: .whitespacesAndNewlines))")
        }
    }

    // MARK: Allowed files

    static func allowed(in repo: String) -> [String] {
        (GitTool.line(repo, ["config", "--local", "--get-all", allowKey]) ?? "").split(whereSeparator: \.isNewline).map(String.init)
    }

    static func disallow(_ file: String, in repo: String) throws {
        guard let r = GitTool.run(repo, ["config", "--local", "--fixed-value", "--unset-all", allowKey, file]) else { throw AppError("Git isn't installed.") }
        // 5: it wasn't there any more.
        guard r.status == 0 || r.status == 5 else { throw AppError("Git couldn't change \((repo as NSString).lastPathComponent): \(r.err.trimmingCharacters(in: .whitespacesAndNewlines))") }
    }

    // MARK: The script

    /// In the hook. A merge brings in what others already committed, so it's
    /// left out.
    static var hookPart: String {
        function(range: "--cached", title: "Commit stopped by Claude Profiles: this looks like a secret.", limit: 10) + #"""

        if [ ! -f "$(git rev-parse --git-path MERGE_HEAD)" ]; then
          said=$(find_secrets)
          case $? in
            0) ;;
            3) printf '%s\n' "$said" >&2; status=1 ;;
            *) echo "Claude Profiles couldn't check this commit for secrets." >&2 ;;
          esac
        fi
        """#
    }

    /// `find_secrets` prints what it found and returns 3; 0 means nothing
    /// found, anything else that it couldn't tell. Every setting that changes
    /// how Git writes a diff is pinned.
    private static func function(range: String, title: String, limit: Int) -> String {
        #"""
        find_secrets() {
          {
            git -c core.quotePath=false diff --name-only --diff-filter=A --no-renames --no-relative --no-ext-diff \#(range) -- || echo '!failed'
            echo '!patch'
            git -c core.quotePath=false diff --patch --diff-filter=d --no-renames --no-relative --no-ext-diff --no-textconv --no-color \
              --submodule=short --unified=0 --inter-hunk-context=0 --src-prefix=a/ --dst-prefix=b/ \#(range) -- || echo '!failed'
          } | LC_ALL=C allow="$(git config --get-all \#(allowKey))" title=\#(ClaudeCLI.quote(title)) limit=\#(limit) /usr/bin/awk '
        \#(awk)
        '
        }
        """#
    }

    /// Inside single quotes in the script, so it can't contain one (\047).
    private static let awk = #"""
    function rule(what, re) { rules++; name[rules] = what; shape[rules] = re; any = any (rules > 1 ? "|" : "") re }

    function add(line, what) {
      if ((file, line) in said) return
      said[file, line] = 1
      found++
      where[found] = file (line ? ":" line : "")
      kind[found] = what
      if (line && first == "") first = file
      if (!line && lone == "") lone = file
    }

    function entropy(s,   i, k, n, h, count) {
      n = length(s)
      split("", count)
      for (i = 1; i <= n; i++) count[substr(s, i, 1)]++
      for (k in count) h -= count[k] / n * log(count[k] / n)
      return n ? h / log(2) : 0
    }

    function placeholder(s) {
      return tolower(s) ~ /example|change|your|placeholder|xxxx|dummy|sample|fake|redacted|12345678|\*\*\*|\.\.\./
    }

    # A key with a known shape, not in the middle of a longer word.
    function known(s,   i, rest, at, hit) {
      if (s !~ any) return ""
      for (i = 1; i <= rules; i++) {
        rest = s
        at = " "
        while (match(rest, shape[i])) {
          if (RSTART > 1) at = substr(rest, RSTART - 1, 1)
          hit = substr(rest, RSTART, RLENGTH)
          if (at !~ /[A-Za-z0-9_]/ && !placeholder(hit) && entropy(hit) > 2.5) return name[i]
          at = substr(hit, RLENGTH, 1)
          rest = substr(rest, RSTART + RLENGTH)
        }
      }
      return ""
    }

    # scheme://user:password@host, unless the host is this computer or a
    # container beside it.
    function login(s,   user, pass, host) {
      while (match(s, /[A-Za-z][A-Za-z0-9+.-]*:\/\/[^\/ \t"\047`:@<>]*:[^\/ \t"\047`@<>]+@[A-Za-z0-9.-]+/)) {
        user = substr(s, RSTART, RLENGTH)
        s = substr(s, RSTART + RLENGTH)
        sub(/^[^:]*:\/\//, "", user)
        host = user
        sub(/^.*@/, "", host)
        pass = substr(user, 1, length(user) - length(host) - 1)
        sub(/^[^:]*:/, "", pass)
        if (host !~ /\./ || host ~ /^127\.|^0\.0\.|\.(local|localhost|test|internal)$|example/) continue
        if (pass ~ /^[$%{*\[]|\$\{|\$\(|%[sd@]|\\\(/ || placeholder(pass)) continue
        if (tolower(pass) ~ /^(pass|passwd|password|pwd|secret|token|user|username|admin|root|postgres|x-oauth-basic|x+)$/) continue
        return 1
      }
      return 0
    }

    function random(v, password,   digits) {
      if (v ~ /[ \t]|:\/\/|^\$|\$\{|\$\(|\{\{|^[<{%]|%[sd@]|\\\(|^[.~]?\/[A-Za-z0-9_.-]+\//) return 0
      if (placeholder(v) || tolower(v) ~ /test|todo|password|secret/) return 0
      digits = v
      digits = gsub(/[0-9]/, "", digits)
      if (v !~ /[A-Za-z]/ || !digits) return 0
      if (password) return length(v) >= 8 && entropy(v) >= 2.8
      return length(v) >= 16 && digits > 1 && v ~ /^[A-Za-z0-9+\/=_.~-]+$/ && entropy(v) >= 3.2
    }

    # apiKey = "…", "client_secret": "…"; without quotes only where settings
    # are written that way.
    function assigned(s,   low, key, quote, v, at) {
      low = tolower(s)
      while (match(low, names)) {
        key = substr(low, RSTART, RLENGTH)
        at = RSTART + RLENGTH
        s = substr(s, at)
        low = substr(low, at)
        quote = substr(s, 1, 1)
        if (quote ~ /["\047`]/) {
          v = substr(s, 2)
          if (!(at = index(v, quote))) continue
          v = substr(v, 1, at - 1)
        } else if (settings) {
          v = s
          sub(/[ \t;#,].*$/, "", v)
        } else continue
        if (random(v, key ~ /^(passw|pwd)/)) return key ~ /^(passw|pwd)/ ? "password" : "secret value"
      }
      return ""
    }

    function open(path) {
      file = path
      sub(/\t$/, "", file)
      if (file ~ /^".*"$/) file = substr(file, 2, length(file) - 2)
      sub(/^b\//, "", file)
      see(file)
    }

    function see(path,   n, i, part, dir) {
      skip = path in ok
      n = split(path, part, "/")
      for (i = 1; i < n && !skip; i++) { dir = dir part[i] "/"; skip = dir in ok }
      base = part[n]
      settings = base ~ /^\.env|\.(env|ini|conf|cfg|properties|ya?ml)$/
      # Hashes and made-up values: only known shapes count here.
      loose = path ~ /(^|\/)(tests?|specs?|__tests__|__mocks__|fixtures?|mocks?|testdata|examples?|[A-Za-z]*Tests)\// \
        || base ~ /[._-](test|spec)\.|Tests?\.[a-z]+$|^\.env\.(example|sample|template|dist)|[.-]lock(\.|$)|\.(lock|sum|map|svg|snap)$|\.min\.|^pnpm-lock/
      pem = 0
    }

    # Files that are a secret as a whole. Only when new: one that was already
    # there was meant to be.
    function secretFile() {
      if (base ~ /^\.env(\.|$)/ && base !~ /\.(example|sample|template|dist|defaults?|schema|test|ci)$/) return "environment file"
      if (base ~ /^id_(rsa|dsa|ecdsa|ed25519)$/) return "SSH private key"
      if (base ~ /\.(p12|pfx|jks|keystore)$/ && base !~ /^debug\./) return "signing key"
      if (base ~ /^(\.netrc|\.git-credentials|\.pgpass)$|\.kdbx$/) return "saved passwords"
      return ""
    }

    function look(s, line,   what) {
      if (s ~ /secret-ok|gitleaks:allow|allowlist secret/) return
      if ((what = known(s)) != "") { add(line, what); return }
      if (match(s, /-----BEGIN ([A-Z0-9]+ )*PRIVATE KEY( BLOCK)?-----/)) {
        pem = line
        s = substr(s, RSTART + RLENGTH)
      }
      # Only a key when there is something in it.
      if (pem && line - pem < 6 && s ~ /[A-Za-z0-9+\/]{40}/) { add(pem, "private key"); pem = 0; return }
      if (s ~ /eyJ[A-Za-z0-9_-]+\.eyJ/ && s ~ /c2VydmljZV9yb2xl|NlcnZpY2Vfcm9sZ|zZXJ2aWNlX3JvbG/) { add(line, "Supabase service key"); return }
      if (loose || length(s) > 4000) return
      if (s ~ /:\/\/[^\/]*@/ && login(s)) { add(line, "password in a URL"); return }
      if ((what = assigned(s)) != "") add(line, what)
    }

    BEGIN {
      n = split(ENVIRON["allow"], list, "\n")
      for (i = 1; i <= n; i++) if (list[i] != "") ok[list[i]] = 1
      names = "(password|passwd|pwd|secret|token|(api|access|secret|private|auth|encryption|signing)[_-]?key)[\"\047]?\\]?[ \t]*(:[ \t]*str(ing)?[?]?[ \t]*=|:=|=>|=|:)[ \t]*"
      rule("Anthropic API key", "sk-ant-[A-Za-z0-9_-]{24,}")
      rule("OpenAI API key", "sk-(proj|svcacct|admin)-[A-Za-z0-9_-]{20,}|sk-[A-Za-z0-9]{20}T3BlbkFJ[A-Za-z0-9]{20}")
      rule("OpenRouter API key", "sk-or-v1-[0-9a-f]{40,}")
      rule("AWS access key", "(AKIA|ASIA)[A-Z2-7]{16}")
      rule("GitHub token", "gh[pousr]_[A-Za-z0-9]{36,}|github_pat_[A-Za-z0-9_]{50,}")
      rule("GitLab token", "glpat-[A-Za-z0-9_-]{20,}")
      rule("Slack token", "xox[abeoprs]-[A-Za-z0-9-]{20,}|xapp-[0-9]-[A-Za-z0-9-]{20,}")
      rule("Slack webhook", "hooks\\.slack\\.com/(services|workflows)/[A-Za-z0-9+/]{40,}")
      rule("Stripe live key", "[sr]k_live_[A-Za-z0-9]{20,}")
      rule("Google API key", "AIza[A-Za-z0-9_-]{35}")
      rule("Google client secret", "GOCSPX-[A-Za-z0-9_-]{28}")
      rule("npm token", "npm_[A-Za-z0-9]{36}")
      rule("PyPI token", "pypi-AgE[A-Za-z0-9_-]{50,}")
      rule("Hugging Face token", "hf_[A-Za-z]{34}")
      rule("Groq API key", "gsk_[A-Za-z0-9]{40,}")
      rule("SendGrid API key", "SG\\.[A-Za-z0-9_-]{22}\\.[A-Za-z0-9_-]{43}")
      rule("DigitalOcean token", "do[opr]_v1_[a-f0-9]{64}")
      rule("Shopify token", "shp(at|ca|pa|ss)_[a-fA-F0-9]{32}")
      rule("Supabase secret key", "sbp_[a-f0-9]{40}|sb_secret_[A-Za-z0-9_-]{20,}")
      rule("Linear API key", "lin_api_[A-Za-z0-9]{40}")
      rule("Telegram bot token", "[0-9]{8,10}:AA[A-Za-z0-9_-]{33}")
      rule("Azure storage key", "AccountKey=[A-Za-z0-9+/]{80,}")
    }

    !patch && $0 == "!patch" { patch = 1; next }
    $0 == "!failed" && !left { bad = 1; next }
    !patch {
      file = $0
      if (file ~ /^".*"$/) file = substr(file, 2, length(file) - 2)
      see(file)
      if (!skip && (what = secretFile()) != "") { add(0, what); whole[file] = 1 }
      next
    }
    # Counting a hunk through is what tells its lines from the headers.
    left {
      if (/^\\/) next
      left--
      if (/^\+/) {
        if (!skip && !(file in whole)) { sub(/\r$/, ""); look(substr($0, 2), line) }
        line++
      }
      next
    }
    /^\+\+\+ / { open(substr($0, 5)); next }
    /^@@ / {
      left = ($2 ~ /,/ ? substr($2, index($2, ",") + 1) : 1) + ($3 ~ /,/ ? substr($3, index($3, ",") + 1) : 1)
      line = substr($3, 2) + 0
    }

    END {
      if (bad || left || !patch) exit 2
      if (!found) exit 0
      print ENVIRON["title"]
      shown = found > ENVIRON["limit"] + 0 ? ENVIRON["limit"] + 0 : found
      for (i = 1; i <= shown; i++) if (length(where[i]) > wide) wide = length(where[i])
      for (i = 1; i <= shown; i++) printf "  %-" (wide > 60 ? 60 : wide) "s  %s\n", where[i], kind[i]
      if (found > shown) print "  and " (found - shown) " more"
      if (lone != "") {
        gsub(/\047/, "\047\\\047\047", lone)
        print "Keep the file out of Git:  git rm --cached \047" lone "\047 && echo \047/" lone "\047 >> .gitignore"
      }
      if (lone == "" || found > 1) print "Move the value to a file Git ignores. If it was ever pushed, replace it too."
      gsub(/\047/, "\047\\\047\047", first)
      print (first == "" ? "Meant to be there? Allow it:" : "Not a secret? Put  secret-ok  in a comment on the line, or allow the file:")
      print "  git config --add claude-profiles.allow \047" (first == "" ? lone : first) "\047"
      exit 3
    }
    """#
}
