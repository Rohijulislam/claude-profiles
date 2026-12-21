import Foundation

/// Each profile runs from its own APFS copy-on-write clone of Claude.app. A
/// separate bundle path gives the profile its own Dock tile and color, and it
/// costs almost no disk space until Claude updates the clone.
enum CloneManager {
    /// Brings the clone into a good state without ever downgrading it. Claude
    /// self-updates inside the clone, so it may be AHEAD of /Applications;
    /// re-cloning from the older original would revert that update.
    ///
    ///   missing                         -> clone
    ///   older than the installed Claude -> re-clone (move forward)
    ///   same version, color lost        -> re-clone (an update replaced it)
    ///   ahead of the installed Claude   -> keep, restore the color only
    ///
    /// The caller must make sure the profile is not running.
    @discardableResult
    static func ensureClone(slug: String, color: ProfileColor) throws -> URL {
        guard let source = Paths.claudeApp else {
            throw AppError("Claude Desktop is not installed. Get it from claude.ai/download and put it in Applications.")
        }
        let fm = FileManager.default
        let clone = Paths.clone(slug)
        let exists = fm.fileExists(atPath: clone.appendingPathComponent("Contents/Info.plist").path)
        let sourceVersion = bundleVersion(source)
        let cloneVersion = exists ? bundleVersion(clone) : nil
        let wantsIcon = color != .orange

        var reclone = !exists
        if exists, let sv = sourceVersion, let cv = cloneVersion, versionLessThan(cv, sv) {
            reclone = true
        } else if exists, cloneVersion == sourceVersion, wantsIcon, !IconFactory.hasCustomIcon(clone) {
            reclone = true
        }

        if exists && (reclone || (wantsIcon && !IconFactory.hasCustomIcon(clone))) {
            try checkOwnership(clone)
        }

        if reclone {
            if fm.fileExists(atPath: clone.path) { try fm.removeItem(at: clone) }
            try fm.createDirectory(at: Paths.clonesDir, withIntermediateDirectories: true)
            // -c asks for an APFS clone; plain -R is the fallback on other volumes.
            let cloned = try shell("/bin/cp", ["-Rc", source.path, clone.path])
            if cloned.status != 0 {
                try? fm.removeItem(at: clone)
                try shellChecked("/bin/cp", ["-R", source.path, clone.path])
            }
            IconFactory.apply(color, to: clone)
        } else if wantsIcon && !IconFactory.hasCustomIcon(clone) {
            IconFactory.apply(color, to: clone)
        }
        return clone
    }

    /// Claude's updater has been seen replacing a clone as root, leaving a
    /// bundle we can neither refresh nor recolor. Say so instead of failing
    /// file by file.
    static func checkOwnership(_ clone: URL) throws {
        let binary = clone.appendingPathComponent("Contents/MacOS/Claude").path
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: binary),
              let owner = attrs[.ownerAccountID] as? NSNumber else { return }
        if owner.uint32Value != getuid() {
            throw AppError("The app copy for this profile is owned by another user (Claude's updater ran as root). Fix it in Terminal with: sudo rm -rf '\(clone.path)'")
        }
    }

    static func remove(slug: String) throws {
        let clone = Paths.clone(slug)
        if FileManager.default.fileExists(atPath: clone.path) {
            try FileManager.default.removeItem(at: clone)
        }
    }

    /// Profiles whose clone is strictly older than the installed Claude. They
    /// catch up on their next launch; a clone that is ahead is never listed.
    static func outdated(_ profiles: [Profile]) -> [String] {
        guard let source = Paths.claudeApp, let sv = bundleVersion(source) else { return [] }
        return profiles.filter { p in
            guard !p.isDefault, let cv = bundleVersion(Paths.clone(p.slug)) else { return false }
            return versionLessThan(cv, sv)
        }.map(\.id)
    }
}
