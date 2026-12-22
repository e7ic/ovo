# Hosts management — 2026-09-29

## Behavior

- Settings and local access panels expose “管理 Hosts 记录”.
- Persisted site intent (`managesHosts`, default true for old rules) is reconciled with actual entries inside the OVO Hosts block. Rows show pending additions, corrections, removals, applied mappings and removed mappings. Stale entries remain visible after site rename/deletion and app restart until cleaned up.
- Removing a mapping retains the site and persists the opt-out. Explicit restoration is required before OVO writes it again. Editing a site preserves this choice.
- Domain edits use the existing validated site editor and return to Hosts management after saving. Mapping IP remains 127.0.0.1, the gateway entry.
- “应用到 Hosts” invokes the existing administrator-authorized writer independently of gateway installation/trust. Cancellation retains pending intent. Only the OVO block is replaced; unmanaged same-domain records are displayed but preserved.
- A pre-install file comparison detects changes made by another application while authorization is pending and asks for refresh/retry instead of overwriting that snapshot.

## Validation

35 tests passed across ManagedHostsTests, HostsManagementTests, SystemSetupTests, SiteConfigurationTests and the two existing Hosts parsing/replacement tests. Coverage includes persistence across RuleStore reload, legacy defaults, custom domains, rename reconciliation, deletion without removing routes, last-site cleanup, preservation of manual entries, wrong-IP correction, preview model apply/restore, and injected authorization cancellation.

Native SwiftUI preview verification used `/private/tmp/OVO-Hosts-QA.app` with its own bundle identifier and `OVOPreviewMode=true`:

1. Opened Settings → Hosts records and inspected the layout.
2. Removed api.test: status changed to pending deletion while its current IP remained visible.
3. Applied in preview: status changed to removed, and API remained in the site list.
4. Restored and applied: pending addition changed to applied.
5. Edited api.test to local.zjzw.cn, saved, and verified automatic return to Hosts records with old/new pending rows.
6. Applied in preview: old row disappeared and local.zjzw.cn showed 127.0.0.1 / applied.
7. Exited the isolated preview application.

Release build completed. System Hosts and certificate trust were not changed by validation. Administrator UI and real file mutation remain untested in this change; system-operation tests use an injected runner, and preview application changes are in memory only.
