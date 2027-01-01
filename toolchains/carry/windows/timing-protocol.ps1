# Shared protocol constants for the report-only timing harness (windows-layer-timing.yml),
# dot-sourced by pilot-diag.ps1, pilot-report.ps1, app-diag.ps1 and app-report.ps1 so the
# drivers and the reports can't disagree. The 3-root d2 diagnostic keeps its own six
# permutation rounds and does not use this file.
# 18 rounds: accepted by gnustep-tools-lead (msg 9200907) from the v0.1.16 pilot's scatter
# (run 53091682674), before any candidate measurement.
$TimingRounds = 18
