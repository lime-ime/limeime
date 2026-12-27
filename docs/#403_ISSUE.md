# Issue 403 · Android LDQP gate stops before instrumentation

## Cause

The manifest listed `candidate.CandidateViewTest/theOpenListShowsEveryResult` even though Android entries use a simple Java class name. The resolver treated the qualified name as a filename, found no source, and raised `StopIteration` inside the generator that builds the instrumentation test list. Python surfaced that exception as `RuntimeError: generator raised StopIteration`.

Run 52098334234 passed all 20 required Android unit tests before failing at selector resolution. The failure also reproduces on the unmodified `lime7` base. The two keyboard-height tests from PR #383 use valid selectors and remain required.

## Why it was missed

The parser checked the form of named entries and counted methods for whole-class entries. It did not resolve named Java sources until Android instrumentation was ready to run. The harness tests did not exercise the actual candidate selector against the manifest, its Java package, and the JUnit result name together.

## Regression checks

- Resolve `CandidateViewTest/theOpenListShowsEveryResult` from the manifest to `org.limeime.candidate.CandidateViewTest`. A matching JUnit result must pass, and omitting that result must fail.
- Report an explicit error if a selector matches no Java source, matches more than one, or finds a source without a package. Missing, failed and skipped test results remain failures.
- Resolve the full Android selection and confirm discovery of all 351 required methods, including the candidate test and both PR #383 tests.

[Issue #403](https://github.com/lime-ime/limeime/issues/403) · [Failed run](https://github.com/lime-ime/limeime/actions/runs/52098334234) · [PR #383](https://github.com/lime-ime/limeime/pull/383)

## Android validation after selector resolution

Once the selector ran, the standard Android job exposed model-dependent failures and skips. Prepare the pinned public inputs with the built-in read-only job token, verify both digests and all 603,758 model rows, and pass the prepared model to the existing Android gate. The required manifest and report enforcement stay in place.

The constrained-index fixture separately failed before the row commit on one runner and at its freelist sizing assertion on another. Measure the difference in compacted page counts with and without the index. Keep the existing cap, distinct committed payload checks, SQLite full checks and unrestricted recovery assertions.

The isolated Ubuntu validation at `8946e1c` passed all 20 unit, 295 search and 36 host requirements, including the constrained import. Scope and aggregate also passed. The full pull request gate still runs its normal platform jobs. [Ubuntu validation](https://github.com/lime-ime/limeime/actions/runs/52117865341)
