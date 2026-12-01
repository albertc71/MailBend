# Code scanning and OpenSSF Scorecard

The [Scorecard workflow](../.github/workflows/scorecard.yml) runs on pushes
to `main` that change files under `.github/`. It verifies the Linux x86-64 CLI
archive before use.
Read the per-check scores in the run summary and the SARIF findings under
[Security → Code scanning](https://github.com/albertc71/MailBend/security/code-scanning).
A repository maintainer can also dispatch the workflow on `main` from Actions
after it lands. The public Scorecard API and badge use a separate publishing
service.

## Repository owner setup

1. In **Settings → Advanced Security → CodeQL analysis**, enable
   [default setup](https://docs.github.com/en/code-security/how-tos/find-and-fix-code-vulnerabilities/configure-code-scanning/configure-code-scanning).
   Confirm that GitHub Actions and Rust are enabled, verify both languages
   scan on a pull request, and fix or dismiss each open alert with a reason.
2. Run Scorecard on `main` after the workflow lands and verify the SARIF
   appears in code scanning. Use the run to refresh the baseline below.
3. Register MailBend with [OpenSSF Best Practices](https://www.bestpractices.dev/en),
   complete the passing questionnaire, and justify each N/A. Complete the
   release-related criteria after [#71](https://github.com/albertc71/MailBend/issues/71)
   and add the project badge to the README once the entry passes.

## Baseline

Scorecard 5.7.0 scanned `84aa1df943641afc94d4a8fcb0be8adba1f85e7f` on
29 November 2026. These are all checks below 10 or inconclusive in that run.
Scores depend on the repository settings and what the scan token can read.

| Check | Score | Reason or follow-up |
| --- | --- | --- |
| Branch-Protection | 5/10 | Scorecard found partial protection on development and release branches. The owner can review the protections and rulesets. |
| CII-Best-Practices | 0/10 | Scorecard found no badge entry. Register and complete the questionnaire above. |
| Code-Review | 0/10 | Scorecard recognised approvals on zero of 30 sampled changesets. |
| Contributors | 3/10 | Scorecard recognised contributors from one organisation. |
| Maintained | 0/10 | Scorecard reported that the repository was created within 90 days. |
| Packaging | Inconclusive | Scorecard found no packaging workflow. See [#71](https://github.com/albertc71/MailBend/issues/71). |
| Pinned-Dependencies | 9/10 | Scorecard detected dependencies without a hash pin. Review its file-level findings in the first SARIF upload. |
| SAST | 0/10 | Scorecard found incomplete SAST coverage. Enable CodeQL default setup and verify pull request scans. |
| Signed-Releases | Inconclusive | Scorecard found no releases. See [#71](https://github.com/albertc71/MailBend/issues/71). |
