# OVO native generated icons

These 23 transparent PNGs are byte-for-byte copies of the confirmed prototype icon set at `design/prototypes/macos-first/public/assets/icons/v1/`, revision `router-3`. They were individually generated with the built-in ImageGen tool. No resizing, recoloring, tracing, background removal, or other pixel editing was applied for native integration.

The current `gateway.png` is the solid mint-and-teal router appliance selected after the shield version was rejected. Its exact generation prompt is preserved in `prompts-gateway-router.md`. The current `docs.png` is the filled cyan document; its prompt is in `prompts-filled-update.md`. Earlier shield descriptions in the other prompt files are provenance only and do not describe the current gateway asset.

`generated-icons-manifest.json` preserves the source manifest: all 23 file names, pixel dimensions, RGBA format, byte sizes, and SHA-256 hashes. Every copied PNG was checked against that manifest during integration. The prompt files are also unmodified copies of the prototype provenance.

`GeneratedIcon.swift` owns the `OvoIcon` names, SwiftUI rendering, and the `OvoGeneratedAssets.image(_:)` AppKit loader. Rendering uses original multicolor images, high-quality interpolation, and decorative accessibility semantics. Controls and adjacent text supply the accessible names. Missing resources fail explicitly with the exact asset and bundle path; there is no substitute symbol.

SwiftPM processes `Resources`, placing these PNGs in the root of `Ovo_Ovo.bundle`. The loader supports both the processed root and a preserved `GeneratedIcons` directory. `macOS/Tools/package-app.sh` already copies the complete bundle into `OVO.app/Contents/Resources/`; no package manifest or packaging changes are required.

Keep PNG bytes synchronized with the confirmed prototype originals when the icon set changes. For native display, use frame sizes rather than creating resampled source assets.
