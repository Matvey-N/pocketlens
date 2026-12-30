# Performance measurements

`measure.py` checks three non-functional requirements against a running back end: NFR-P1 (import of 1,000 rows
in at most 5 s without AI), NFR-P3 (dashboard in at most 500 ms with 10,000 transactions) and NFR-P4 (at least 10
concurrent assistant users without errors). The script fails if a limit is exceeded.

Run it in GitHub Actions: *Actions → CI/CD → Run workflow*, job **Performance measurements**. Results are printed
in the job log and the run summary.

What to keep in mind:

- The measurements run on a GitHub-hosted runner with a local PostgreSQL 16, not on the free Render instance, which
  has less CPU and memory.
- The dashboard cache is disabled (`CACHE_TYPE=none`), so every request runs the SQL queries.
- The language model is replaced by `stub_llm.py` with a fixed delay of 1.5 s per call. The test shows the overhead
  and the stability of the application, not the speed or the quality of the real model.
