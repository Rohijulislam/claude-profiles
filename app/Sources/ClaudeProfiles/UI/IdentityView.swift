import AppKit
import SwiftUI

// Git Identity: who each project commits as, what's wrong, and one click to
// put it right. See GitGuard for how it's worked out. Also the two checks
// that can run before each commit (GitHook).

struct IdentityView: View {
    @EnvironmentObject private var store: ProfileStore
    @State private var editing: GitIdentity?
    @State private var deleting: GitIdentity?
    @State private var search = ""

    private var config: GitIdentityConfig { store.gitConfig }
    private var repos: [RepoCheck] { store.gitReport?.repos ?? [] }

    private var visible: [RepoCheck] {
        let q = search.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return repos }
        return repos.filter { r in
            [r.path, r.email ?? "", r.identity?.label ?? ""].contains { $0.localizedCaseInsensitiveContains(q) }
        }
    }

    /// Emails you already commit or sign in with that aren't an identity yet.
    private var suggestions: [GitIdentity] {
        var seen = Set(config.identities.map { $0.email.lowercased() })
        let used = repos.compactMap { r in r.email.map { ($0, r.author ?? "") } }
        let name = used.first { !$0.1.isEmpty }?.1 ?? NSFullUserName()
        let signedIn = store.profiles.compactMap { store.account(of: $0)?.email }.map { ($0, name) }
        return (used + signedIn).compactMap { email, author in
            guard seen.insert(email.lowercased()).inserted else { return nil }
            return draft(email: email, name: author.isEmpty ? name : author)
        }
    }

    private func draft(email: String = "", name: String = "") -> GitIdentity {
        let taken = Set(config.identities.map(\.color))
        let color = ["blue", "green", "purple", "amber", "teal", "pink", "indigo", "coral"].first { !taken.contains($0) } ?? "slate"
        return GitIdentity(label: email.isEmpty ? "" : GitIdentity.label(for: email), name: name, email: email, color: color)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header
                if config.enabled {
                    notices
                    identities
                    guards
                    projects
                } else {
                    intro
                }
            }
            .padding(24)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .searchable(text: $search, placement: .toolbar, prompt: "Search projects")
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button { store.scanIdentities() } label: { Label("Check Again", systemImage: "arrow.clockwise") }
                    .help("Check every project again")
                    .disabled(!config.enabled || store.gitScanning)
                Button { editing = draft(name: repos.compactMap(\.author).first ?? "") } label: { Label("New Identity", systemImage: "plus") }
                    .help("Add an identity")
            }
        }
        .sheet(item: $editing) { i in
            IdentityEditor(identity: i, isNew: !config.identities.contains { $0.id == i.id }).environmentObject(store)
        }
        .alert("Delete “\(deleting?.label ?? "")”?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
               presenting: deleting) { i in
            Button("Delete", role: .destructive) { store.deleteIdentity(i) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("Its projects stop being checked. Their Git settings stay as they are.")
        }
        .onAppear { store.scanIdentities() }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("Git Identity").font(.system(size: 24, weight: .bold))
            Text(summary).font(.system(size: 13)).foregroundStyle(.secondary)
            if store.gitScanning { ProgressView().controlSize(.small) }
            Spacer()
        }
    }

    private var summary: String {
        guard config.enabled else { return "Commit as the right you" }
        guard store.gitReport != nil else { return "Checking your projects…" }
        let wrong = store.wrongIdentities.count
        return "\(repos.count) project\(repos.count == 1 ? "" : "s")" + (wrong > 0 ? " · \(wrong) to fix" : config.identities.isEmpty ? "" : " · nothing to fix")
    }

    private var intro: some View {
        VStack(spacing: 14) {
            Image(systemName: "person.text.rectangle")
                .font(.system(size: 42, weight: .light)).foregroundStyle(.tertiary)
            Text("Never commit to work with your personal email").font(.title3.weight(.semibold))
            Text("Say which name and email belong to which folders. Projects set to commit as someone else are flagged before you commit, with one click to fix them. It can also stop commits that contain keys or passwords.")
                .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 460)
            Button("Check My Projects") { store.enableIdentities() }
                .buttonStyle(.borderedProminent).controlSize(.large)
            Text("Looks at the Git settings of folders you've used with Claude Code. macOS may ask to allow it. Nothing is changed.")
                .font(.system(size: 11.5)).foregroundStyle(.tertiary).multilineTextAlignment(.center).frame(maxWidth: 400)
        }
        .frame(maxWidth: .infinity, minHeight: 380)
    }

    @ViewBuilder
    private var notices: some View {
        let wrong = store.wrongIdentities
        if wrong.count > 1 {
            Callout(icon: "exclamationmark.triangle.fill", tint: .orange,
                    title: "\(wrong.count) projects would commit with the wrong email",
                    message: "Fixing sets the name and email in each project's own Git settings. Commits you've already made don't change.") {
                Button("Fix All") { store.fixIdentities(wrong) }.buttonStyle(.borderedProminent)
            }
        }
        if let n = store.gitReport?.blocked, n > 0 {
            Callout(icon: "lock.fill", tint: .orange, title: "macOS didn't allow reading \(n) folder\(n == 1 ? "" : "s")",
                    message: "Allow Claude Profiles in System Settings › Privacy & Security › Files & Folders, then check again.") {
                Button("Open Settings") {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders")!)
                }
            }
        }
        if GitTool.binary == nil {
            Callout(icon: "exclamationmark.triangle.fill", tint: .orange, title: "Git isn't installed",
                    message: "Install Apple's command line tools: run xcode-select --install in Terminal.") { EmptyView() }
        }
    }

    // MARK: Identities

    private var identities: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("Identities")
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 260, maximum: 420), spacing: 12)], spacing: 12) {
                ForEach(config.identities) { i in
                    IdentityCard(identity: i, projects: repos.filter { $0.identity?.id == i.id && $0.state != .ignored }.count,
                                 edit: { editing = i }, delete: { deleting = i })
                }
                ForEach(suggestions, id: \.email) { s in SuggestedIdentity(identity: s) { editing = s } }
            }
            if config.identities.isEmpty && !suggestions.isEmpty {
                Text("These are the emails you already use. Add one, then choose the folders it's for.")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
            }
        }
    }

    // MARK: Before each commit

    private var guards: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("Before each commit")
            VStack(spacing: 0) {
                if !config.identities.isEmpty {
                    guardRow("Stop wrong commits", symbol: "person.fill.checkmark", on: config.stopCommits, set: store.setStopCommits,
                             detail: config.stopCommits ? coverage(of: repos.filter { $0.identity != nil })
                                 : "git commit stops when the email isn't the project's identity.")
                    Divider().padding(.leading, 54)
                }
                guardRow("Stop secrets", symbol: "key.fill", on: config.stopSecrets, set: store.setStopSecrets,
                         detail: config.stopSecrets ? coverage(of: repos)
                             : "git commit stops when it would add an API key, a password, a private key or an .env file.")
            }
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.04)))
            Text("Works in any app or terminal, through a small pre-commit hook in each project. Nothing leaves your Mac.")
                .font(.system(size: 11.5)).foregroundStyle(.tertiary)
        }
    }

    private func guardRow(_ title: String, symbol: String, on: Bool, set: @escaping (Bool) -> Void, detail: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(on ? Color.green : .secondary)
                .frame(width: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .semibold))
                Text(detail).font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Toggle(title, isOn: Binding(get: { on }, set: set)).toggleStyle(.switch).labelsHidden()
        }
        .padding(12)
    }

    private func coverage(of repos: [RepoCheck]) -> String {
        let checked = repos.filter { $0.state != .ignored }
        let on = checked.filter { $0.hook == .installed }.count, own = checked.filter { $0.hook == .own }.count
        return "On in \(on) project\(on == 1 ? "" : "s")."
            + (own > 0 ? " \(own) \(own == 1 ? "has its" : "have their") own hooks, which are left alone." : "")
    }

    // MARK: Projects

    @ViewBuilder
    private var projects: some View {
        let list = visible
        let wrong = list.filter { $0.state == .wrong }
        let look = list.filter { r in
            if case .unusual = r.state { return true }
            return r.state == .unset
        }
        let rest = list.filter { r in !wrong.contains(r) && !look.contains(r) }
        section("Wrong email", wrong)
        section("Worth a look", look)
        section(wrong.isEmpty && look.isEmpty ? "Projects" : "Other projects", rest)
        if store.gitReport != nil && list.isEmpty {
            EmptyState(symbol: search.isEmpty ? "folder" : "magnifyingglass", title: search.isEmpty ? "No Git projects yet" : "No matches",
                       message: search.isEmpty ? "Projects show up here once you use them with Claude Code, or add a folder to an identity."
                           : "No project matches “\(search)”.") { EmptyView() }
        }
    }

    @ViewBuilder
    private func section(_ title: String, _ items: [RepoCheck]) -> some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                sectionTitle(title)
                VStack(spacing: 0) {
                    ForEach(items) { r in
                        if r.id != items.first?.id { Divider().padding(.leading, 14) }
                        RepoRow(repo: r)
                    }
                }
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color(nsColor: .controlBackgroundColor)))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color(nsColor: .separatorColor).opacity(0.6)))
            }
        }
    }

    private func sectionTitle(_ s: String) -> some View {
        Text(s).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
    }
}

private struct IdentityCard: View {
    let identity: GitIdentity
    let projects: Int
    let edit: () -> Void
    let delete: () -> Void
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 12) {
            TypeGlyph(symbol: "person.fill", color: identity.profileColor, size: 34)
            VStack(alignment: .leading, spacing: 2) {
                Text(identity.label).font(.system(size: 14, weight: .semibold))
                Text(identity.email).font(.system(size: 12)).foregroundStyle(.secondary).truncationMode(.middle)
                Text(coverage).font(.system(size: 11)).foregroundStyle(identity.folders.isEmpty ? Color.orange : Color.secondary.opacity(0.8))
            }
            .lineLimit(1)
            Spacer(minLength: 4)
            Menu {
                Button("Edit…", action: edit)
                Divider()
                Button("Delete…", role: .destructive, action: delete)
            } label: { Image(systemName: "ellipsis") }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .accessibilityLabel("More for \(identity.label)")
        }
        .padding(14)
        .frame(height: 82)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color(nsColor: .separatorColor).opacity(hovering ? 1 : 0.6)))
        .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .onHover { hovering = $0 }
        .onTapGesture(perform: edit)
        .accessibilityAction(named: "Edit", edit)
        .help(identity.folders.map { ($0 as NSString).abbreviatingWithTildeInPath }.joined(separator: "\n"))
    }

    private var coverage: String {
        identity.folders.isEmpty ? "No folders yet" : "\(projects) project\(projects == 1 ? "" : "s")"
    }
}

private struct SuggestedIdentity: View {
    let identity: GitIdentity
    let add: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: add) {
            HStack(spacing: 12) {
                Image(systemName: "plus").font(.system(size: 15, weight: .semibold)).foregroundStyle(.secondary)
                    .frame(width: 34, height: 34)
                    .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.primary.opacity(0.06)))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Add \(identity.label)").font(.system(size: 13, weight: .semibold))
                    Text(identity.email).font(.system(size: 12)).foregroundStyle(.secondary).truncationMode(.middle)
                }
                .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(14)
            .frame(height: 82)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.primary.opacity(hovering ? 0.05 : 0)))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.secondary.opacity(hovering ? 0.6 : 0.35), style: StrokeStyle(lineWidth: 1.2, dash: [6, 4])))
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

private struct RepoRow: View {
    @EnvironmentObject private var store: ProfileStore
    let repo: RepoCheck

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(repo.name).font(.system(size: 13, weight: .medium))
                Text(((repo.path as NSString).deletingLastPathComponent as NSString).abbreviatingWithTildeInPath)
                    .font(.system(size: 11)).foregroundStyle(.tertiary).truncationMode(.middle)
            }
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                Text(repo.email ?? "No email set").font(.system(size: 12)).truncationMode(.middle)
                    .strikethrough(repo.state == .wrong && repo.email != nil, color: .secondary)
                    .foregroundStyle(repo.state == .ignored ? .secondary : .primary)
                status.font(.system(size: 11))
            }
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
            action.frame(minWidth: 44, alignment: .trailing)
            Menu { menu } label: { Image(systemName: "ellipsis") }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .accessibilityLabel("More for \(repo.name)")
        }
        .padding(.horizontal, 14).padding(.vertical, 9)
        .contentShape(Rectangle())
        .contextMenu { menu }
        .help(repo.path)
    }

    @ViewBuilder
    private var status: some View {
        switch repo.state {
        case .matches:
            Label(repo.identity?.label ?? "", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
        case .wrong:
            Label("Should be \(repo.identity?.email ?? "")", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
        case .unset:
            Label("Git will ask, or make one up", systemImage: "questionmark.circle.fill").foregroundStyle(.orange)
        case .unusual(let email):
            Label("Your commits here use \(email)", systemImage: "questionmark.circle.fill").foregroundStyle(.orange)
        case .uncovered:
            Text("No identity chosen").foregroundStyle(.tertiary)
        case .ignored:
            Text("Not checked").foregroundStyle(.tertiary)
        }
    }

    @ViewBuilder
    private var action: some View {
        switch repo.state {
        case .wrong:
            Button("Fix") { store.fixIdentities([repo]) }
                .buttonStyle(.borderedProminent).controlSize(.small)
                .help("Set this project's Git name and email to \(repo.identity?.label ?? "")")
        case .unusual(let email):
            if let i = store.gitConfig.identities.first(where: { $0.matches(email) }) {
                Button("Use \(i.label)") { store.setIdentity(i, for: repo) }.controlSize(.small)
            }
        default: Color.clear.frame(width: 44, height: 1)
        }
    }

    @ViewBuilder
    private var menu: some View {
        ForEach(store.gitConfig.identities) { i in
            Button("Commit as \(i.label)") { store.setIdentity(i, for: repo) }
                .disabled(repo.state == .matches && repo.identity?.id == i.id)
        }
        if !store.gitConfig.identities.isEmpty { Divider() }
        Button(repo.state == .ignored ? "Check This Project" : "Don't Check This Project") {
            store.ignoreIdentity(of: repo, repo.state != .ignored)
        }
        if !repo.allowed.isEmpty {
            Menu("Allowed to Hold Secrets") {
                ForEach(repo.allowed, id: \.self) { f in
                    Button("Check \(f) Again") { store.disallowSecrets(in: f, of: repo) }
                }
            }
        }
        Divider()
        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: repo.path)]) }
    }
}

struct IdentityEditor: View {
    @EnvironmentObject private var store: ProfileStore
    @Environment(\.dismiss) private var dismiss
    @State var identity: GitIdentity
    let isNew: Bool

    private var clean: GitIdentity {
        var i = identity
        i.name = i.name.trimmingCharacters(in: .whitespaces)
        i.email = i.email.trimmingCharacters(in: .whitespaces)
        i.label = i.label.trimmingCharacters(in: .whitespaces)
        if i.label.isEmpty { i.label = GitIdentity.label(for: i.email) }
        return i
    }

    /// A folder another identity already has would belong to neither clearly.
    private var clash: String? {
        for f in identity.folders {
            if let other = store.gitConfig.identities.first(where: { $0.id != identity.id && $0.folders.contains(f) }) {
                return "\((f as NSString).lastPathComponent) already belongs to \(other.label)."
            }
        }
        return nil
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Image(systemName: "person.text.rectangle").font(.system(size: 20)).foregroundStyle(Color.accentColor)
                Text(isNew ? "New Identity" : "Edit Identity").font(.system(size: 17, weight: .semibold))
                Spacer()
            }
            .padding(.horizontal, 22).padding(.top, 18).padding(.bottom, 10)
            Form {
                Section {
                    TextField("Label", text: $identity.label, prompt: Text("Work"))
                    TextField("Name on commits", text: $identity.name, prompt: Text("Ann Lee"))
                    TextField("Email on commits", text: $identity.email, prompt: Text(verbatim: "ann@company.com"))
                }
                Section {
                    ForEach(identity.folders, id: \.self) { f in
                        HStack(spacing: 8) {
                            Image(systemName: "folder.fill").foregroundStyle(Color.accentColor)
                            Text((f as NSString).abbreviatingWithTildeInPath).lineLimit(1).truncationMode(.middle)
                            Spacer()
                            PromptIconButton(symbol: "minus.circle", help: "Remove folder") { identity.folders.removeAll { $0 == f } }
                        }
                    }
                    Button { addFolders() } label: { Label("Add Folder…", systemImage: "plus") }
                } header: {
                    Text("Folders")
                } footer: {
                    Text("Every project inside should commit with this email. If two folders overlap, the closest one wins.")
                        .font(.system(size: 11.5)).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .formStyle(.grouped)
            Divider()
            HStack {
                if let clash { Label(clash, systemImage: "exclamationmark.triangle.fill").font(.system(size: 12)).foregroundStyle(.orange) }
                else if !identity.email.isEmpty, let problem = clean.problem { Text(problem).font(.system(size: 12)).foregroundStyle(.secondary) }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") { store.saveIdentity(clean); dismiss() }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .disabled(clean.problem != nil || clash != nil)
            }
            .padding(.horizontal, 22).padding(.vertical, 14)
        }
        .frame(width: 540, height: 500)
        // Escape cancels from any field (see ScheduleEditor).
        .onExitCommand { dismiss() }
    }

    private func addFolders() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.prompt = "Add"
        panel.message = "Choose the folders whose projects commit as \(identity.label.isEmpty ? "this identity" : identity.label)."
        guard panel.runModal() == .OK else { return }
        for url in panel.urls where !identity.folders.contains(url.path) { identity.folders.append(url.path) }
    }
}
