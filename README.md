# About
This is the source for the [RSMP Nordic website](https://rsmp-nordic.org).

It's a Jekyll site, hosted with GitHub Pages.

## Compliance collection

The collector stores run records on the `compliance-data` branch. Each collected
pair includes its GitHub `report_artifact_id`, so subsequent collections skip
downloading that immutable artifact. The workflow checks out these records on
each run; caching does not depend on files surviving on the runner.

In `runs/<target>/<run_id>-<attempt>.json`, each Core/SXL pair keeps the
validator's `test_outcomes` map when supplied. Look up a test ID there to see
whether it passed, failed, errored or was skipped on that attempt. An absent
field means individual outcomes are unknown. An empty map means the validator
reported zero examples. The website's `summary.json` keeps aggregate counts.

New artifacts are merged into existing run records, preserving previously
collected pairs. Records without artifact IDs are downloaded again when they
fall within the collection window, then saved with their IDs. Failed downloads
are not cached. The collector's `--full` option ignores existing records and
downloads reports again within the configured lookback window.

The cards and Testhub Statistics table show scheduled reports completed between
the latest collection and the most recent earlier collection at least 20 hours
before it. Until a collection is at least 20 hours old, each window covers
the preceding 24 hours.
A manual refresh can therefore overlap the preceding window. Each window
counts a Core/SXL report once, using its completion time, up to and including
the end timestamp. The collector recalculates the seven most recent windows
with distinct start times so late artifacts can update earlier totals. A full
rebuild limits its new window to the requested lookback and keeps published
totals for earlier windows that the lookback only partly covers or misses.

The cards count executed tests from individual passed, failed, and errored
outcomes and sum messages sent and received by the validator. Each card converts
its interval total to a daily rate by multiplying by 86,400 and dividing by the
elapsed seconds, then rounds to the nearest whole number. A rate requires a
known, positive interval and counts from all collected reports for that metric.
The Testhub Statistics table shows the measured interval totals.
The collector persists each report's traffic in its matrix cell and publishes
per-type counts and JSON payload bytes in `_data/compliance/traffic.json`.
A null traffic field means the artifact was checked and supplied no counters.
Older cached artifacts in the collection window are read once to backfill it.
Average payload is summed payload bytes divided by summed message count.
