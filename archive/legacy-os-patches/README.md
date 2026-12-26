# Legacy OS patches (dropped)

## gmscompat-processes.diff

Dropped on 2026-12-26 (LKML-quality round 1). Upstream GrapheneOS
merged the equivalent change (`GmsCompatPkgParsingHooks.addProcesses()`)
in tag 2026102100, and this diff no longer applies to tag 2026113000;
the README already said "do not apply". Kept here only so the history
of the workaround stays traceable. Do not apply.
