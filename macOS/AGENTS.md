# macOS app implementation

User direction, 2026-09-20: implement the approved macOS-first menu application from `design/prototypes/macos-first`. Use the existing SwiftUI/AppKit app and real gateway capabilities. Keep the right main panel anchored, open one detail panel to its left with a 12 pt gap, and use a single-panel fallback on narrow screens. Preserve in-progress drafts when the panel dismisses. The home screen centers on sites, search, favorites, connection status and recovery, not sample traffic statistics.

Use the approved ImageGen multicolor PNG set, including the filled document and router-shaped gateway, in native views. Preserve original colors and transparency. Do not replace them with newly drawn icons.

Keep legacy Rust/Slint changes untouched. Native preview mode must be visibly labeled and isolated from persisted rules, Hosts, certificate trust and privileged helper installation. Building or UI verification must not silently change those system settings. Real setup actions stay explicit in the app, with a summary and normal macOS authorization.

Validate model changes with targeted tests, compile and package the application, and distinguish preview UI validation from real privileged system integration. Do not claim all planned release features are finished merely because the menu app builds.

User refinement, 2026-09-20: use opacity fades only, with no sliding or animated resizing. Keep both columns at their final coordinates: grow the transparent window immediately before detail fade-in and shrink it only after fade-out completes. Keep the right main panel stationary throughout the transition, including rapid reversals. Show the app in the menu status bar with accessory activation and no Dock icon; menu preview takes precedence over generic preview flags. The native frame regression tooling and evidence are in `Tools/AnimationRegression`.

Keep native window shadows disabled for both the menu panel and QA window. WindowServer's shadow silhouette is independent of the fading SwiftUI detail and can leave a dark frame. Any visible outline must live inside the fading panel content.

Root certificate import and trust require distinct permissions. Import the validated public DER certificate into System.keychain with an administrator-authorized `security add-certificates` command; an ordinary GUI `SecItemAdd` can fail with errSecWrPerm (-61). Check exact DER presence before and after import to support retries. Then request SSL trust from the interactive application on MainActor through Security framework APIs, never `security add-trusted-cert` in an elevated shell. Both stages must finish before new Hosts/helper changes. Preserve existing certificates on cancellation, and refresh actual setup state after partial failure. Use injected operations for automated trust tests; do not change machine trust to validate a build. See `qa/certificate-trust-authorization.md` for the authorization regression and integration limits.
