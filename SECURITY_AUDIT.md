# Luma Security Audit (2026-12 re-audit)

- **Last audit:** 2026-12-09 (AI-assisted, Claude, iterative loop; static review only, no builds run)
- **Audited commit:** 4ceb7ad131be9de0359a5ccb06fa50c6cb8a2605
- **Result:** clean after 2 passes (fixes unverified by build, see Needs QA build)
- **Method:** AUDIT-PROMPT.md checklist + fix-until-clean loop

Surface: offline photo editor. No network code, no URLSession, no WebView, no ATS exceptions, no secrets in tree or history (154 commits scanned for key/token patterns and key/cert file types). Entitlements minimal (App Sandbox on the extension, app groups, KVS). Earlier April findings (file protection, clipboard expiry, log privacy, iCloud metadata encryption with Keychain key) verified fixed in code.

## Findings fixed
| # | Severity | Area | Summary |
|---|----------|------|---------|
| 1 | Medium | URL scheme / DoS | `luma://apply-recipe` and the handoff file accepted unbounded JSON, layers and retouch spots; now capped (1 MB, 32, 200, 80-char names) and full recipes are clamped via `sanitized()` |
| 2 | Low | URL scheme | Any app could grow Presets without bound via `preset=`; capped at 500 |
| 3 | Low | Data exposure | Photo Studio handoff photo/manifest and diagnostics log had no file protection; now complete-until-first-auth |
| 4 | Low | Logging | Diagnostics logged full text of unknown incoming URLs publicly; now host only |
| 5 | Low | DoS (second audit) | Adjustment data carried by a shared/AirDropped photo, the recipe clipboard and the metadata mirror decoded with no layer/retouch/size bound; now 4 MB / 128 layers / 1000 spots, labels capped |
| 6 | Low | Logging (second audit) | Attacker-chosen text (recipe name, `source`, unknown keys) reached the diagnostics file unbounded and could forge log lines; entries are now one bounded line, `source` capped, error echo bounded |
| 7 | Low | Data retention (second audit) | A photo handed to Ari and never collected stayed in the shared container until the next handoff; swept at launch |
| 8 | Low | Reliability (second audit) | Keychain failure produced an ephemeral key that encrypted iCloud metadata nobody could read back; now no write |

## Accepted risks (do not re-raise)
- `luma://apply-recipe` is deliberately open to any app (documented contract); mitigated by validation and caps.
- Handoff via shared app group with Ari is by design; ids are validated hex before any delete.

## Second independent audit (2026-12-09)
Earlier fixes 1-4 reviewed and hold: caps (32 layers, 200 spots, 1 MB) are well above anything the editor produces, `sanitized()` ranges match the editor's slider ranges, so legitimate recipes are not altered. Not changed, owner may want to know: (a) the Keychain key for the iCloud metadata mirror is `ThisDeviceOnly`, so mirror entries written on one device cannot be read on another (functional, not a leak; making it synchronizable would be a migration); (b) the style library (titles, keywords, thumbnails of reference photos) is donated to Spotlight by design.

## Owner action required
- None.

## Needs QA build
- Compile and run LumaTests (new RecipeImportTests hostile-input cases); confirm Ari round trip still works with the protected handoff files.

---

# Previous report (2026-04-06)


**Date:** 2026-04-06
**Scope:** Full codebase review of the Luma iOS photo editing application
**Methodology:** Manual static analysis of all Swift source files, configuration files, entitlements, and build settings

---

## Executive Summary

Luma is an iOS photo editing app that processes user photos by applying color grading from reference images. The app stores images locally, syncs metadata via iCloud KVS, and interacts with the Photos library. The audit identified **4 Critical** and **4 High** severity findings primarily around unprotected data storage, clipboard leakage, and sensitive data logging.

---

## Critical Findings

### C1. Unencrypted Metadata Synced to iCloud

**File:** `Luma/Utilities/PhotoLibraryManager.swift:50-59`
**CWE:** CWE-311 (Missing Encryption of Sensitive Data)

Photo editing metadata (style asset IDs, intensity values, original-to-edited asset associations) is stored in `NSUbiquitousKeyValueStore` without any encryption:

```swift
NSUbiquitousKeyValueStore.default.set(metaStore, forKey: "LumaEdits")
```

The synced dictionary includes keys `LumaStyleAssetId`, `LumaIntensity`, and `LumaOriginalAssetId`, which together reveal the user's complete photo editing history and the relationship between original and edited photos. This data is synced to iCloud in plaintext.

**Impact:** An attacker with access to the user's iCloud account (e.g., via credential compromise) can reconstruct the user's full editing history and identify which photos were edited and how.

**Recommendation:** Encrypt metadata values before storing in `NSUbiquitousKeyValueStore` using a key derived from the Keychain or Secure Enclave. Alternatively, consider whether iCloud sync is necessary for this data.

---

### C2. Images Stored on Disk Without File Protection

**File:** `Luma/Utilities/ImageManager.swift:10-27`
**CWE:** CWE-312 (Cleartext Storage of Sensitive Information)

Full-resolution user photos (refs, edits, matched, developed) are written to the Documents directory with no `NSFileProtection` attributes:

```swift
try fileManager.createDirectory(at: folderURL, withIntermediateDirectories: true, attributes: nil)
// ...
try imageData?.write(to: fileURL)  // No protection attributes
```

**Impact:** On devices without a passcode, or when the device is unlocked (including after first unlock on older iOS), these images are readable by any process. On jailbroken devices, the sandbox is bypassed entirely.

**Recommendation:** Set `NSFileProtectionComplete` on the directory and individual files:
```swift
try fileManager.createDirectory(at: folderURL, withIntermediateDirectories: true,
    attributes: [.protectionKey: FileProtectionType.complete])
try imageData?.write(to: fileURL, options: [.completeFileProtection])
```

---

### C3. Clipboard Data Leakage of Edited Photos

**File:** `Luma/UI/EditCard.swift:95`
**CWE:** CWE-200 (Exposure of Sensitive Information)

The "Copy" action places full-resolution developed images onto the general pasteboard with no expiration:

```swift
UIPasteboard.general.image = developed.value
```

**Impact:** Any app running in the foreground can read `UIPasteboard.general` and silently exfiltrate the user's edited photos. On iOS versions prior to 14, no paste notification is shown. The image remains on the clipboard indefinitely until overwritten.

**Recommendation:** Use `UIPasteboard.general.setItems(_:options:)` with `.expirationDate` to auto-expire clipboard content after a short period (e.g., 60 seconds):
```swift
UIPasteboard.general.setItems([[kUTTypeImage as String: imageData]],
    options: [.expirationDate: Date().addingTimeInterval(60)])
```

---

### C4. Temporary Export Files Written Without Protection

**File:** `Luma/UI/EditCard.swift:302-308`
**CWE:** CWE-377 (Insecure Temporary File)

Color grading parameters (XMP, XML, JSON) are exported to the system temporary directory without file protection:

```swift
let tempURL = FileManager.default.temporaryDirectory.appendingPathComponent(filename)
try text.write(to: tempURL, atomically: true, encoding: .utf8)
```

The filename is static and predictable (`luma-adjustments.xmp`, `luma-parameters.json`, etc.), and no cleanup occurs after the share sheet is dismissed.

**Impact:** On jailbroken devices or via backup extraction, these files persist and can reveal the user's color grading parameters. The predictable filenames also mean subsequent exports overwrite previous ones without warning.

**Recommendation:**
- Use a unique filename per export (e.g., include UUID)
- Apply `.completeFileProtection` when writing
- Delete the temporary file in the `UIActivityViewController` completion handler

---

## High Findings

### H1. Extensive Logging of Sensitive Data in Production

**Files:** Multiple
**CWE:** CWE-532 (Insertion of Sensitive Information into Log File)

Numerous `print()` statements log sensitive information that persists in device logs and crash reports:

| File | Line | Logged Data |
|------|------|-------------|
| `PhotoLibraryManager.swift` | 36, 38 | Photo library authorization status |
| `PhotoLibraryManager.swift` | 76, 96 | Image loading errors with asset details |
| `PhotoLibraryManager.swift` | 131-132, 137, 201, 249, 266-280, 305 | Cloud identifiers, asset IDs, error details |
| `EditCard.swift` | 227, 232 | Match counts, intensity values |
| `ImageManager.swift` | 25, 49, 68, 86 | File system errors with paths |

**Impact:** Device logs are accessible via `sysdiagnose`, MDM profiles, or Xcode. Asset identifiers, cloud IDs, and file paths in logs can be used to correlate user activity or locate sensitive files on disk.

**Recommendation:** Replace all `print()` calls with `os.Logger` using appropriate privacy levels:
```swift
Logger.app.debug("Processing asset \(assetId, privacy: .private)")
```

---

### H2. No iOS Data Protection Entitlement Enforcement

**File:** `Luma/Luma.entitlements`
**CWE:** CWE-693 (Protection Mechanism Failure)

The entitlements file declares iCloud KVS and increased memory limit but does not enforce `NSFileProtectionComplete` as the default data protection class:

```xml
<key>com.apple.developer.icloud-container-identifiers</key>
<array/>
<key>com.apple.developer.kernel.increased-memory-limit</key>
<true/>
<key>com.apple.developer.ubiquity-kvstore-identifier</key>
<string>$(TeamIdentifierPrefix)$(CFBundleIdentifier)</string>
```

**Impact:** Without explicit file protection defaults in the entitlements or build settings, files created by the app may use `NSFileProtectionCompleteUntilFirstUserAuthentication` (or weaker), meaning data is accessible after first device unlock — even while the device is locked.

**Recommendation:** Set "Data Protection" capability to "Complete Protection" in Xcode, which adds `com.apple.developer.default-data-protection` with value `NSFileProtectionComplete`.

---

### H3. Base64-Encoded Asset IDs Used as Filenames (Reversible Obfuscation)

**File:** `Luma/Utilities/ImageManager.swift:20, 54`
**CWE:** CWE-261 (Weak Encoding for Password)

Asset identifiers are Base64-encoded and used directly as filenames on disk:

```swift
let fileName = "\(item.key.base64Encoded() ?? "").jpg"           // Write
let id = String(url.lastPathComponent.split(separator: ".")[0]).base64Decoded() ?? ""  // Read
```

**Impact:** Base64 is trivially reversible. Anyone with file system access (backup extraction, jailbreak) can decode filenames to recover the original asset UUIDs, which can then be correlated with the user's Photos library to identify which photos were processed.

**Recommendation:** Use a one-way hash (SHA-256) of the asset ID as the filename, with a separate encrypted mapping if reverse lookup is needed.

---

### H4. No Jailbreak or Runtime Integrity Detection

**Files:** All
**CWE:** CWE-693 (Protection Mechanism Failure)

The application performs no checks for jailbroken devices or runtime tampering. All file-based protections (sandboxing, file protection classes) are weakened or eliminated on jailbroken devices.

**Impact:** On a jailbroken device, all locally stored images and metadata are accessible to any process. Method swizzling can bypass authorization checks. The app has no defense-in-depth for this scenario.

**Recommendation:** Implement basic jailbreak detection (check for common paths like `/Applications/Cydia.app`, writable system paths, fork ability) and warn the user or restrict sensitive operations accordingly.

---

## Summary

| Severity | ID | Title | File |
|----------|----|-------|------|
| **Critical** | C1 | Unencrypted iCloud metadata sync | `PhotoLibraryManager.swift:50-59` |
| **Critical** | C2 | No file protection on stored images | `ImageManager.swift:10-27` |
| **Critical** | C3 | Clipboard leakage of edited photos | `EditCard.swift:95` |
| **Critical** | C4 | Insecure temporary export files | `EditCard.swift:302-308` |
| **High** | H1 | Sensitive data in production logs | Multiple files |
| **High** | H2 | No default data protection entitlement | `Luma.entitlements` |
| **High** | H3 | Reversible Base64 filenames expose asset IDs | `ImageManager.swift:20,54` |
| **High** | H4 | No jailbreak/runtime integrity detection | Application-wide |

---

## Recommended Remediation Priority

1. **C2 + H2** — Add `NSFileProtectionComplete` to all file writes and set the default data protection entitlement (quick win, high impact)
2. **C1** — Encrypt iCloud KVS values or move to Keychain-backed storage
3. **C3** — Add clipboard expiration to the copy action
4. **H1** — Replace all `print()` with privacy-aware `os.Logger`
5. **C4** — Use unique temp filenames with protection and cleanup
6. **H3** — Replace Base64 filenames with SHA-256 hashes
7. **H4** — Add basic jailbreak detection
